# Changelog

## 0.1.11-alpha
- **Your own new tab page** (Settings ▸ New tab page): new tabs open a page you choose, such as your notes or a dashboard. The address bar stays empty and focused, so typing works as before; the page is left out of history and Reopen Closed Tab, and Feather's start page shows if it can't be reached. Links on that page that open a note in Obsidian work (only there, and only links that open a note).

## 0.1.10-alpha
- **Fixed: unloaded tabs could keep using memory.** Two causes, both found by measuring the web processes of a real run:
  - A page with a muted autoplay or background video (news, shop and product pages, apple.com) counted as "playing media" for as long as it was open, so it was never unloaded, whatever the limit. Now only playback you can hear (any frame, Web Audio included) or a video in picture in picture keeps a tab loaded. A tab you muted still counts as playing. In an 8-tab Memory Saver run, apple.com's 150–195 MB process now goes away and live tabs stay at the limit of 3 (it was 4).
  - A page opened with `window.open` (sign-in windows, some "open in new window" links) runs in the same web process as the page that opened it, and that process keeps the memory of every page it held until all of them are gone. Unloading only one of the two freed about 3 of 91 MB. Such tabs are now kept or unloaded together, as recent as their most recently used member, so the process really exits. When one of them is the tab you are looking at, the other is still unloaded on its own (its scripts stop), but its memory only returns once both are gone.
- **Less memory for tabs you've browsed in.** A tab keeps the pages you navigated away from alive so Back is instant, each page from another site in a web process of its own: one tab that went through four sites held 4 processes and 204 MB, 41 MB without them. Background tabs now let those go (Back in them reloads the page; history and scroll position are kept), and under memory pressure every tab does. The tab you're looking at keeps instant Back.
- **Feather's own process uses about a third less memory** (85 → 57 MB with 8 tabs, 3 of them loaded): two thirds of it was memory already freed after launch (session restore, compiling the blocking rules) that the allocator kept. It is handed back to macOS once launch settles, after tabs are unloaded, and under memory pressure.
- **Unload Tab** (right-click a tab): unloads it now, even if it is playing sound. Asks first if you typed something on the page. Not offered for the tab you are looking at or a split-view half.
- Self-test: Unload Tab; background tabs release their cached back pages and Back still works; an unloaded tab's web view is freed, muted vs audible playback, and a window.open pair is unloaded together and its process exits.

## 0.1.9-alpha
- **Fixed: Picture in Picture never worked.** Two things were in the way. WKWebView on macOS has it switched off, so every video refused it (Feather now switches it on, with a private WebKit setting that is checked for first, so a future macOS that drops it leaves PiP off instead of crashing). And the app sandbox blocked the system's picture-in-picture service (`com.apple.PIPAgent`), so the floating window was created but stayed empty and never appeared (Feather's entitlements now allow that one service). Checked end to end with real mouse clicks: the right-click menu, the Navigate menu, the floating window's own close and return buttons, a background tab, a video inside another site's iframe and a real video from the internet all work (`tests/pip-test.py`).

