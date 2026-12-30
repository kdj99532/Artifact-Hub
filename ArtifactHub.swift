// Artifact Hub - one window that opens your saved claude.ai artifact pages.
//
// Build:  ./build.sh        (makes ~/Applications/Artifact Hub.app)
// Log:    ~/Library/Logs/Artifact Hub.log
//
// Sidebar on the left lists the saved pages (name + link). Clicking one shows it in the main pane.
// Every page keeps its own web view once opened, so switching back is instant. All web views share
// the app's persistent website data store, so one claude.ai sign-in covers every page and survives
// relaunches (the app is ad-hoc signed and has a fixed bundle id, which is what WebKit keys the store on).
//
// Keys while Artifact Hub is active:
//   cmd+N add page      cmd+R reload     cmd+1..9 jump to page     cmd+[ / cmd+] back / forward
//   cmd+ctrl+S sidebar  cmd+= / cmd+- zoom    cmd+0 reset zoom    delete (in the list) remove page
// From anywhere, while the app is running:  ctrl+alt+cmd+A  shows the window (or hides it if it is in front).
// Closing the window keeps the app running so the shortcut keeps working; cmd+Q quits.

import Cocoa
import WebKit
import Carbon.HIToolbox
import ServiceManagement

let appName = "Artifact Hub"
// Same reasoning as Float: Google's sign-in refuses "embedded" browsers it does not recognize, so the web
// views present themselves as Safari, which is the engine they actually are.
let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

// claude.ai and Google offer a local passkey this WKWebView cannot perform: it needs the restricted
// "web-browser.public-key-credential" entitlement Apple grants only to shipping browsers, so the attempt
// dead-ends on a "Sign in failed" passkey window. Advertise no WebAuthn support (which is true here) so the
// sign-in falls straight through to the email code or password, which do work in-app. Injected at document
// start in every frame of every web view, including the Google sign-in popup.
let webAuthnOffScript = """
(function () {
  try { Object.defineProperty(window, 'PublicKeyCredential', { value: undefined, configurable: true }); } catch (e) {}
  try {
    if (navigator.credentials) {
      var nope = function () { return Promise.reject(new DOMException('WebAuthn is unavailable in Artifact Hub', 'NotSupportedError')); };
      navigator.credentials.get = nope;
      navigator.credentials.create = nope;
    }
  } catch (e) {}
})();
"""

