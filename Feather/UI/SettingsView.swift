import SwiftUI
import WebKit

struct SettingsView: View {
    @ObservedObject var store: TabStore
    @ObservedObject private var settings: BrowserSettings
    @State private var newHost = ""
    @State private var newTabAddress = ""
    @State private var newTabInvalid = false
    @State private var confirmClearData = false

    init(store: TabStore) {
        self.store = store
        _settings = ObservedObject(wrappedValue: store.settings)
        _updatesModel = ObservedObject(wrappedValue: store.updates)
    }

    @ObservedObject private var updatesModel: Updates

    private var updateStatusText: String {
        switch store.updates.state {
        case .checking: return "Checking…"
        case .upToDate: return "You're up to date."
        case .available(let m): return "Version \(m.version) is available."
        case .downloading(let m, _): return "Downloading \(m.version)…"
        case .ready(let m): return "Version \(m.version) is ready to install."
        case .installing: return "Installing…"
        case .failed(let message): return message
        case .idle: return store.updates.canVerify ? "" : "This build has no update key, so it cannot update itself."
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Feather").font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(version).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 4)
            form
        }
        .frame(width: 480, height: 720)
        .tint(Brand.accent)
    }

    private var form: some View {
        Form {
            Section("New tab page") {
                HStack {
                    TextField("Address", text: $newTabAddress, prompt: Text("Feather’s start page")).labelsHidden().onSubmit(setNewTabPage)
                    Button("Set", action: setNewTabPage).disabled(newTabAddress == settings.newTabPage?.absoluteString ?? "")
                    if settings.newTabPage != nil { Button("Reset") { newTabAddress = ""; setNewTabPage() } }
                }
                if newTabInvalid { Text("That isn’t a web address.").font(.caption).foregroundStyle(.red) }
                Text("New tabs open this page, for example your own notes or dashboard, and you can still type in the address bar right away. Leave it empty for Feather’s start page, which also shows when the page can’t be reached. Links on it that open a note in Obsidian work.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .onAppear { newTabAddress = settings.newTabPage?.absoluteString ?? "" }
            Section("Inactive tabs") {
                Picker("Mode", selection: $settings.inactiveMode) {
                    ForEach(InactiveMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text(settings.inactiveMode.detail).font(.callout).foregroundStyle(.secondary)
                Text("Tabs with typed-in form fields, playing media, camera/microphone use, or an excluded site are never unloaded.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Tab groups") {
                Picker("Fold idle groups", selection: $settings.groupFoldMinutes) {
                    ForEach(BrowserSettings.groupFoldChoices, id: \.self) { m in
                        Text(m == 0 ? "Never" : m < 60 ? "After \(m) minutes" : m == 60 ? "After 1 hour" : "After \(m / 60) hours").tag(m)
                    }
                }
                Text("A group that has not been used for this long is folded and its tabs are unloaded to free memory. A group with the selected tab or one playing sound is never folded.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Content blocking") {
                Toggle("Block known ad and tracking requests", isOn: $settings.contentBlocking)
                ForEach(settings.blockExceptions, id: \.self) { host in
                    HStack { Text(host); Spacer(); Button("Turn On Again") { settings.removeBlockException(host) }.buttonStyle(.borderless) }
                }
                Text("Blocking is off on the sites listed above (right-click a tab to add one). It stops a page's requests to a short built-in list of ad and tracking companies; it does not hide ads a site serves itself (YouTube's, for example), so it is not a full ad blocker.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SitePermissionsSection(permissions: store.permissions)
            Section("Never unload these sites") {
                ForEach(settings.excludedHosts, id: \.self) { host in
                    HStack { Text(host); Spacer(); Button("Remove") { settings.removeExcluded(host) }.buttonStyle(.borderless) }
                }
                HStack {
                    TextField("Site", text: $newHost, prompt: Text("Add a site, e.g. example.com")).labelsHidden().onSubmit(addHost)
                    Button("Add", action: addHost).disabled(newHost.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $settings.autoUpdateCheck)
                HStack {
                    Text(updateStatusText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") { Task { await store.updates.check(userInitiated: true) } }.disabled(!store.updates.canVerify)
                }
                Text("Checking asks GitHub for the newest release about once a day. Updates are signed by the project owner, and Feather installs one only when you click.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Default browser") {
                Button("Make Feather the Default Browser…") {
                    // macOS asks for confirmation; Feather declares http/https handling in its Info.plist.
                    for scheme in ["http", "https"] {
                        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme) { _ in }
                    }
                }
            }
            Section("Privacy") {
                Toggle("Use secure connections only (https)", isOn: $settings.httpsOnly)
                Text("Pages typed or linked as http:// are opened as https://. If a site has no secure version, Feather asks before opening the unencrypted page. Addresses on your own computer or network (localhost, .local, IP addresses, addresses with a port) are left alone.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Clear Browsing History") { store.clearHistory() }
                Button("Clear Website Data…") { confirmClearData = true }
            }
            Section("Diagnostics") {
                LabeledContent("Tabs", value: "\(store.tabs.count)")
                LabeledContent("Live web views", value: "\(store.liveCount)")
                LabeledContent("Last unloaded-tab restore", value: store.lastRestoreMilliseconds.map { "\($0) ms" } ?? "—")
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.inactiveMode) { _, _ in store.lifecycle.enforce() }
        .onChange(of: settings.contentBlocking) { _, _ in Task { await store.refreshBlocking() } }
        .onChange(of: settings.blockExceptions) { _, _ in Task { await store.refreshBlocking() } }
        .onChange(of: settings.groupFoldMinutes) { _, _ in store.scheduleGroupFold() }
        .confirmationDialog("Clear all website data?", isPresented: $confirmClearData) {
            Button("Clear Cookies, Cache and Site Data", role: .destructive) {
                Task { await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }
            }
        } message: { Text("You will be signed out of websites. Open tabs are not reloaded.") }
    }

    private func setNewTabPage() {
        newTabInvalid = !settings.setNewTabPage(newTabAddress)
        if !newTabInvalid { newTabAddress = settings.newTabPage?.absoluteString ?? "" }
    }

    private func addHost() { settings.addExcluded(newHost); newHost = "" }
}