## 0.1.8-alpha
- **Fixed:** the tab's right-click menu left out *Mute Tab* and *Picture in Picture* (and kept an out-of-date group list) because it was not rebuilt when the tab started playing sound.
- **Split view**: right-click a tab ▸ *Open Side by Side with Current Tab*. Click a page to make it active; picking another tab or *Exit Split View* ends it. Both halves stay loaded; not saved across restarts; always 50/50.
- **Bookmarks and History window** (⌥⌘B / ⌘Y): search, edit, reorder, delete, bookmark folders; history by day with clear last hour / today / all.
- **Secure connections only** (on by default; Settings ▸ Privacy): `http://` pages open as `https://`, with a warning and an explicit "open without encryption" choice when there is no secure version. Local and port addresses are left alone.
- **Site permissions**: Feather now asks before a site uses the camera or microphone, remembers answers if you tick the box, and Settings lists and undoes them. Location stays with macOS.
- Slow pages: tabs kept only because a page was loading or slow to answer are tried again a few times, instead of staying loaded.
## 0.1.7-alpha
- **Tab groups, more.** Folding a group now **unloads its tabs** (the selected tab and any tab with typed-in text, sound, camera/microphone use or a pending security key stay). Drag a whole group to reorder it, use the **+** on a group header (or right-click ▸ New Tab in Group) for a new tab inside it, and drop a tab or group on the New Tab row to put it at the very top. **Settings ▸ Tab groups** can fold groups you haven't used for 30 minutes to 4 hours (off by default).
- **Search Tabs** (⇧⌘A): find an open tab, a bookmark or a page from history by typing part of its name or address. (It is not ⌘K, which many websites use.)
- **Sound.** Tabs that play sound show a speaker; click it to mute. Right-click ▸ Picture in Picture, or Navigate ▸ Picture in Picture. Only `<audio>`/`<video>` elements are detected, not Web Audio. Picture in Picture is not tested with a real video yet.
- **Downloads list**: a button beside the gear (or ⌥⌘L) shows this session's downloads with open, show in Finder, cancel, remove and clear.
- **Ad and tracker blocking** (on by default; **Settings ▸ Content blocking**): requests a page makes to about 60 well-known advertising and tracking companies are blocked by WebKit. Right-click a tab to turn it off for one site. It is not a full ad blocker (ads served from a site's own domain, such as YouTube's, are not touched), and it never blocks a site's own requests.
- Internal: the self-test waits for unloading to finish instead of a fixed delay, and prints which tabs were live when a cap check fails.
## 0.1.6-alpha
- **Tab groups.** Right-click a tab > Add to Group > New Group (or Navigate > Add Tab to New Group). Groups have a name and a color, sit together in the sidebar, fold away by clicking their header, and are saved with your session. Drop a tab on a header to add it; links opened from a grouped tab stay in the group; pinning a tab takes it out. Not yet: dragging a whole group, or putting a tab before a group that is first in the list by dragging.
- Fixed: a tab that was playing audio kept playing for a while after it was closed (or unloaded). Media is now paused and the page emptied before the web view is released.
- Security keys: every refused request, and every key plugged in or removed, is now written to the system log (Console, subsystem `dev.feather`, category `webauthn`), so a failed sign-in can be traced.

## 0.1.5-alpha
- The start page now shows up to **20** bookmarks (it showed 12), in rows of five, and scrolls when the window is too short to show them all. The Bookmarks menu always listed every bookmark.

## 0.1.4-alpha
- The automatic update check no longer depends on a timer alone (macOS slows timers of background apps): it also runs when you switch back to Feather, and logs why a check ran or was skipped. This is the first version that can be reached by a real automatic update from 0.1.3.

## 0.1.3-alpha
- **Updates inside the app.** Feather checks GitHub for a newer release about once a day (switch off in Settings), shows a banner, and installs it with one click: it saves your tabs, swaps itself, and reopens. Updates are signed by the project owner and checked for size and SHA-256; downgrades are refused. This is the first version with the updater, so it has to be installed by hand once; later versions can update themselves.

## 0.1.2-alpha
- **USB security keys (YubiKey and other FIDO2 keys)** now work for sign-in and registration, including PIN entry. WebKit does not offer this to third-party browsers, so Feather talks to the key itself. Not supported: iCloud passkeys, Touch ID, NFC/Bluetooth keys (these need an Apple entitlement).
- Site icons are kept across relaunches (small local cache, refreshed weekly, cleared with Clear History).

## 0.1.1-alpha
- Fixed blurry Google Sheets and Docs (`window.outerWidth/outerHeight` was 0 in `WKWebView`).
- Background tabs now get a real viewport.

## 0.1.0-alpha
- First public alpha: sidebar and pinned tabs, memory-conscious tab lifecycle, crash-safe sessions, bookmarks, history, downloads, find, zoom, printing.