// MARK: - log

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(appName).log")
let logFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
func log(_ message: String) {
    let line = "\(logFormatter.string(from: Date())) \(message)\n"
    if let data = line.data(using: .utf8) {
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}

// MARK: - model

struct Page: Codable, Equatable {
    var id: UUID
    var name: String
    var url: String
}

/// The saved list. Lives in ~/Library/Application Support/Artifact Hub/pages.json as readable JSON.
final class PageStore {
    /// The pages a fresh install starts with: every artifact in the account as of Dec 23, 2026, the two
    /// daily ones first. Raise `seedVersion` when adding to this list: an existing install then appends the
    /// entries whose link it does not have yet, without touching the user's own additions, names or order.
    static let seedVersion = 2
    static let starterPages: [(String, String)] = [
        ("Morning brief", "https://claude.ai/artifact/M5KP2ho9oB2kDEKDoXpC9f"),
        ("Weekly review", "https://claude.ai/artifact/8PvuTWfygbBcwK2W3aA6Ci"),
        ("All artifacts", "https://claude.ai/artifacts"),
        ("Expense filer", "https://claude.ai/artifact/PQoVxu5sBpKBtkK34jTMh8"),
        ("20108 NW 9th Dr - repair priorities and costs", "https://claude.ai/artifact/MzZJp3BtoVbT7BjAW8EAZb"),
        ("20108 NW 9th Dr - status board", "https://claude.ai/artifact/LadrxX3SBzrAtGeUMSyEz6"),
        ("DeMuth Money Hub", "https://claude.ai/artifact/AqbbdVQyYstvGTLFVM4XrS"),
        ("Letter of explanation - pay compared with employment letter", "https://claude.ai/artifact/J3CJpZ3VV4c8kKu3YjJqVQ"),
        ("Replacing a headlight bulb", "https://claude.ai/artifact/TPvZWfL4dKAGoSLM9DKfNm"),
        ("Westside Troponin Protocol", "https://claude.ai/artifact/Br5rtHmMnnSosTbrCNfSMi"),
        ("19352 NW 11th St - Furniture and Yard Plans", "https://claude.ai/artifact/BNN6ZP4QaqXm9zjkvv1EAn"),
        ("DeMuth Medical & Consulting PA: 2026 YTD Financial Statements", "https://claude.ai/artifact/6aBZcBQtvNWF9B51vFzAdD"),
        ("Truck reimbursement for Rubin", "https://claude.ai/artifact/1zVuNAL3r9jaCcSYTJdnB1"),
        ("Rubin fees, payroll checks and S-corp health", "https://claude.ai/artifact/CAoYSTYAgrR9qnYqFyPXp4"),
        ("Money plan", "https://claude.ai/artifact/4LNjdgB4egZ5xDqmcwjsbv"),
        ("DeMuth Money", "https://claude.ai/artifact/Xn3vuGntRLLGATyhvEsomG"),
        ("S-corp year-end deadlines 2026", "https://claude.ai/artifact/UaCio6G3ni45khbpvBCUVo"),
        ("HWS Pay Reconciliation", "https://claude.ai/artifact/L3aYBnNDqLG92DycR8RY48"),
        ("Redline - 17506 NW 7th St offer vs 811 NW 155th Terrace offer", "https://claude.ai/artifact/QWv5uTMVkMpLuubWuJwgFz"),
        ("HWS Pay Errors - Guide and Email", "https://claude.ai/artifact/TtvmVuqUQfs94qhprdVs6P"),
        ("15976 SW 4th St - Kitchen and Master Bath Renovation Mockups", "https://claude.ai/artifact/TF967ZvWMr9iWx24JCzZKJ"),
        ("7521 SW 1st St - front exterior mockups", "https://claude.ai/artifact/AP7x9o9btzUc2ZFDagFsra"),
        ("9680 NW 10th Ct - Bathroom Remodel Concept", "https://claude.ai/artifact/VT977BQjXvDeE7V4FYXfAt"),
        ("Seven-Day Family Kit", "https://claude.ai/artifact/L2TdkEgcYciQi9m5hi4Z9s"),
        ("Seven-Day Family Kit (2)", "https://claude.ai/artifact/2RjdA35gQqxq5cMTc4oV3p"),
        ("ED Expanse Go-Live: Provider Feedback Summary", "https://claude.ai/artifact/JVdT9bcZxxevERTpK4ffkm"),
        ("Template Clipboard Stage", "https://claude.ai/artifact/JUiWLkbcYF4aZYMwVrefxT"),
        ("Probate Sale - Questions Before We Proceed", "https://claude.ai/artifact/TgPzowqPv4soasvfgKoFqG"),
        ("Six Houses West of the Turnpike", "https://claude.ai/artifact/NZ3ViCXJnXonvAdd5G28Rh"),
        ("15623 NW 5th St Offer Brief", "https://claude.ai/artifact/GTW69BaUMWXb2D5q3QgkyK"),
        ("Critical Care Time Builder", "https://claude.ai/artifact/S7vKksC1t9NNxbmq53AtaQ"),
        ("ED End-of-Note Builder", "https://claude.ai/artifact/5FYfDeKfrkjo6ZeGBxrk6L"),
    ]
    /// Artifacts that were merged into another one and no longer refresh: old link -> the page that replaced
    /// it. On every launch an entry with the old link is pointed at the new one (and renamed, if it still
    /// has its starter name), or dropped when the new page is already listed. The old link is remembered as
    /// removed so the artifact sync never brings the dead page back.
    static let retiredPages: [(oldURL: String, oldName: String, newURL: String, newName: String)] = [
        // Dec 23, 2026: the Daily todo list became the "Left for today" section of the Morning brief.
        ("https://claude.ai/artifact/SpnUDkj5gQCr6FkhC5QJZF", "Daily todo",
         "https://claude.ai/artifact/M5KP2ho9oB2kDEKDoXpC9f", "Morning brief"),
    ]
    let file: URL
    private(set) var pages: [Page] = []

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent(appName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("pages.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Page].self, from: data) {
            pages = saved
            log("loaded \(pages.count) page(s) from \(file.path)")
        } else {
            log("no saved list at \(file.path); starting with the starter pages")
        }
        // Append starter pages this install has not seen yet (first launch: all of them). Pages the user
        // removed on purpose stay removed: the seed version is remembered once the pass has run.
        let seen = UserDefaults.standard.integer(forKey: "SeedVersion")
        if seen < PageStore.seedVersion {
            let have = Set(pages.map { $0.url })
            let fresh = PageStore.starterPages.filter { !have.contains($0.1) }.map { Page(id: UUID(), name: $0.0, url: $0.1) }
            if !fresh.isEmpty {
                pages.append(contentsOf: fresh)
                save()
                log("added \(fresh.count) starter page(s) (seed \(seen) -> \(PageStore.seedVersion))")
            }
            UserDefaults.standard.set(PageStore.seedVersion, forKey: "SeedVersion")
        }
        migrateRetiredPages()
    }

    /// Points entries for merged artifacts (`retiredPages`) at their replacement, or drops them when the
    /// replacement is already listed, and blocks the old link from the sync. Safe to run on every launch.
    private func migrateRetiredPages() {
        var changed = false
        for retired in PageStore.retiredPages {
            if !removed.contains(retired.oldURL) { removed.insert(retired.oldURL); saveRemoved() }
            while let i = pages.firstIndex(where: { $0.url == retired.oldURL }) {
                if pages.contains(where: { $0.url == retired.newURL }) {
                    log("dropped \(pages[i].name): its artifact was merged into \(retired.newName), which is already listed")
                    pages.remove(at: i)
                } else {
                    if pages[i].name == retired.oldName { pages[i].name = retired.newName }
                    pages[i].url = retired.newURL
                    log("pointed \(pages[i].name) at \(retired.newName): its old artifact was merged into it")
                }
                changed = true
            }
        }
        if changed { save() }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(pages) {
            do { try data.write(to: file, options: .atomic) } catch { log("save failed: \(error.localizedDescription)") }
        }
    }

    func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }
    func add(_ page: Page) { pages.append(page); removed.remove(page.url); saveRemoved(); save() }
    func update(_ page: Page) { if let i = index(of: page.id) { pages[i] = page; save() } }
    func remove(id: UUID) {
        if let p = pages.first(where: { $0.id == id }) { removed.insert(p.url); saveRemoved() }
        pages.removeAll { $0.id == id }
        save()
    }
    func has(url: String) -> Bool { pages.contains { $0.url == url } }

    /// Links the user removed. The artifact sync never adds these back; adding one by hand clears it.
    private(set) lazy var removed: Set<String> = {
        let f = file.deletingLastPathComponent().appendingPathComponent("removed.json")
        if let data = try? Data(contentsOf: f), let list = try? JSONDecoder().decode([String].self, from: data) { return Set(list) }
        return []
    }()
    private func saveRemoved() {
        let f = file.deletingLastPathComponent().appendingPathComponent("removed.json")
        if let data = try? JSONEncoder().encode(removed.sorted()) { try? data.write(to: f, options: .atomic) }
    }
    func move(from: Int, to: Int) {
        guard from != to, pages.indices.contains(from) else { return }
        let p = pages.remove(at: from)
        pages.insert(p, at: min(to, pages.count))
        save()
    }
}

/// Turns what the user pasted into a usable https URL, or nil if it is not a web address.
func normalizedURL(_ text: String) -> URL? {
    var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return nil }
    if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "https://" + s }
    guard let url = URL(string: s), let host = url.host, host.contains(".") else { return nil }
    return url
}

