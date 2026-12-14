import Cocoa
import WebKit
import ApplicationServices

let openWidth: CGFloat = 200
let pillW: CGFloat = 18, pillH: CGFloat = 84

let dataDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/focusbar")

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class FirstClickWeb: WKWebView {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Keep temporary files inside the private directory. Publish only after chmod.
enum PrivateJSON {
    static func prepare(_ url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try protect(dir, type: .typeDirectory, mode: 0o700)
        do {
            try protect(url, type: .typeRegular, mode: 0o600)
        } catch CocoaError.fileReadNoSuchFile {}
    }

    private static func protect(_ url: URL, type: FileAttributeType, mode: Int) throws {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == type else { throw CocoaError(.fileWriteNoPermission) }
        if attrs[.posixPermissions] as? Int != mode {
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
    }

    static func save(_ data: Data, to url: URL, createOnly: Bool = false) throws {
        try prepare(url)
        let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        try protect(temp, type: .typeRegular, mode: 0o600)
        // link fails if another launch already seeded the store.
        let result = createOnly ? link(temp.path, url.path) : rename(temp.path, url.path)
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

func readJSON(_ url: URL) -> Any? {
    guard (try? PrivateJSON.prepare(url)) != nil, let d = try? Data(contentsOf: url) else { return nil }
    return try? JSONSerialization.jsonObject(with: d)
}

@discardableResult func writeJSON(_ obj: Any, _ url: URL) -> Bool {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return false }
    return (try? PrivateJSON.save(data, to: url)) != nil
}

struct TaskRow: Codable {
    let id: UUID
    let title: String
    var done: Bool
    var section: String?
    var done_when: String?
    var done_day: String?
    var notion_id: UUID?
    var notion_source: UUID?
    var pending: Bool?

    init(_ title: String, _ detail: String? = nil, section: String = "quick") {
        id = UUID()
        self.title = title
        self.section = section
        done_when = detail
        done = false
    }
}

enum TaskError: Error { case prioritiesFull }

struct TaskStore {
    let url: URL
    var directory: URL { url.deletingLastPathComponent() }
    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func load() throws -> [TaskRow] {
        try PrivateJSON.prepare(url)
        do {
            let rows = try JSONDecoder().decode([TaskRow].self, from: Data(contentsOf: url))
            guard Set(rows.map(\.id)).count == rows.count,
                  rows.allSatisfy({ ["big3", "quick"].contains($0.section ?? "quick") }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid task list"))
            }
            return rows
        } catch CocoaError.fileReadNoSuchFile {
            let rows = [
                TaskRow("Plan the week", "Three priorities are on the calendar.", section: "big3"),
                TaskRow("Finish the draft", "The last section is written.", section: "big3"),
                TaskRow("Read a chapter", "One idea is in your notes.", section: "big3"),
                TaskRow("Reply to a message"), TaskRow("Water the plants"), TaskRow("Pick up groceries")
            ]
            try PrivateJSON.save(encode(rows), to: url, createOnly: true)
            return rows
        }
    }

    func encode(_ rows: [TaskRow]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(rows)
    }

    private func healthPlan() throws -> [String: Any] {
        let path = file("health.json")
        try PrivateJSON.prepare(path)
        if !FileManager.default.fileExists(atPath: path.path) {
            let plan: [String: Any] = [
                "steps": ["target": 8000, "floor": 5000],
                "sleep_plan": [["from": "2000-01-01", "bed": "23:00", "wake": "07:00"]],
                "coffee": ["cutoff_hours_before_bed": 8],
                "timeline": [
                    ["id": "water", "label": "Drink water", "at": "wake+15"],
                    ["id": "stretch", "label": "Stretch", "at": "10:00"],
                    ["id": "walk", "label": "Take a walk", "at": "12:30"],
                    ["id": "break", "label": "Screen break", "at": "16:00"],
                    ["id": "unwind", "label": "Wind down", "at": "bed-30"]
                ]
            ]
            try PrivateJSON.save(JSONSerialization.data(withJSONObject: plan, options: [.prettyPrinted, .sortedKeys]),
                                 to: path, createOnly: true)
        }
        guard let plan = readJSON(path) as? [String: Any], let items = plan["timeline"] as? [[String: Any]],
              items.allSatisfy({ $0["label"] is String && $0["at"] is String }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid health plan"))
        }
        return plan
    }

    // Share a stable lock with Notion across atomic file replacements. Never hold it over HTTP.
    func update(action: String, value: String = "", section: String = "quick",
                detail: String = "", day: String = "", checked: Bool = false) throws -> Data {
        try PrivateJSON.prepare(url)
        let fd = open(directory.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileWriteNoPermission) }

        var rows = try load()
        var health = try healthPlan()
        var timeline = health["timeline"] as! [[String: Any]]
        let marks = file("ticks.json")
        try PrivateJSON.prepare(marks)
        var ticks: [String: [String: String]] = [:]
        if FileManager.default.fileExists(atPath: marks.path) {
            ticks = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: marks))
        }
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = ISO8601DateFormatter().string(from: Date())
        if action != "read" {
            if section == "health" {
                if action == "tick" {
                    guard timeline.contains(where: { $0["id"] as? String == value }),
                          day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    ticks[day, default: [:]][value] = checked ? now : nil
                    let keep = ticks.keys.sorted().suffix(21)
                    ticks = ticks.filter { keep.contains($0.key) }
                    try PrivateJSON.save(JSONEncoder().encode(ticks), to: marks)
                } else {
                    if action == "add", !title.isEmpty,
                       detail.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil {
                        timeline.append(["id": UUID().uuidString, "label": title, "at": detail])
                    } else if action == "remove" {
                        timeline.removeAll { $0["id"] as? String == value }
                    } else { throw CocoaError(.fileWriteUnknown) }
                    health["timeline"] = timeline
                    guard writeJSON(health, file("health.json")) else { throw CocoaError(.fileWriteUnknown) }
                }
            } else {
                if action == "add", !title.isEmpty, ["quick", "big3"].contains(section) {
                    if section == "big3", rows.filter({ $0.section == "big3" }).count >= 3 {
                        throw TaskError.prioritiesFull
                    }
                    rows.append(TaskRow(title, detail.isEmpty ? nil : detail, section: section))
                } else if let i = rows.firstIndex(where: { $0.id.uuidString == value }) {
                    if action == "tick" || action == "toggle" {
                        rows[i].done = action == "toggle" ? !rows[i].done : checked
                        if rows[i].notion_id != nil {
                            rows[i].pending = true
                        } else {
                            rows[i].done_day = checked && !day.isEmpty ? day : nil
                        }
                    } else if action == "remove" { rows.remove(at: i) }
                } else { throw CocoaError(.fileWriteUnknown) }
                try PrivateJSON.save(encode(rows), to: url)
            }
        }

        // Send only display fields. Credentials and remote page identifiers stay out of WebKit.
        func items(_ section: String) -> [[String: Any]] {
            rows.filter { ($0.section ?? "quick") == section }.map {
                ["id": $0.id.uuidString, "title": $0.title, "done_when": $0.done_when ?? "",
                 "done": $0.done, "done_day": $0.done_day ?? ""]
            }
        }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        var today: [String: Any] = ["big3": items("big3"), "quick": items("quick")]
        if let modified { today["updated"] = ISO8601DateFormatter().string(from: modified) }
        var result: [String: Any] = ["today": today, "health": health, "ticks": ticks,
                                     "steps": NSNull(), "whoop": NSNull(), "sync": NSNull()]
        for (key, name, fields) in [
            ("whoop", "whoop.local.json", ["status", "checked", "recovery", "sleep_hours", "sleep_end", "strain", "steps"]),
            ("sync", "sync.json", ["ran", "status"])
        ] {
            if let data = readJSON(file(name)) as? [String: Any] {
                result[key] = data.filter { fields.contains($0.key) }
            }
        }
        let steps = file("steps.txt")
        if (try? PrivateJSON.prepare(steps)) != nil,
           let text = try? String(contentsOf: steps, encoding: .utf8),
           let count = Int(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")),
           count >= 0, let mod = try? steps.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            result["steps"] = ["value": count, "updated": mod.timeIntervalSince1970 * 1000]
        }
        return try JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
    }
}

