import Foundation
import WebKit

/// Decides which inactive tabs keep a live WKWebView.
///
/// Policy (see InactiveMode): the active tab is always live; the most recently used inactive tabs stay live up to
/// the mode's cap; older ones are unloaded. Tabs that share a web process (a page and the window.open page it opened) count as one
/// unit, since only unloading all of them frees the process. Triggers are events only — a tab switch, a settings change, a
/// memory-pressure notification — plus one coarse one-shot timer for idle expiry that exists only while some
/// inactive tab is still live. Nothing polls.
///
/// WKWebView cannot freeze a page and resume its JavaScript state. Unloading releases the page; coming back
/// reloads it from the saved URL / interactionState (back-forward list, scroll position).
private final class Once { var done = false }

@MainActor
final class LifecycleManager {
    private unowned let store: TabStore
    private var pressureSource: DispatchSourceMemoryPressure?
    private var idleTimer: Timer?
    private var running = false
    private var pendingLimit: Int?
    private var rerun = false
    /// Set when a tab was kept only because its web process did not answer the safety check in time.
    private var sawTimeout = false
    private var retries = 0
    private var retryTask: Task<Void, Never>?

    init(store: TabStore) {
        self.store = store
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let critical = source?.data.contains(.critical) ?? false
            Task { @MainActor in self?.handlePressure(critical: critical) }
        }
        source.resume()
        pressureSource = source
    }

    deinit { pressureSource?.cancel() }

    func handlePressure(critical: Bool) {
        guard !store.settings.lifecycleDisabled else { return }
        let balanced = store.settings.inactiveMode == .balanced
        Log.lifecycle.notice("memory pressure (critical: \(critical))")
        store.tabs.forEach(Self.dropCachedPages)                    // the tab on screen too: an instant Back is not worth it now
        enforce(limit: critical ? 1 : (balanced ? 3 : 1))
        Self.returnFreedMemory()
    }

    /// Hands memory Feather has freed back to macOS. The allocator keeps freed pages for reuse, and they still count as Feather's memory:
    /// after launch (session restore, compiling the blocking rules) about two thirds of the app's footprint was freed memory nobody used.
    static func returnFreedMemory() {
        Task.detached(priority: .background) { _ = malloc_zone_pressure_relief(nil, 0) }
    }

    /// `limit` = max live web views including the active tab; defaults to the current mode's cap.
    func enforce(limit: Int? = nil) {
        guard !store.settings.lifecycleDisabled else { return }
        if running { rerun = true; pendingLimit = min(pendingLimit ?? .max, limit ?? .max); return }
        running = true
        Task {
            await run(limit: limit ?? store.settings.inactiveMode.maxLive)
            running = false
            if rerun {
                let l = pendingLimit
                rerun = false
                pendingLimit = nil
                enforce(limit: l == .max ? nil : l)
            }
        }
    }

    private func run(limit: Int) async {
        let mode = store.settings.inactiveMode
        let now = Date()
        sawTimeout = false
        let keep = max(0, limit - 1)
        var doomed: [Tab] = [], used = 0, unloaded = 0
        for unit in units() {
            if used >= keep { doomed += unit.tabs; continue }
            used += unit.tabs.count
            if let idle = mode.maxIdle, now.timeIntervalSince(unit.lastActive) > idle { doomed += unit.tabs }
        }
        for tab in doomed.sorted(by: { $0.lastActive < $1.lastActive }) {      // oldest first
            guard await canUnload(tab), tab.isLoaded, tab.id != store.selectedID else { continue }
            tab.unload()
            unloaded += 1
            Log.lifecycle.info("unloaded tab (\(tab.url?.host ?? "-"))")
        }
        if unloaded > 0 { Self.returnFreedMemory() }
        for tab in store.tabs where tab.id != store.selectedID && !store.isSplitMember(tab) { Self.dropCachedPages(tab) }
        scheduleIdleTimer()
        scheduleRetryIfNeeded()
    }

    /// The inactive live tabs, most recently used first, in the units they can be unloaded in. A page opened with window.open runs in its
    /// opener's web process, and that process lives (with the memory of every page it ever held) until all of its pages are gone: unloading
    /// one of the pair frees almost nothing. So tabs sharing a process are kept or unloaded together, as recent as their most recent member.
    /// Tabs sharing the process of a tab on screen stay single: that process stays anyway, and unloading still stops their pages.
    private func units() -> [(tabs: [Tab], lastActive: Date)] {
        let live = store.tabs.filter(\.isLoaded)
        let shown = Set(live.filter { $0.id == store.selectedID || store.isSplitMember($0) }.map(processID))
        var units: [(tabs: [Tab], lastActive: Date)] = [], index: [pid_t: Int] = [:]
        for tab in live where tab.id != store.selectedID && !store.isSplitMember(tab) {
            let pid = processID(tab)
            if pid > 0, !shown.contains(pid) {
                if let i = index[pid] { units[i].tabs.append(tab); units[i].lastActive = max(units[i].lastActive, tab.lastActive); continue }
                index[pid] = units.count
            }
            units.append(([tab], tab.lastActive))
        }
        return units.sorted { $0.lastActive > $1.lastActive }
    }

    private static let clearCache = NSSelectorFromString("_clearBackForwardCache")

    /// A tab keeps the pages it navigated away from alive for an instant Back, each one from another site in a web process of its own
    /// (measured: one tab after four sites, 4 processes and 204 MB; 41 MB after this). Only the tab on screen keeps them: in a background
    /// tab, Back reloads the page instead (history and scroll position stay). Private WebKit method, only called if it exists.
    static func dropCachedPages(_ tab: Tab) {
        guard let wv = tab.webView, wv.responds(to: clearCache) else { return }
        wv.perform(clearCache)
    }

    private static let processGetter = NSSelectorFromString("_webProcessIdentifier")

    /// The web process a tab's page runs in, or 0 if unknown. WebKit has no public API for it; this private getter is only called if it exists,
    /// and without it every tab is simply its own unit (the behaviour before shared processes were handled).
    private func processID(_ tab: Tab) -> pid_t {
        guard let wv = tab.webView, wv.responds(to: Self.processGetter) else { return 0 }
        typealias GetPID = @convention(c) (AnyObject, Selector) -> pid_t
        return unsafeBitCast(wv.method(for: Self.processGetter), to: GetPID.self)(wv, Self.processGetter)
    }

    /// A tab kept only because its page was too slow to answer is tried again shortly (a busy page is usually busy only for a moment),
    /// at most three times in a row, so a permanently stuck page is not asked forever. Without this it would stay loaded until some
    /// unrelated event happened to run the check again.
    private func scheduleRetryIfNeeded() {
        guard sawTimeout, retries < 3 else { if !sawTimeout { retries = 0 }; return }
        retries += 1
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.enforce() }
        }
    }

    /// Unloads these tabs now (a folded tab group), skipping the active tab and any tab `canUnload` vetoes. A tab that is vetoed
    /// (still loading, or slow to answer) is tried again every few seconds, up to three times, and only while its group is still folded.
    func unload(_ tabs: [Tab], attempt: Int = 0) async {
        var skipped: [Tab] = []
        for tab in tabs {
            guard tab.isLoaded, tab.id != store.selectedID else { continue }
            if await canUnload(tab), tab.isLoaded, tab.id != store.selectedID {
                tab.unload()
                Log.lifecycle.info("unloaded tab of a folded group (\(tab.url?.host ?? "-"))")
            } else {
                skipped.append(tab)
            }
        }
        guard !skipped.isEmpty, attempt < 3 else { return }
        try? await Task.sleep(for: .seconds(4))
        let stillFolded = skipped.filter { store.group($0.groupID)?.isCollapsed == true }
        if !stillFolded.isEmpty { await unload(stillFolded, attempt: attempt + 1) }
    }

    /// The user chose Unload Tab: no vetoes (sound, a slow page, a pending security key are what they asked to stop), except that text typed
    /// into the page is only thrown away after asking. Returns whether the tab was unloaded.
    @discardableResult
    func unloadByUser(_ tab: Tab, confirm: @MainActor (String) -> Bool = LifecycleManager.askToDiscardInput) async -> Bool {
        guard let wv = tab.webView, tab.id != store.selectedID, !store.isSplitMember(tab) else { return false }
        let dirty = await race(seconds: 1, fallback: false, onTimeout: {}) { [weak wv] in
            (try? await wv?.evaluateJavaScript("window.__featherDirty === true")) as? Bool ?? false
        }
        if dirty, !confirm(tab.displayTitle) { return false }
        guard tab.webView === wv, tab.id != store.selectedID else { return false }       // selected or changed while asking
        store.webauthn.cancel(webView: wv)
        tab.unload()
        Log.lifecycle.info("unloaded tab by request (\(tab.url?.host ?? "-"))")
        return true
    }

    static func askToDiscardInput(_ title: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Unload “\(title)”?"
        alert.informativeText = "You typed something on this page that may not be saved. Unloading the tab will lose it."
        alert.addButton(withTitle: "Unload")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Never discard something the user would notice losing. Anything uncertain (including a web process that
    /// doesn't answer in time) means "keep it".
    private func canUnload(_ tab: Tab) async -> Bool {
        guard let wv = tab.webView, !tab.isLoading else { return false }
        if let host = tab.url?.host, store.settings.isExcluded(host) { return false }
        if store.isSplitMember(tab) { return false }            // shown next to the active tab
        if store.webauthn.isBusy(wv) { return false }          // a security-key sign-in is waiting for a touch
        if wv.cameraCaptureState != .none || wv.microphoneCaptureState != .none { return false }
        let host = tab.url?.host ?? "-"
        return await race(seconds: 2, fallback: false, onTimeout: { [weak self] in self?.sawTimeout = true; Log.lifecycle.error("unload check timed out for \(host); keeping tab") }) { [weak wv] in
            guard let wv else { return false }
            let playing = await wv.requestMediaPlaybackState() == .playing
            let answer = (try? await wv.evaluateJavaScript(Self.pageCheck)) as? [Bool]
            let dirty = answer?.first ?? false, inPiP = answer?.last ?? false
            // Playback keeps a tab only if it can be heard or seen. A muted autoplay or background video (news, shop and product pages)
            // reports "playing" for as long as the page is open, and kept such tabs loaded forever. A tab the user muted still counts.
            if playing && (tab.isPlayingAudio || inPiP || Self.isAudible(wv) != false) { return false }
            return !dirty
        }
    }

    /// [typed into a form, a video of the main frame is in picture in picture]
    private static let pageCheck = #"""
    [window.__featherDirty === true,
     [].some.call(document.querySelectorAll("video"), function (e) { return e.webkitPresentationMode === "picture-in-picture"; })]
    """#

    private static let audibleGetter = NSSelectorFromString("_isPlayingAudio")

    /// Whether the page is making sound the user can hear, in any frame and including Web Audio (what Safari's speaker icon shows).
    /// Private WebKit getter, only called if it exists; nil without it, and then any playback keeps the tab, as before.
    private static func isAudible(_ wv: WKWebView) -> Bool? {
        guard wv.responds(to: Self.audibleGetter) else { return nil }
        typealias GetBool = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(wv.method(for: Self.audibleGetter), to: GetBool.self)(wv, Self.audibleGetter)
    }

    /// Runs `op`, but gives up after `seconds`. Unlike a task group this returns even if `op` never finishes
    /// (WebKit callbacks aren't cancellable), so a stuck web process can't wedge the lifecycle manager.
    private func race<T>(seconds: Double, fallback: T, onTimeout: @escaping () -> Void, _ op: @escaping @MainActor () async -> T) async -> T {
        let once = Once()
        return await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
            Task { @MainActor in
                let value = await op()
                if !once.done { once.done = true; cont.resume(returning: value) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                if !once.done { once.done = true; onTimeout(); cont.resume(returning: fallback) }
            }
        }
    }

    private func scheduleIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard let idle = store.settings.inactiveMode.maxIdle,
              let oldest = units().map(\.lastActive).min() else { return }
        let delay = max(oldest.addingTimeInterval(idle).timeIntervalSinceNow, 30)   // floor avoids thrash on vetoed tabs
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in Task { @MainActor in self?.enforce() } }
        timer.tolerance = delay * 0.2
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }
}