// MARK: - views

/// Right-click selects the row under the pointer so the context menu acts on it; delete removes it.
final class HubTableView: NSTableView {
    var onDelete: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        return row >= 0 ? super.menu(for: event) : nil
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?(); return }   // delete, forward delete
        super.keyDown(with: event)
    }
}

final class PlainViewController: NSViewController {
    let content: NSView
    init(_ view: NSView) { content = view; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() { view = content }
}

// MARK: - controller

final class HubController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                           NSTextFieldDelegate, NSMenuDelegate, NSToolbarDelegate, NSMenuItemValidation,
                           WKNavigationDelegate, WKUIDelegate {
    static var shared: HubController!

    let store = PageStore()
    let window: NSWindow
    let split = NSSplitViewController()
    let tableView = HubTableView()
    let pane = NSView()
    let emptyLabel = NSTextField(wrappingLabelWithString: "No pages yet.\nPress ⌘N or click + to add a claude.ai artifact link.")
    var webViews: [UUID: WKWebView] = [:]
    var currentID: UUID?
    var popups: [NSWindow] = []
    var hotKeyRef: EventHotKeyRef?
    lazy var updater = Updater(controller: self)
    let dragType = NSPasteboard.PasteboardType("com.kaelin.artifacthub.row")
    /// Top-level switch: Today (the Sorted-style planner) and Pages (the artifact viewer).
    let tabController = NSTabViewController()

    var currentPage: Page? { currentID.flatMap { id in store.pages.first { $0.id == id } } }
    var currentWebView: WKWebView? { currentID.flatMap { webViews[$0] } }

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = appName
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed

        // Sidebar
        tableView.style = .sourceList
        tableView.headerView = nil
        tableView.rowHeight = 30
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.registerForDraggedTypes([dragType])
        tableView.draggingDestinationFeedbackStyle = .gap
        tableView.onDelete = { [weak self] in self?.removeSelectedPage(nil) }
        let menu = NSMenu(title: "Page")
        menu.delegate = self
        menu.addItem(withTitle: "Rename", action: #selector(renameSelectedPage(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Edit Link…", action: #selector(editSelectedPage(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Reload", action: #selector(reload(_:)), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Copy Link", action: #selector(copyLink(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Open in Browser", action: #selector(openInBrowser(_:)), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Remove", action: #selector(removeSelectedPage(_:)), keyEquivalent: "")
        tableView.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: PlainViewController(scroll))
        sidebarItem.minimumThickness = 170
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true
        split.addSplitViewItem(sidebarItem)

        // Main pane: one web view per opened page, stacked; only the current one is visible.
        pane.wantsLayer = true
        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: pane.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: pane.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
        let paneItem = NSSplitViewItem(viewController: PlainViewController(pane))
        paneItem.minimumThickness = 400
        split.addSplitViewItem(paneItem)
        split.view.frame = NSRect(x: 0, y: 0, width: 1240, height: 820)
        split.splitView.autosaveName = "ArtifactHubSplit"

        // Two tabs: Today (the Sorted-style daily planner — iCal events + tasks
        // in one timeline) and Pages (the artifact viewer, this split). The app
        // opens on Today; Pages keeps everything Artifact Hub already did.
        let plannerVC = makePlannerViewController(onOpenPage: { [weak self] name, url in
            self?.openArtifactPage(name: name, url: url)
        })
        tabController.tabStyle = .segmentedControlOnTop
        let todayItem = NSTabViewItem(viewController: plannerVC); todayItem.label = "Today"
        let pagesItem = NSTabViewItem(viewController: split);      pagesItem.label = "Pages"
        tabController.addTabViewItem(todayItem)
        tabController.addTabViewItem(pagesItem)
        tabController.selectedTabViewItemIndex = 0
        window.contentViewController = tabController

        let toolbar = NSToolbar(identifier: "ArtifactHubToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        window.center()
        window.setFrameAutosaveName("ArtifactHubMain")

        tableView.reloadData()
        if !store.pages.isEmpty {
            // Open the remembered page, else the first one.
            let rememberedID = UserDefaults.standard.string(forKey: "LastPageID").flatMap(UUID.init(uuidString:))
            let row = rememberedID.flatMap { store.index(of: $0) } ?? 0
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateEmptyState()
    }

    // MARK: pages

    func show(_ page: Page) {
        currentID = page.id
        UserDefaults.standard.set(page.id.uuidString, forKey: "LastPageID")
        for (id, v) in webViews { v.isHidden = id != page.id }
        if webViews[page.id] == nil {
            let v = makeWebView(configuration: nil, frame: pane.bounds)
            webViews[page.id] = v
            pane.addSubview(v)
            if let url = URL(string: page.url) {
                log("open \(page.name): \(url.absoluteString)")
                v.load(URLRequest(url: url))
            }
        }
        window.title = page.name
        window.subtitle = URL(string: page.url)?.host ?? ""
        updateEmptyState()
        if let v = webViews[page.id], tableView.window?.firstResponder !== tableView { window.makeFirstResponder(v) }
    }

    /// Open a claude.ai artifact link from a planner task: switch to the Pages
    /// tab and show it (selecting it in the list if it is already saved, else
    /// opening it in the pane without adding it to the list).
    func openArtifactPage(name: String, url: String) {
        tabController.selectedTabViewItemIndex = 1
        if let existing = store.pages.first(where: { $0.url == url }), let row = store.index(of: existing.id) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            show(Page(id: UUID(), name: name, url: url))
        }
        window.makeKeyAndOrderFront(nil)
    }

    func updateEmptyState() {
        emptyLabel.isHidden = currentWebView != nil
        if store.pages.isEmpty { window.title = appName; window.subtitle = "" }
    }

    func makeWebView(configuration: WKWebViewConfiguration?, frame: NSRect) -> WKWebView {
        let config: WKWebViewConfiguration
        if let configuration = configuration {
            config = configuration   // WebKit's own configuration for a window.open popup must be used as given
        } else {
            config = WKWebViewConfiguration()
            config.websiteDataStore = .default()   // persistent and shared: one sign-in for every page
            config.preferences.javaScriptCanOpenWindowsAutomatically = true
            if #available(macOS 12.3, *) { config.preferences.isElementFullscreenEnabled = true }
        }
        config.userContentController.addUserScript(WKUserScript(source: webAuthnOffScript,
                                                                injectionTime: .atDocumentStart,
                                                                forMainFrameOnly: false))
        let v = WKWebView(frame: frame, configuration: config)
        v.autoresizingMask = [.width, .height]
        v.customUserAgent = safariUA
        v.allowsBackForwardNavigationGestures = true
        v.navigationDelegate = self
        v.uiDelegate = self
        v.pageZoom = CGFloat(UserDefaults.standard.double(forKey: "PageZoom")).nonZero ?? 1.0
        return v
    }

    @objc func addPage(_ sender: Any?) { showPageSheet(editing: nil) }

    @objc func editSelectedPage(_ sender: Any?) {
        guard let page = selectedPage else { return }
        showPageSheet(editing: page)
    }

    @objc func renameSelectedPage(_ sender: Any?) {
        let row = tableView.selectedRow
        guard row >= 0 else { return }
        window.makeFirstResponder(tableView)
        tableView.editColumn(0, row: row, with: nil, select: true)
    }

    @objc func removeSelectedPage(_ sender: Any?) {
        guard let page = selectedPage else { return }
        let alert = NSAlert()
        alert.messageText = "Remove “\(page.name)”?"
        alert.informativeText = "It leaves this list only; the artifact itself is untouched. The automatic sync will not add it back, and you can add the link again any time."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            let row = store.index(of: page.id) ?? 0
            store.remove(id: page.id)
            if let v = webViews.removeValue(forKey: page.id) { v.removeFromSuperview() }
            log("removed \(page.name)")
            tableView.reloadData()
            if currentID == page.id {
                currentID = nil
                if !store.pages.isEmpty {
                    tableView.selectRowIndexes(IndexSet(integer: min(row, store.pages.count - 1)), byExtendingSelection: false)
                }
            }
            updateEmptyState()
        }
    }