final class WindowSession {
    private let lock = NSLock()
    private var cancelled = false
    var active: Bool {
        lock.lock(); defer { lock.unlock() }
        return !cancelled
    }
    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    var panel: Panel!
    var web: FirstClickWeb!
    var blur: NSVisualEffectView!
    var statusItem: NSStatusItem!
    var isOpen = true
    var screenName: String? = nil
    var side = "left"
    var dragTimer: Timer?
    var pageReady = false

    private var lastPayload = ""
    let files = DispatchQueue(label: "com.focusbar.app.files", qos: .userInitiated)
    let store: TaskStore
    let page: URL?

    init(store: TaskStore = TaskStore(url: dataDir.appendingPathComponent("tasks.json")),
         page: URL? = Bundle.main.url(forResource: "index", withExtension: "html")) {
        self.store = store
        self.page = page
        super.init()
    }

    var preferencesURL: URL { store.file("prefs.json") }

    func applicationDidFinishLaunching(_ n: Notification) {
        files.async { [weak self] in
            guard let self else { return }
            let prefs = readJSON(self.preferencesURL) as? [String: Any]
            DispatchQueue.main.async { self.launch(prefs) }
        }
    }

    func startWindowLayout(_ prefs: [String: Any]?) {
        if let p = prefs {
            isOpen = (p["open"] as? Bool) ?? true
            screenName = p["screen"] as? String
            side = (p["side"] as? String) == "right" ? "right" : "left"
        }
    }

