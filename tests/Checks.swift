import Cocoa
import WebKit

func runSidebarTests() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = TaskStore(url: dir.appendingPathComponent("tasks.json"))
    let oldMask = umask(0)
    defer { umask(oldMask) }
    let prefs = dir.appendingPathComponent("prefs.json")
    let fm = FileManager.default
    func checkModes() throws {
        for (url, expected) in [(dir, 0o700), (store.url, 0o600), (prefs, 0o600)] {
            let attrs = try fm.attributesOfItem(atPath: url.path)
            precondition(attrs[.posixPermissions] as? Int == expected)
        }
    }
    let seed = try store.load()
    precondition(seed.count == 3)
    precondition(writeJSON(["open": true], prefs))
    try checkModes()
    for url in [dir, store.url, prefs] {
        try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: url.path)
    }
    _ = try store.load()
    precondition(readJSON(prefs) != nil)
    try checkModes()
    precondition(writeJSON(["open": false], prefs))
    _ = try store.update(action: "toggle", value: seed[0].id.uuidString)
    _ = try store.update(action: "add", value: "  Read a chapter  ")
    try checkModes()
    umask(oldMask)
    let saved = try store.load()
    precondition(saved.count == 4 && saved[0].done && saved[3].title == "Read a chapter")
    for row in saved { _ = try store.update(action: "remove", value: row.id.uuidString) }
    let empty = try store.load()
    precondition(empty.isEmpty)
    let invalid = Data("[".utf8)
    try invalid.write(to: store.url)
    do {
        _ = try store.update(action: "add", value: "Walk")
        fatalError("Expected decoding error")
    } catch is DecodingError {}
    let unchanged = try Data(contentsOf: store.url)
    precondition(unchanged == invalid)
    print("Task persistence and invalid file protection passed")

    try fm.removeItem(at: store.url)
    try checkPage(store)

    let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let window = AXUIElementCreateApplication(getpid())
    let session = WindowSession()
    let work = WindowWork(scr: screen, side: "left", session: session)
    var frame = screen
    func simulate(_ restore: Bool) {
        work.move(window, from: frame, restoring: restore,
                  position: { frame.origin = $0; return true },
                  size: { frame.size = $0; return true }, observe: { frame })
    }
    simulate(false)
    precondition(frame.minX == openWidth && frame.maxX == screen.maxX)
    simulate(true)
    precondition(frame == screen)
    simulate(false)
    frame.origin.y += 15
    let manual = frame
    simulate(true)
    precondition(frame == manual)
    session.cancel()
    precondition(work.adjusted(screen) == nil)
    print("Simulated restore, manual move and cancellation passed")
}

private func checkPage(_ store: TaskStore) throws {
    _ = NSApplication.shared
    let page = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("index.html")
    let delegate = AppDelegate(store: store, page: page)
    precondition(delegate.allows(page, mainFrame: true))
    precondition(!delegate.allows(page, mainFrame: false))
    precondition(!delegate.allows(store.url, mainFrame: true))
    precondition(!delegate.allows(URL(string: "about:blank"), mainFrame: true))
    let config = WKWebViewConfiguration()
    config.userContentController.add(delegate, name: "bar")
    defer { config.userContentController.removeScriptMessageHandler(forName: "bar") }
    let view = FirstClickWeb(frame: .zero, configuration: config)
    delegate.web = view
    delegate.blur = NSVisualEffectView()
    delegate.panel = Panel()
    view.navigationDelegate = delegate
    delegate.loadPage()

    func wait(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            precondition(Date() < deadline, "WebKit timeout")
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
    func js(_ script: String) -> Bool {
        var result: Bool?
        view.evaluateJavaScript(script) { value, error in
            precondition(error == nil, String(describing: error))
            result = value as? Bool ?? false
        }
        wait { result != nil }
        return result == true
    }
    wait { delegate.pageReady }
    wait { js("document.querySelectorAll('li').length === 3") }
    let fm = FileManager.default
    try fm.setAttributes([.immutable: true], ofItemAtPath: store.url.path)
    defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: store.url.path) }
    precondition(js("find('input').value='Walk'; find('form').requestSubmit(); find('input').value === 'Walk'"))
    wait { js("find('#count').textContent.includes('permissions')") }
    precondition(js("find('input').value === 'Walk'"))
    try fm.setAttributes([.immutable: false], ofItemAtPath: store.url.path)
    _ = js("find('form').requestSubmit(); find('form').requestSubmit()")
    wait { js("find('input').value === '' && document.querySelectorAll('li').length === 4") }
    delegate.files.sync {}
    let reopened = try TaskStore(url: store.url).load()
    precondition(reopened.count == 4 && reopened.last?.title == "Walk")
    print("Bundled page policy, failed save, retry and reopen passed")
}