    var selectedPage: Page? {
        let row = tableView.selectedRow
        return store.pages.indices.contains(row) ? store.pages[row] : nil
    }

    /// Add or edit sheet: a name and a link. The link field is pre-filled from the clipboard when it holds a claude.ai URL.
    func showPageSheet(editing page: Page?, name presetName: String? = nil, url presetURL: String? = nil) {
        let alert = NSAlert()
        alert.messageText = page == nil ? "Add Page" : "Edit Page"
        alert.informativeText = "Paste a claude.ai artifact link and give it a name."
        alert.addButton(withTitle: page == nil ? "Add" : "Save")
        alert.addButton(withTitle: "Cancel")

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 64))
        let nameField = NSTextField(frame: NSRect(x: 0, y: 36, width: 380, height: 24))
        nameField.placeholderString = "Name"
        let urlField = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        urlField.placeholderString = "https://claude.ai/artifact/…"
        nameField.stringValue = presetName ?? page?.name ?? ""
        if let u = presetURL ?? page?.url {
            urlField.stringValue = u
        } else if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  clip.contains("claude.ai/"), normalizedURL(clip) != nil {
            urlField.stringValue = clip
        }
        nameField.nextKeyView = urlField
        urlField.nextKeyView = nameField
        box.addSubview(nameField)
        box.addSubview(urlField)
        alert.accessoryView = box
        alert.window.initialFirstResponder = nameField

        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            let typedName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = normalizedURL(urlField.stringValue) else {
                let bad = NSAlert()
                bad.messageText = "That link does not look like a web address."
                bad.informativeText = "It should start with https:// and name a site, such as https://claude.ai/artifact/…"
                bad.beginSheetModal(for: window) { _ in
                    self.showPageSheet(editing: page, name: typedName, url: urlField.stringValue)
                }
                return
            }
            let name = typedName.isEmpty ? (url.lastPathComponent.isEmpty || url.lastPathComponent == "/" ? (url.host ?? "Page") : url.lastPathComponent) : typedName
            if var existing = page {
                let urlChanged = existing.url != url.absoluteString
                existing.name = name
                existing.url = url.absoluteString
                store.update(existing)
                if urlChanged, let v = webViews[existing.id] { v.load(URLRequest(url: url)) }
                if currentID == existing.id { window.title = name; window.subtitle = url.host ?? "" }
                tableView.reloadData()
                log("edited \(name): \(url.absoluteString)")
            } else {
                let newPage = Page(id: UUID(), name: name, url: url.absoluteString)
                store.add(newPage)
                tableView.reloadData()
                tableView.selectRowIndexes(IndexSet(integer: store.pages.count - 1), byExtendingSelection: false)
                tableView.scrollRowToVisible(store.pages.count - 1)
                log("added \(name): \(url.absoluteString)")
            }
        }
    }

    @objc func selectPageByTag(_ sender: NSMenuItem) {
        let i = sender.tag
        guard store.pages.indices.contains(i) else { return }
        tableView.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
    }

    // MARK: web actions

    @objc func reload(_ sender: Any?) {
        guard let v = currentWebView else { return }
        if v.url == nil, let page = currentPage, let url = URL(string: page.url) { v.load(URLRequest(url: url)) } else { v.reload() }
    }
    @objc func goHome(_ sender: Any?) {
        guard let v = currentWebView, let page = currentPage, let url = URL(string: page.url) else { return }
        v.load(URLRequest(url: url))
    }
    @objc func goBack(_ sender: Any?) { currentWebView?.goBack() }
    @objc func goForward(_ sender: Any?) { currentWebView?.goForward() }
    @objc func copyLink(_ sender: Any?) {
        guard let page = selectedPage ?? currentPage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(page.url, forType: .string)
    }
    @objc func openInBrowser(_ sender: Any?) {
        guard let page = selectedPage ?? currentPage, let url = URL(string: page.url) else { return }
        NSWorkspace.shared.open(url)
    }
    @objc func zoomIn(_ sender: Any?) { setZoom(zoom + 0.1) }
    @objc func zoomOut(_ sender: Any?) { setZoom(zoom - 0.1) }
    @objc func zoomReset(_ sender: Any?) { setZoom(1.0) }
    var zoom: CGFloat { CGFloat(UserDefaults.standard.double(forKey: "PageZoom")).nonZero ?? 1.0 }
    func setZoom(_ z: CGFloat) {
        let clamped = min(max(z, 0.5), 2.0)
        UserDefaults.standard.set(Double(clamped), forKey: "PageZoom")
        for v in webViews.values { v.pageZoom = clamped }
    }
    @objc func showWindow(_ sender: Any?) {
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func toggleOpenAtLogin(_ sender: Any?) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister(); log("open at login: off") }
            else { try SMAppService.mainApp.register(); log("open at login: on") }
        } catch {
            log("open at login failed: \(error.localizedDescription)")
            let alert = NSAlert(error: error)
            alert.beginSheetModal(for: window)
        }
    }
    @objc func showLog(_ sender: Any?) { NSWorkspace.shared.open(logURL) }
    @objc func checkForUpdates(_ sender: Any?) { updater.check(manual: true) }

    /// Saves whatever page the current web view has navigated to (for instance an artifact opened from the library).
    @objc func addCurrentPage(_ sender: Any?) {
        guard let v = currentWebView, let url = v.url, url.scheme?.hasPrefix("http") == true else { return }
        if store.has(url: url.absoluteString) { return }
        showPageSheet(editing: nil, name: v.title ?? "", url: url.absoluteString)
    }

    // MARK: artifact sync
    //
    // New artifacts appear on their own: a hidden web view (signed in like the others) loads the claude.ai
    // artifact library and every /artifact/<id> link it finds that is not in the list, and was not removed by
    // the user, is added. Runs 15 s after launch, every 30 minutes, whenever the visible "All artifacts" page
    // finishes loading, and from Pages > Sync Artifacts Now. Not signed in yet: the page has no links, nothing happens.

    static let libraryURL = URL(string: "https://claude.ai/artifacts")!
    var syncWebView: WKWebView?
    var syncTimer: Timer?
    var syncManual = false

    func startArtifactSync() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.syncArtifacts(nil) }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in self?.syncArtifacts(nil) }
    }

    @objc func syncArtifactsNow(_ sender: Any?) { syncManual = true; syncArtifacts(sender) }

    @objc func syncArtifacts(_ sender: Any?) {
        if syncWebView == nil {
            let v = makeWebView(configuration: nil, frame: NSRect(x: 0, y: 0, width: 1200, height: 2400))
            v.autoresizingMask = []
            v.isHidden = true
            pane.addSubview(v, positioned: .below, relativeTo: nil)
            syncWebView = v
        }
        log("artifact sync: loading library")
        syncWebView?.load(URLRequest(url: HubController.libraryURL, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    static let collectLinksScript = """
    (() => {
      const out = {};
      document.querySelectorAll('a[href*="/artifact/"]').forEach(a => {
        const m = (a.getAttribute('href') || '').match(/\\/artifact\\/([A-Za-z0-9]+)/);
        if (!m) return;
        const lines = ((a.innerText || a.getAttribute('aria-label') || a.title || '')).split('\\n').map(s => s.trim()).filter(s => s);
        const name = lines[0] || '';
        if (!(m[1] in out) || (!out[m[1]] && name)) out[m[1]] = name;
      });
      return JSON.stringify(out);
    })()
    """

    /// Reads the artifact links out of a loaded library page and adds the new ones.
    func mergeArtifactLinks(from webView: WKWebView) {
        // The library is a single-page app: give it a moment to render, scroll to the end to load the rest, then read.
        webView.evaluateJavaScript("window.scrollTo(0, document.body.scrollHeight); true") { _, _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
            webView.evaluateJavaScript(HubController.collectLinksScript) { result, error in
                guard let json = result as? String, let data = json.data(using: .utf8),
                      let found = try? JSONDecoder().decode([String: String].self, from: data) else {
                    log("artifact sync: could not read links (\(error?.localizedDescription ?? "no result"))")
                    self.finishSync(found: 0, added: 0, webView: webView)
                    return
                }
                var added = 0
                for (id, name) in found.sorted(by: { $0.key < $1.key }) {
                    let url = "https://claude.ai/artifact/\(id)"
                    if self.store.has(url: url) || self.store.removed.contains(url) { continue }
                    self.store.add(Page(id: UUID(), name: name.isEmpty ? "Artifact \(id.prefix(6))" : name, url: url))
                    added += 1
                }
                if added > 0 { self.tableView.reloadData(); self.updateEmptyState() }
                self.finishSync(found: found.count, added: added, webView: webView)
            }
        }
    }

    func finishSync(found: Int, added: Int, webView: WKWebView) {
        let signedOut = webView.url?.path.contains("login") == true
        log("artifact sync: \(found) link(s) on \(webView.url?.absoluteString ?? "?"), added \(added)\(signedOut ? " (not signed in)" : "")")
        if syncManual {
            syncManual = false
            let alert = NSAlert()
            alert.messageText = added == 0 ? "No new artifacts" : "Added \(added) new artifact\(added == 1 ? "" : "s")"
            alert.informativeText = signedOut ? "Sign in to claude.ai in any page first, then sync again."
                : (found == 0 ? "The artifact library showed no links. Open the “All artifacts” page to check it loads." : "Pages you removed are not added back.")
            alert.beginSheetModal(for: window)
        }
    }

    // MARK: global shortcut (ctrl+alt+cmd+A)

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { HubController.shared?.hotKeyPressed() }
            return noErr
        }, 1, &spec, nil, nil)
        let signature = OSType(UInt32(truncatingIfNeeded: "AHub".utf8.reduce(0) { ($0 << 8) | UInt32($1) }))
        let hotKeyID = EventHotKeyID(signature: signature, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(controlKey | optionKey | cmdKey), hotKeyID,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        log(status == noErr ? "global shortcut ctrl+alt+cmd+A registered" : "global shortcut registration failed: \(status)")
    }

    /// Show the window, or hide the app when it is already in front: one key to call it up and put it away.
    func hotKeyPressed() {
        if NSApp.isActive && window.isVisible && !window.isMiniaturized { NSApp.hide(nil) } else { showWindow(nil) }
    }

    // MARK: NSApplicationDelegate / NSWindowDelegate

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow(nil) }
        return true
    }
    // Closing the window only hides it, so the global shortcut keeps working. cmd+Q quits.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window { window.orderOut(nil); return false }
        return true
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { store.pages.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = id
            let icon = NSImageView(image: NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: nil) ?? NSImage())
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.contentTintColor = .secondaryLabelColor
            let tf = NSTextField(labelWithString: "")
            tf.isEditable = true
            tf.isBordered = false
            tf.drawsBackground = false
            tf.lineBreakMode = .byTruncatingTail
            tf.font = .systemFont(ofSize: 13)
            tf.delegate = self
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(icon)
            cell.addSubview(tf)
            cell.imageView = icon
            cell.textField = tf
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 18),
                tf.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        cell.textField?.stringValue = store.pages[row].name
        cell.toolTip = store.pages[row].url
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let page = selectedPage else { return }
        if page.id != currentID || currentWebView == nil { show(page) }
    }

    // Rename finished in the sidebar.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        let row = tableView.row(for: tf)
        guard store.pages.indices.contains(row) else { return }
        var page = store.pages[row]
        let name = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == page.name { tf.stringValue = page.name; return }
        page.name = name
        store.update(page)
        if currentID == page.id { window.title = name }
        log("renamed to \(name)")
    }

    // Drag to reorder.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: dragType)
        return item
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        if op == .on { tableView.setDropRow(row, dropOperation: .above) }
        return .move
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let s = info.draggingPasteboard.string(forType: dragType), let from = Int(s) else { return false }
        let to = from < row ? row - 1 : row
        let moving = store.pages[from]
        store.move(from: from, to: to)
        tableView.reloadData()
        if let i = store.index(of: moving.id) { tableView.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false) }
        return true
    }

    // MARK: menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.title == "Pages" {
            for item in menu.items where item.action == #selector(selectPageByTag(_:)) {
                let i = item.tag
                item.isHidden = !store.pages.indices.contains(i)
                if !item.isHidden { item.title = store.pages[i].name; item.state = store.pages[i].id == currentID ? .on : .off }
            }
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBack(_:)): return currentWebView?.canGoBack ?? false
        case #selector(goForward(_:)): return currentWebView?.canGoForward ?? false
        case #selector(reload(_:)), #selector(goHome(_:)): return currentWebView != nil
        case #selector(editSelectedPage(_:)), #selector(renameSelectedPage(_:)), #selector(removeSelectedPage(_:)):
            return selectedPage != nil
        case #selector(copyLink(_:)), #selector(openInBrowser(_:)): return (selectedPage ?? currentPage) != nil
        case #selector(addCurrentPage(_:)):
            guard let u = currentWebView?.url?.absoluteString else { return false }
            return !store.has(url: u)
        case #selector(toggleOpenAtLogin(_:)):
            if #available(macOS 13.0, *) { item.state = SMAppService.mainApp.status == .enabled ? .on : .off; return true }
            return false
        default: return true
        }
    }

    // MARK: toolbar

    let backItem = NSToolbarItem.Identifier("back")
    let homeItem = NSToolbarItem.Identifier("home")
    let reloadItem = NSToolbarItem.Identifier("reload")
    let addItem = NSToolbarItem.Identifier("add")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, backItem, homeItem, reloadItem, .flexibleSpace, addItem]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func make(_ label: String, _ symbol: String, _ action: Selector, _ tip: String) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = label
            item.paletteLabel = label
            item.toolTip = tip
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.target = self
            item.action = action
            item.isBordered = true
            return item
        }
        switch id {
        case backItem: return make("Back", "chevron.left", #selector(goBack(_:)), "Back (⌘[)")
        case homeItem: return make("Page Link", "house", #selector(goHome(_:)), "Return to the saved link")
        case reloadItem: return make("Reload", "arrow.clockwise", #selector(reload(_:)), "Reload (⌘R)")
        case addItem: return make("Add Page", "plus", #selector(addPage(_:)), "Add a page (⌘N)")
        default: return nil
        }
    }

    // MARK: links that belong to the Claude app

    /// The claude:// deep link that opens `url` in the Claude desktop app, for the claude.ai pages that are a
    /// chat rather than an artifact (today: claude.ai/messages, the main chat, which the Morning brief links
    /// to). Nil when the link is anything else or the Claude app is not installed, so the page stays in the pane.
    func claudeAppURL(for url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), host == "claude.ai" || host == "www.claude.ai" else { return nil }
        let path = url.path
        guard path == "/messages" || path.hasPrefix("/messages/") else { return nil }
        guard NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude://")!) != nil else { return nil }
        // The app reads claude://claude.ai/<path>?<query> as the matching claude.ai page.
        var parts = URLComponents()
        parts.scheme = "claude"
        parts.host = "claude.ai"
        parts.path = path
        parts.query = url.query
        parts.fragment = url.fragment
        return parts.url
    }

    /// Hands a link to the Claude desktop app. False when it is not one of the app's links.
    @discardableResult
    func openInClaudeApp(_ url: URL) -> Bool {
        guard let deepLink = claudeAppURL(for: url) else { return false }
        log("opening in the Claude app: \(url.absoluteString)")
        NSWorkspace.shared.open(deepLink)
        return true
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Non-web schemes (mailto:, etc.) go to the system; everything else stays in the pane.
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "javascript"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        // A clicked link to the main chat (claude.ai/messages) opens in the Claude app, not in the pane.
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, openInClaudeApp(url) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        log("loaded \(webView.url?.absoluteString ?? "?")")
        // The hidden sync view, or the visible library page, just loaded: pick up new artifacts.
        if webView === syncWebView || webView.url?.path == HubController.libraryURL.path {
            mergeArtifactLinks(from: webView)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        log("load failed: \(e.localizedDescription) (\(e.domain) \(e.code))")
        let url = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString ?? ""
        let html = """
        <html><body style="font: 15px -apple-system, sans-serif; color:#444; padding:40px; text-align:center">
        <h2 style="font-weight:600">Could not load the page</h2>
        <p>\(e.localizedDescription.replacingOccurrences(of: "<", with: "&lt;"))</p>
        <p style="color:#888; word-break:break-all">\(url.replacingOccurrences(of: "<", with: "&lt;"))</p>
        <p>Press ⌘R to try again.</p></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: WKUIDelegate (popups for sign-in, alerts)

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // A plain link with target=_blank opens in the same pane; a scripted popup (Google sign-in uses one)
        // gets its own window that WebKit can talk back to.
        if navigationAction.navigationType == .linkActivated {
            if let url = navigationAction.request.url, openInClaudeApp(url) { return nil }
            webView.load(navigationAction.request)
            return nil
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = "Sign in"
        let v = makeWebView(configuration: configuration, frame: w.contentView!.bounds)
        w.contentView?.addSubview(v)
        w.center()
        w.delegate = self
        w.makeKeyAndOrderFront(nil)
        popups.append(w)
        log("popup opened for \(navigationAction.request.url?.host ?? "a script")")
        return v
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let w = popups.first(where: { $0.contentView?.subviews.contains(webView) ?? false }) {
            w.close()
            popups.removeAll { $0 === w }
            log("popup closed")
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: webView.window ?? window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
}

extension CGFloat {
    var nonZero: CGFloat? { self == 0 ? nil : self }
}

// MARK: - automatic updates
//
// release.sh publishes updates/latest.json and updates/Artifact-Hub.zip to the GitHub repo. On launch and
// every six hours the app reads latest.json; when its build number is higher than this app's CFBundleVersion
// it downloads the zip, swaps the new bundle into place (the running copy keeps working from the unlinked
// files) and offers to relaunch. If "Later" is chosen the new version simply runs at the next launch.
// Downloads made by the app itself carry no quarantine flag, so Gatekeeper does not get in the way.

struct UpdateInfo: Decodable {
    let version: String
    let build: Int
    let url: String
    let notes: String?
}

final class Updater {
    static let manifestURL = URL(string: "https://raw.githubusercontent.com/kdj99532/Artifact-Hub/main/updates/latest.json")!
    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0 }
    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    weak var controller: HubController?
    var timer: Timer?
    var busy = false

    init(controller: HubController) { self.controller = controller }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.check(manual: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check(manual: false) }
    }

    func check(manual: Bool) {
        guard !busy else { return }
        busy = true
        var req = URLRequest(url: Updater.manifestURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        log("update check (build \(Updater.currentBuild))")
        URLSession.shared.dataTask(with: req) { data, response, error in
            DispatchQueue.main.async {
                guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200,
                      let info = try? JSONDecoder().decode(UpdateInfo.self, from: data) else {
                    self.busy = false
                    log("update check failed: \(error?.localizedDescription ?? "status \((response as? HTTPURLResponse)?.statusCode ?? 0)")")
                    if manual { self.say("Could not check for updates", "The update list could not be read. Check the internet connection and try again.") }
                    return
                }
                if info.build > Updater.currentBuild {
                    log("update available: \(info.version) (build \(info.build))")
                    self.download(info)
                } else {
                    self.busy = false
                    log("up to date")
                    if manual { self.say("Artifact Hub is up to date", "Version \(Updater.currentVersion) (build \(Updater.currentBuild)) is the newest.") }
                }
            }
        }.resume()
    }

    private func download(_ info: UpdateInfo) {
        guard let url = URL(string: info.url) else { busy = false; return }
        URLSession.shared.downloadTask(with: url) { tmp, response, error in
            DispatchQueue.main.async {
                guard let tmp = tmp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    self.busy = false
                    log("update download failed: \(error?.localizedDescription ?? "status \((response as? HTTPURLResponse)?.statusCode ?? 0)")")
                    return
                }
                do {
                    try self.install(zipAt: tmp, info: info)
                } catch {
                    log("update install failed: \(error.localizedDescription)")
                    self.say("Update could not be installed", "\(error.localizedDescription)\n\nDownload it by hand from \(info.url)")
                }
                self.busy = false
            }
        }.resume()
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw NSError(domain: appName, code: Int(p.terminationStatus),
                                                    userInfo: [NSLocalizedDescriptionKey: "\(tool) failed (\(p.terminationStatus))"]) }
    }

    private func install(zipAt zip: URL, info: UpdateInfo) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("ArtifactHubUpdate-\(info.build)", isDirectory: true)
        try? fm.removeItem(at: work)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let zipCopy = work.appendingPathComponent("update.zip")
        try fm.moveItem(at: zip, to: zipCopy)
        try run("/usr/bin/ditto", ["-x", "-k", zipCopy.path, work.path])
        guard let newApp = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }),
              fm.isExecutableFile(atPath: newApp.appendingPathComponent("Contents/MacOS/\(appName)").path) else {
            throw NSError(domain: appName, code: 1, userInfo: [NSLocalizedDescriptionKey: "The download did not contain the app."])
        }
        let plist = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        guard Int(plist?["CFBundleVersion"] as? String ?? "") == info.build else {
            throw NSError(domain: appName, code: 2, userInfo: [NSLocalizedDescriptionKey: "The download's build number does not match the update list."])
        }
        try? run("/usr/bin/xattr", ["-cr", newApp.path])

        let current = Bundle.main.bundleURL
        let parent = current.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else {
            throw NSError(domain: appName, code: 3, userInfo: [NSLocalizedDescriptionKey: "No permission to replace the app in \(parent.path)."])
        }
        let old = work.appendingPathComponent("old.app")
        try fm.moveItem(at: current, to: old)
        do {
            try fm.moveItem(at: newApp, to: current)
        } catch {
            try? fm.moveItem(at: old, to: current)   // put the old one back; nothing lost
            throw error
        }
        try? fm.removeItem(at: old)
        log("update installed: \(info.version) (build \(info.build)) at \(current.path)")

        let alert = NSAlert()
        alert.messageText = "Artifact Hub updated to \(info.version)"
        alert.informativeText = (info.notes.map { $0 + "\n\n" } ?? "") + "Relaunch now to use it, or keep working and it starts next time."
        alert.addButton(withTitle: "Relaunch Now")
        alert.addButton(withTitle: "Later")
        guard let window = controller?.window else { return }
        if !window.isVisible { controller?.showWindow(nil) }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { self.relaunch(current) }
        }
    }

    private func relaunch(_ bundle: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", bundle.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func say(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        if let window = controller?.window, window.isVisible { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}

// MARK: - menu bar

func buildMenu(_ c: HubController) -> NSMenu {
    let main = NSMenu()

    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(NSMenuItem.separator())
    let updates = appMenu.addItem(withTitle: "Check for Updates…", action: #selector(HubController.checkForUpdates(_:)), keyEquivalent: "")
    updates.target = c
    appMenu.addItem(NSMenuItem.separator())
    let login = appMenu.addItem(withTitle: "Open at Login", action: #selector(HubController.toggleOpenAtLogin(_:)), keyEquivalent: "")
    login.target = c
    let logItem = appMenu.addItem(withTitle: "Show Log File", action: #selector(HubController.showLog(_:)), keyEquivalent: "")
    logItem.target = c
    appMenu.addItem(NSMenuItem.separator())
    appMenu.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
    hideOthers.keyEquivalentModifierMask = [.command, .option]
    appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
    appMenu.addItem(NSMenuItem.separator())
    appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let appItem = NSMenuItem(); appItem.submenu = appMenu; main.addItem(appItem)

    let pages = NSMenu(title: "Pages")
    pages.delegate = c
    func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = c
        return item
    }
    _ = add(pages, "Add Page…", #selector(HubController.addPage(_:)), "n")
    _ = add(pages, "Add Current Page…", #selector(HubController.addCurrentPage(_:)), "d")
    _ = add(pages, "Sync Artifacts Now", #selector(HubController.syncArtifactsNow(_:)), "")
    pages.addItem(NSMenuItem.separator())
    _ = add(pages, "Rename Page", #selector(HubController.renameSelectedPage(_:)), "")
    _ = add(pages, "Edit Page Link…", #selector(HubController.editSelectedPage(_:)), "")
    _ = add(pages, "Remove Page", #selector(HubController.removeSelectedPage(_:)), "\u{8}")
    pages.addItem(NSMenuItem.separator())
    _ = add(pages, "Copy Link", #selector(HubController.copyLink(_:)), "c", [.command, .shift])
    _ = add(pages, "Open in Browser", #selector(HubController.openInBrowser(_:)), "o", [.command, .shift])
    pages.addItem(NSMenuItem.separator())
    for i in 0..<9 {
        let item = add(pages, "Page \(i + 1)", #selector(HubController.selectPageByTag(_:)), String(i + 1))
        item.tag = i
    }
    let pagesItem = NSMenuItem(); pagesItem.submenu = pages; main.addItem(pagesItem)

    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(NSMenuItem.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    let editItem = NSMenuItem(); editItem.submenu = edit; main.addItem(editItem)

    let view = NSMenu(title: "View")
    _ = add(view, "Reload", #selector(HubController.reload(_:)), "r")
    _ = add(view, "Return to Saved Link", #selector(HubController.goHome(_:)), "")
    _ = add(view, "Back", #selector(HubController.goBack(_:)), "[")
    _ = add(view, "Forward", #selector(HubController.goForward(_:)), "]")
    view.addItem(NSMenuItem.separator())
    _ = add(view, "Zoom In", #selector(HubController.zoomIn(_:)), "=")
    _ = add(view, "Zoom Out", #selector(HubController.zoomOut(_:)), "-")
    _ = add(view, "Actual Size", #selector(HubController.zoomReset(_:)), "0")
    view.addItem(NSMenuItem.separator())
    let sidebar = view.addItem(withTitle: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
    sidebar.keyEquivalentModifierMask = [.command, .control]
    let viewItem = NSMenuItem(); viewItem.submenu = view; main.addItem(viewItem)

    let windowMenu = NSMenu(title: "Window")
    _ = add(windowMenu, "Show \(appName)   (⌃⌥⌘A from anywhere)", #selector(HubController.showWindow(_:)), "")
    windowMenu.addItem(NSMenuItem.separator())
    windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowMenu.addItem(NSMenuItem.separator())
    windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
    let windowItem = NSMenuItem(); windowItem.submenu = windowMenu; main.addItem(windowItem)
    NSApp.windowsMenu = windowMenu
    return main
}

// MARK: - main
//
// Wrapped in @main: top-level executable statements are only allowed in a file
// named main.swift, and the app is now compiled from several files
// (ArtifactHub.swift + CalendarService.swift + Planner.swift).

@main
enum ArtifactHubApp {
    static func main() {
        log("---- \(appName) \(Updater.currentVersion) (build \(Updater.currentBuild)) starting from \(Bundle.main.bundlePath) ----")
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = HubController()
        HubController.shared = controller
        app.delegate = controller
        app.mainMenu = buildMenu(controller)
        controller.registerHotKey()
        controller.window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        if CommandLine.arguments.contains("--no-updates") { log("updates disabled by --no-updates") } else { controller.updater.start() }
        if CommandLine.arguments.contains("--no-sync") { log("artifact sync disabled by --no-sync") } else { controller.startArtifactSync() }
        app.run()
    }
}