    private func launch(_ prefs: [String: Any]?) {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        startWindowLayout(prefs)
        watchFiles()
        buildPanel()
        buildStatusItem()
        updateActivity()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.frontChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.invalidateLayout()
            self?.layout(animate: false)
            self?.nudgeAllWindows()
        }
        if isOpen { deferLayout(1) { $0.nudgeAllWindows() } }
    }

    func savePrefs() {
        var p: [String: Any] = ["open": isOpen, "side": side]
        if let s = screenName { p["screen"] = s }
        files.async { [p, preferencesURL] in writeJSON(p, preferencesURL) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let watcher {
            FSEventStreamStop(watcher)
            FSEventStreamInvalidate(watcher)
            FSEventStreamRelease(watcher)
            self.watcher = nil
        }
        refresh?.cancel()
        isOpen = false
        updateActivity()
        invalidateLayout()
        // Drain queued writes (including an interrupted nudge), then restore
        // only windows we still own. Keep the saved open preference intact.
        restoreWindows()
        windowQueue.sync {}
        files.sync {}
    }

    private var watcher: FSEventStreamRef?
    private var refresh: DispatchWorkItem?
    private static let watched = Set(["tasks.json", "health.json", "ticks.json", "steps.txt",
                                      "whoop.local.json", "sync.json"])

    func watchFiles() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let changed: FSEventStreamCallback = { _, info, count, raw, flags, _ in
            guard let info else { return }
            let owner = Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue()
            guard owner.isOpen else { return }
            let paths = raw.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for i in 0..<count {
                let name = URL(fileURLWithPath: String(cString: paths[i])).lastPathComponent
                if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 || AppDelegate.watched.contains(name) {
                    owner.refresh?.cancel()
                    let job = DispatchWorkItem { [weak owner] in owner?.filesChanged() }
                    owner.refresh = job
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: job)
                    break
                }
            }
        }
        guard let stream = FSEventStreamCreate(nil, changed, &ctx, [store.directory.path] as CFArray,
                    FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35,
                    FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        watcher = stream
    }

    func targetScreen() -> NSScreen {
        let screens = NSScreen.screens
        if let n = screenName, let s = screens.first(where: { $0.localizedName == n }) { return s }
        if let portrait = screens.first(where: { $0.frame.height > $0.frame.width }) { return portrait }
        return NSScreen.main ?? screens[0]
    }

    func frameFor(open: Bool) -> NSRect {
        let vf = targetScreen().visibleFrame
        let right = side == "right"
        if open { return NSRect(x: right ? vf.maxX - openWidth : vf.minX, y: vf.minY, width: openWidth, height: vf.height) }
        return NSRect(x: right ? vf.maxX - pillW : vf.minX, y: vf.midY - pillH / 2, width: pillW, height: pillH)
    }

    func maskImage(_ r: CGFloat, flatLeft: Bool = true) -> NSImage {
        let img = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { rect in
            NSColor.black.set()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            NSRect(x: flatLeft ? 0 : rect.width - r, y: 0, width: r, height: rect.height).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }

    func buildPanel() {
        panel = Panel(contentRect: frameFor(open: isOpen), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true

        let root = NSView(frame: panel.contentLayoutRect)
        root.autoresizingMask = [.width, .height]

        blur = NSVisualEffectView(frame: root.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = maskImage(16)
        blur.isHidden = !isOpen
        root.addSubview(blur)

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "bar")
        web = FirstClickWeb(frame: root.bounds, configuration: cfg)
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = self
        root.addSubview(web)
        panel.contentView = root

        loadPage()
        panel.orderFrontRegardless()
    }

    func loadPage() {
        pageReady = false
        lastPayload = ""
        guard let page else { return }
        web.loadFileURL(page, allowingReadAccessTo: page)
    }

    func allows(_ url: URL?, mainFrame: Bool) -> Bool {
        guard mainFrame, let page, page.isFileURL else { return false }
        return url == page
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = webView === web && allows(action.request.url, mainFrame: action.targetFrame?.isMainFrame == true)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === web, allows(webView.url, mainFrame: true) else { return }
        pageReady = true
        layout(animate: false)
        filesChanged()
    }

    func filesChanged(action: String = "read", value: String = "", section: String = "quick",
                      detail: String = "", day: String = "", checked: Bool = false) {
        guard pageReady, isOpen || action != "read" else { return }
        files.async { [store, weak self] in
            let payload: String
            let failure: String
            do {
                payload = String(decoding: try store.update(action: action, value: value, section: section,
                                                            detail: detail, day: day, checked: checked), as: UTF8.self)
                failure = ""
            } catch TaskError.prioritiesFull {
                payload = ""
                failure = "full"
            } catch is DecodingError {
                payload = ""
                failure = "invalid"
            } catch {
                payload = ""
                failure = "storage"
            }
            DispatchQueue.main.async {
                guard let self, self.pageReady, self.allows(self.web.url, mainFrame: true) else { return }
                if action == "read", !payload.isEmpty, self.lastPayload == payload { return }
                self.lastPayload = payload
                self.web.callAsyncJavaScript("render(payload, action, failure)",
                                             arguments: ["payload": payload, "action": action, "failure": failure],
                                             in: nil, in: .page, completionHandler: nil)
            }
        }
    }

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        let frame = message.frameInfo
        guard pageReady, message.webView === web, frame.securityOrigin.protocol == "file",
              frame.securityOrigin.host.isEmpty, allows(frame.request.url, mainFrame: frame.isMainFrame),
              allows(web.url, mainFrame: true), let body = message.body as? [String: String],
              let action = body["action"] else { return }
        switch action {
        case "toggle": toggle()
        case "dragStart": beginDrag()
        case "add", "remove", "tick":
            guard let value = body["value"], let section = body["section"] else { return }
            filesChanged(action: action, value: value, section: section, detail: body["detail"] ?? "",
                         day: body["day"] ?? "", checked: body["done"] == "true")
        default: break
        }
    }

    @objc func openData() { NSWorkspace.shared.open(dataDir) }

    func layout(animate: Bool) {
        blur.isHidden = !isOpen
        blur.maskImage = maskImage(16, flatLeft: side == "left")
        panel.setFrame(frameFor(open: isOpen), display: true, animate: animate)
        web.evaluateJavaScript("window.setSide && window.setSide('\(side)'); window.setOpen && window.setOpen(\(isOpen))")
    }

    // MARK: status menu
    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "◧"
        rebuildMenu()
    }

    func rebuildMenu() {
        let m = NSMenu()
        m.addItem(withTitle: isOpen ? "Tuck bar away" : "Show bar", action: #selector(toggle), keyEquivalent: "").target = self
        m.addItem(withTitle: side == "left" ? "Move to right edge" : "Move to left edge", action: #selector(flipSide), keyEquivalent: "").target = self
        m.addItem(withTitle: "Reload", action: #selector(reload), keyEquivalent: "").target = self
        m.addItem(withTitle: "Open data folder", action: #selector(openData), keyEquivalent: "").target = self
        let sub = NSMenu()
        for s in NSScreen.screens {
            let it = NSMenuItem(title: s.localizedName, action: #selector(pickScreen(_:)), keyEquivalent: "")
            it.target = self
            it.state = (s == targetScreen()) ? .on : .off
            sub.addItem(it)
        }
        let sItem = NSMenuItem(title: "Screen", action: nil, keyEquivalent: "")
        sItem.submenu = sub
        m.addItem(sItem)
        m.addItem(.separator())
        m.addItem(withTitle: "Quit FocusBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = m
    }

    @objc func pickScreen(_ sender: NSMenuItem) {
        invalidateLayout()
        if isOpen { restoreWindows() }
        screenName = sender.title
        savePrefs()
        layout(animate: false)
        if isOpen { nudgeAllWindows() }
        rebuildMenu()
    }

    @objc func reload() { if pageReady { filesChanged() } else { loadPage() } }

    @objc func flipSide() {
        invalidateLayout()
        if isOpen { restoreWindows() }
        side = side == "left" ? "right" : "left"
        savePrefs(); layout(animate: false)
        if isOpen { nudgeAllWindows() }
        rebuildMenu()
    }

    // Drag the bar by its pill; on release it snaps to the nearest side of the screen under the cursor.
    func beginDrag() {
        guard dragTimer == nil else { return }
        invalidateLayout()
        if isOpen { restoreWindows() }
        let start = NSEvent.mouseLocation
        let startFrame = panel.frame
        dragTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self, self.dragTimer === t else { t.invalidate(); return }
            let p = NSEvent.mouseLocation
            if NSEvent.pressedMouseButtons & 1 == 0 {
                t.invalidate(); self.dragTimer = nil; self.endDrag(at: p); return
            }
            var f = startFrame
            f.origin.x += p.x - start.x
            f.origin.y += p.y - start.y
            self.panel.setFrame(f, display: true)
        }
    }

    func endDrag(at p: NSPoint) {
        let scr = NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? targetScreen()
        screenName = scr.localizedName
        side = p.x < scr.frame.midX ? "left" : "right"
        savePrefs()
        layout(animate: true)
        if isOpen { deferLayout(0.3) { $0.nudgeAllWindows() } }
        rebuildMenu()
    }
    @objc func toggle() {
        invalidateLayout()
        isOpen.toggle()
        updateActivity()
        filesChanged()
        savePrefs()
        if isOpen {
            layout(animate: true)
            nudgeAllWindows()
        } else {
            restoreWindows()
            web.evaluateJavaScript("window.setOpen && window.setOpen(false)")
            deferLayout(0.18) { $0.layout(animate: false) }
        }
        rebuildMenu()
    }
    func axScreenRect() -> CGRect {
        let primaryH = NSScreen.screens[0].frame.height
        let f = targetScreen().visibleFrame
        return CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)
    }

    let windowQueue = DispatchQueue(label: "com.focusbar.app.windows", qos: .userInitiated)
    private(set) var session = WindowSession()
    private var windowFrames = WindowFrames()

    func invalidateLayout() {
        session.cancel()
        session = WindowSession()
        pendingNudge?.cancel()
        dragTimer?.invalidate()
        dragTimer = nil
    }

    func deferLayout(_ delay: TimeInterval, _ body: @escaping (AppDelegate) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, session, isOpen] in
            guard let self, session.active, self.isOpen == isOpen else { return }
            body(self)
        }
    }

    var fallback: Timer?
    var nudgeTimer: Timer?
    var observer: AXObserver?
    var observedPID: pid_t?
    var pendingNudge: DispatchWorkItem?

    func updateActivity() {
        fallback?.invalidate()
        fallback = nil
        nudgeTimer?.invalidate()
        nudgeTimer = nil
        frontChanged()
        guard isOpen else { return }
        fallback = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.filesChanged() }
        fallback?.tolerance = 60
        let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.frontChanged()
        }
        timer.tolerance = 3
        nudgeTimer = timer
    }

    func frontChanged() {
        pendingNudge?.cancel()
        let pid = isOpen && AXIsProcessTrusted() ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
        if let observer, observedPID != pid {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.observer = nil
        }
        observedPID = pid
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier else { return }
        scheduleNudge()
        guard observer == nil else { return }
        windowQueue.async { [weak self, session] in
            guard session.active, AXIsProcessTrusted(), let self else { return }
            var created: AXObserver?
            let callback: AXObserverCallback = { _, _, _, info in
                guard let info else { return }
                Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue().scheduleNudge()
            }
            guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                         kAXMovedNotification, kAXResizedNotification, kAXWindowDeminiaturizedNotification] {
                AXObserverAddNotification(created, app, name as CFString, Unmanaged.passUnretained(self).toOpaque())
            }
            DispatchQueue.main.async {
                guard session.active, self.isOpen, self.observedPID == pid, self.observer == nil else { return }
                self.observer = created
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
            }
        }
    }

    func scheduleNudge() {
        pendingNudge?.cancel()
        guard isOpen, dragTimer == nil else { return }
        let job = DispatchWorkItem { [weak self, session] in
            guard let self, session.active, self.isOpen, self.dragTimer == nil,
                  let app = NSWorkspace.shared.frontmostApplication else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 { self.scheduleNudge(); return }
            self.adjust([app], restoring: false, bounded: true)
        }
        pendingNudge = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: job)
    }

    func nudgeAllWindows() {
        guard isOpen, dragTimer == nil else { return }
        adjust(NSWorkspace.shared.runningApplications, restoring: false)
    }

    func restoreWindows() { adjust([], restoring: true) }

    var windowPass: (WindowWork, [pid_t], Bool, Bool) -> Void = { work, pids, restoring, bounded in
        guard work.active, AXIsProcessTrusted() else { return }
        if restoring {
            for window in work.frames.moves.keys { work.apply(window, restoring: true) }
        } else {
            for pid in pids {
                guard work.active else { return }
                work.apply(pid, bounded: bounded)
            }
        }
    }

    func adjust(_ apps: [NSRunningApplication], restoring: Bool, bounded: Bool = false) {
        let me = ProcessInfo.processInfo.processIdentifier
        let pids = apps.filter { $0.activationPolicy == .regular && $0.processIdentifier != me }.map(\.processIdentifier)
        // Restores are deliberate FIFO cleanup of the previous geometry.
        // Only nudges belong to the open session.
        let work = WindowWork(scr: axScreenRect(), side: side,
                              session: restoring ? nil : session,
                              frames: windowFrames)
        if restoring { windowFrames = WindowFrames() }
        windowQueue.async { [windowPass] in
            if restoring && work.frames.moves.isEmpty { return }
            windowPass(work, pids, restoring, bounded)
        }
    }
}

// Only accessed on windowQueue. A restore inherits the previous layout's
// records, even if a position write is still in flight when the user tucks.
final class WindowFrames {
    struct Move {
        let original: CGRect
        var applied: CGRect
    }
    var moves = [AXUIElement: Move]()
}

// Capture geometry on the main thread. All potentially slow cross-app AX
// calls run in order, including restore-before-move on screen/side changes.
struct WindowWork {
    let scr: CGRect
    let side: String
    var session: WindowSession? = nil
    var frames = WindowFrames()
    var active: Bool { session?.active ?? true }

    func windows(of pid: pid_t) -> [AXUIElement] {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.3)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(a, kAXWindowsAttribute as CFString, &v) == .success else { return [] }
        return v as? [AXUIElement] ?? []
    }

    func attr(_ w: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(w, name as CFString, &v) == .success ? v : nil
    }

    func frameOf(_ w: AXUIElement) -> CGRect? {
        guard let pv = attr(w, kAXPositionAttribute), let sv = attr(w, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    func move(_ window: AXUIElement, from current: CGRect, restoring: Bool,
              position: (CGPoint) -> Bool, size: (CGSize) -> Bool, observe: () -> CGRect?) {
        guard active else { return }
        let prior = frames.moves[window]
        let target: CGRect
        if restoring {
            // A manual resize or move since the nudge takes precedence.
            guard let prior, current == prior.applied else { return }
            target = prior.original
        } else {
            // The observed result is final even when AX clamped the request.
            // A manual change starts a new baseline, including a move clear.
            if prior?.applied == current { return }
            frames.moves.removeValue(forKey: window)
            guard let next = adjusted(current) else { return }
            target = next
        }
        let positioned = active && position(target.origin)
        let resized = active && size(target.size)
        // AX success can mean a constrained move. Read back once on the same
        // serial queue, even when tuck cancelled the remaining write. We cannot
        // safely claim ownership of a frame we never observed.
        guard !restoring, positioned || resized, let applied = observe(), applied != current else { return }
        frames.moves[window] = .init(original: current, applied: applied)
    }

    func candidate(_ w: AXUIElement, _ scr: CGRect) -> CGRect? {
        if (attr(w, kAXSubroleAttribute) as? String) != (kAXStandardWindowSubrole as String) { return nil }
        if (attr(w, kAXMinimizedAttribute) as? Bool) == true { return nil }
        if (attr(w, "AXFullScreen") as? Bool) == true { return nil }
        guard let f = frameOf(w) else { return nil }
        let mid = CGPoint(x: f.midX, y: f.midY)
        guard scr.contains(mid) || scr.contains(CGPoint(x: f.minX + 40, y: f.minY + 10)) else { return nil }
        return f
    }

    func apply(_ pid: pid_t, bounded: Bool) {
        let deadline = DispatchTime.now() + 0.5
        for w in windows(of: pid) {
            guard active else { return }
            if bounded && DispatchTime.now() > deadline { break }
            apply(w, restoring: false)
        }
    }

    func apply(_ w: AXUIElement, restoring: Bool) {
        AXUIElementSetMessagingTimeout(w, 0.3)
        guard let f = candidate(w, scr) else { return }
        move(w, from: f, restoring: restoring, position: { point in
            var p = point
            guard let value = AXValueCreate(.cgPoint, &p), active else { return false }
            return AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, value) == .success
        }, size: { dimensions in
            var s = dimensions
            guard let value = AXValueCreate(.cgSize, &s), active else { return false }
            return AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, value) == .success
        }, observe: { frameOf(w) })
    }

    func adjusted(_ f: CGRect) -> CGRect? {
        guard active else { return nil }
        var nf = f
        if side == "left" {
            let edge = scr.minX + openWidth
            guard f.minX < edge - 1 else { return nil }
            nf.origin.x = edge
            let shrunk = f.maxX - edge
            if f.maxX <= scr.maxX + 2 && shrunk >= 420 { nf.size.width = shrunk }
        } else {
            let edge = scr.maxX - openWidth
            guard f.maxX > edge + 1 else { return nil }
            let shrunk = edge - f.minX
            if f.minX >= scr.minX - 2 && shrunk >= 420 { nf.size.width = shrunk } else { nf.origin.x = edge - f.width }
        }
        return nf
    }
}

#if FOCUSBAR_TESTS
try runSidebarTests()
#else
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#endif
