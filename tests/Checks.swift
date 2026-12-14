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
    precondition(seed.count == 6 && seed.prefix(3).allSatisfy { $0.section == "big3" })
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
    precondition(saved.count == 7 && saved[0].done && saved[6].title == "Read a chapter")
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

    let legacy = [["id": UUID().uuidString, "title": "Keep me", "done": true] as [String: Any]]
    precondition(writeJSON(legacy, store.url))
    let existing = try store.load()
    precondition(existing.count == 1 && existing[0].done && existing[0].section == nil)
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
    let rect = CGRect(x: 0, y: 0, width: 1400, height: 900)
    let other = AXUIElementCreateApplication(getpid() + 1)
    do {
        let work = WindowWork(scr: rect, side: "left")
        var frame = rect
        var widths: [CGFloat] = []
        for _ in 1...4 {
            work.move(window, from: frame, restoring: false, position: {
                frame.origin.x = min(160, $0.x)
                return true
            }, size: { frame.size = $0; return true }, observe: { frame })
            widths.append(frame.width)
        }
        print("Four constrained nudges \(widths)")
        precondition(widths == [1200, 1200, 1200, 1200])
        work.move(window, from: frame, restoring: true, position: { frame.origin = $0; return true },
                  size: { frame.size = $0; return true }, observe: { frame })
        precondition(frame == rect)
        let edited = CGRect(x: 40, y: 20, width: 980, height: 400)
        frame = edited
        for restoring in [false, true] {
            work.move(window, from: frame, restoring: restoring, position: { frame.origin = $0; return true },
                      size: { frame.size = $0; return true }, observe: { frame })
        }
        precondition(frame == edited)
    }
    do {
        let session = WindowSession()
        let nudge = WindowWork(scr: rect, side: "left", session: session)
        let restore = WindowWork(scr: rect, side: "left", frames: nudge.frames)
        var frame = rect
        nudge.move(window, from: frame, restoring: false, position: {
            precondition($0.x == 200)
            frame.origin = CGPoint(x: 160, y: $0.y)
            session.cancel()
            return true
        }, size: { _ in fatalError("cancelled resize") }, observe: { frame })
        restore.move(window, from: frame.offsetBy(dx: 10, dy: 0), restoring: true,
                     position: { _ in fatalError("manual move") }, size: { _ in fatalError("manual resize") }, observe: { frame })
        restore.move(window, from: frame, restoring: true, position: { frame.origin = $0; return true },
                     size: { frame.size = $0; return true }, observe: { frame })
        precondition(frame == rect, "Tuck left constrained frame at \(frame)")
    }
    // AppKit itself clamps an accessibility write to this hidden window's
    // minimum width. No cross-process permissions or live windows are used.
    do {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fixture = NSWindow(contentRect: rect, styleMask: [.borderless, .resizable],
                               backing: .buffered, defer: false)
        fixture.isReleasedWhenClosed = false
        defer { fixture.close() }
        fixture.minSize = CGSize(width: 1240, height: 300)
        let screen = fixture.accessibilityFrame()
        let nudge = WindowWork(scr: screen, side: "right")
        let restore = WindowWork(scr: screen, side: "right", frames: nudge.frames)
        func position(_ point: CGPoint) -> Bool {
            fixture.setAccessibilityFrame(CGRect(origin: point, size: fixture.accessibilityFrame().size))
            return true
        }
        func resize(_ size: CGSize) -> Bool {
            fixture.setAccessibilityFrame(CGRect(origin: fixture.accessibilityFrame().origin, size: size))
            return true
        }
        nudge.move(window, from: screen, restoring: false, position: position, size: resize,
                   observe: { fixture.accessibilityFrame() })
        let applied = fixture.accessibilityFrame()
        precondition(applied.width == 1240 && nudge.frames.moves[window]?.applied == applied)
        restore.move(window, from: applied, restoring: true, position: position, size: resize,
                     observe: { fixture.accessibilityFrame() })
        precondition(fixture.accessibilityFrame() == screen && !fixture.isVisible)
        nudge.move(other, from: screen, restoring: false, position: { _ in true },
                   size: { _ in true }, observe: { nil })
        precondition(nudge.frames.moves[other] == nil)
        print("Constrained position and hidden AppKit accessibility frame restoration passed")
    }
    for x in [-1440, 0, 1728] {
        let screen = CGRect(x: x, y: -300, width: 1400, height: 900)
        for side in ["left", "right"] {
            for interrupted in [true, false] {
                let session = WindowSession()
                let nudge = WindowWork(scr: screen, side: side, session: session)
                let restore = WindowWork(scr: screen, side: side, frames: nudge.frames)
                var frame = screen
                nudge.move(window, from: frame, restoring: false, position: {
                    frame.origin = $0
                    if interrupted { session.cancel() }
                    return true
                }, size: { frame.size = $0; return true }, observe: { frame })
                precondition(frame.width == (interrupted ? 1400 : 1200))
                precondition(frame.minX == screen.minX + (side == "left" ? 200 : 0))
                if !interrupted { precondition(nudge.adjusted(frame) == nil) }
                session.cancel()
                let unexpectedPosition: (CGPoint) -> Bool = { _ in fatalError("unexpected move") }
                let unexpectedSize: (CGSize) -> Bool = { _ in fatalError("unexpected resize") }
                nudge.move(other, from: screen, restoring: false, position: unexpectedPosition, size: unexpectedSize, observe: { frame })
                restore.move(other, from: frame, restoring: true, position: unexpectedPosition, size: unexpectedSize, observe: { frame })
                restore.move(window, from: frame.offsetBy(dx: 10, dy: 0), restoring: true,
                             position: unexpectedPosition, size: unexpectedSize, observe: { frame })
                restore.move(window, from: frame, restoring: true, position: { frame.origin = $0; return true },
                             size: { frame.size = $0; return true }, observe: { frame })
                precondition(frame == screen, "Failed to restore \(side) window after tuck")
            }
        }
    }
    print("Both edges, multiple displays and interrupted window moves passed")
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
    let view = FirstClickWeb(frame: NSRect(x: 0, y: 0, width: 200, height: 850), configuration: config)
    delegate.web = view
    delegate.blur = NSVisualEffectView()
    delegate.panel = Panel()
    view.navigationDelegate = delegate
    delegate.statusItem = NSStatusItem()
    delegate.windowPass = { _, _, _, _ in } // Never move another app during tests.
    delegate.watchFiles()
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
    wait { js("document.querySelectorAll('.big').length === 3") }
    precondition(js("""
        ['Big 3','Quick Tasks','Health Tasks'].every((name,i)=>document.querySelectorAll('h2')[i].textContent.startsWith(name))
        && document.querySelectorAll('.q').length===3 && !!find('.next') && !!find('.ring')
        && !find('.wstats') && !find('#foot').textContent.includes('WHOOP')
        && find('#bigc').textContent==='0/3' && !!find('.now .w') && !!minuteTimer
        && dayKey(new Date(2025,0,2,3,59))==='2025-01-01' && dayKey(new Date(2025,0,2,4))==='2025-01-02'
        """))
    _ = js("find('.now .ck').click()")
    wait { js("JSON.parse(saved).today.big3[0].done && find('#bigc').textContent==='1/3' && find('.now .t').textContent==='Finish the draft'") }
    _ = js("fullDay=true; draw(); find('.full .tk').click()")
    wait { js("Object.keys(JSON.parse(saved).ticks[dayKey()]||{}).length===1 && !!find('.full .done')") }
    _ = js("find('.q').click()")
    wait { js("JSON.parse(saved).today.quick[0].done && find('#qc').textContent==='1/3'") }
    _ = js("find('[data-more]').click(); find('.q.done').click()")
    wait { js("!JSON.parse(saved).today.quick[0].done") }
    precondition(writeJSON(["access_token": "fixture"], store.file("whoop.json")))
    precondition(writeJSON(["recovery": 84, "sleep_hours": 7.6, "strain": 9.2, "status": "ok",
                            "checked": ISO8601DateFormatter().string(from: Date()), "steps": 3200],
                           store.file("whoop.local.json")))
    wait { js("find('#stats').textContent.includes('84%') && find('#stats').textContent.includes('7.6h') && find('#stats').textContent.includes('9.2') && !saved.includes('fixture')") }
    let steps = store.file("steps.txt")
    try "4,000".write(to: steps, atomically: true, encoding: .utf8)
    wait { js("D.steps?.value === 4000") }
    try "4500".write(to: steps, atomically: false, encoding: .utf8)
    wait { js("D.steps?.value === 4500") }
    precondition(js("!complete({done:true,done_day:'2000-01-01'}) && complete({done:true,done_day:dayKey()})"))
    for name in ["health.json", "ticks.json", "whoop.local.json", "steps.txt"] {
        let attributes = try FileManager.default.attributesOfItem(atPath: store.file(name).path)
        precondition(attributes[.posixPermissions] as? Int == 0o600)
    }
    print("WebKit sections, completion, daily timeline and live WHOOP refresh passed")
    _ = js("find('#heading-quick button').click()")
    let fm = FileManager.default
    try fm.setAttributes([.immutable: true], ofItemAtPath: store.url.path)
    defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: store.url.path) }
    precondition(js("find('input').value='Walk'; find('form').requestSubmit(); find('input').value === 'Walk'"))
    wait { js("find('#notice').textContent.includes('permissions')") }
    precondition(js("find('input').value === 'Walk'"))
    try fm.setAttributes([.immutable: false], ofItemAtPath: store.url.path)
    _ = js("find('form').requestSubmit(); find('form').requestSubmit()")
    wait { js("find('input').value === '' && document.querySelectorAll('.q').length === 4") }
    delegate.files.sync {}
    let reopened = try TaskStore(url: store.url).load()
    precondition(reopened.count == 7 && reopened.last?.title == "Walk")
    print("Bundled page policy, failed save, retry and reopen passed")
    _ = js("find('#heading-health button').click(); field.value='Test break'; form.requestSubmit()")
    wait { js("D.health.timeline.length===6 && !field.value") }
    _ = js(#"find('.full [data-title="Test break"] .remove').click()"#)
    wait { js("D.health.timeline.length===5") }
    _ = js("find('#heading-big3 button').click(); field.value='Fourth'; form.requestSubmit()")
    wait { js("find('#notice').textContent.includes('priority') && field.value==='Fourth'") }
    _ = js("find('.big .remove').click()")
    wait { js("D.today.big3.length===2") }
    _ = js("form.requestSubmit()")
    wait { js("D.today.big3.length===3 && D.today.big3[2].title==='Fourth'") }
    delegate.side = "right"
    delegate.layout(animate: false)
    precondition(js("document.body.classList.contains('right')"))
    func clickHandle() {
        _ = js("H.dispatchEvent(new MouseEvent('mousedown')); window.dispatchEvent(new MouseEvent('mouseup'))")
    }
    clickHandle()
    wait { !delegate.isOpen && delegate.panel.frame.width == pillW && js("document.body.classList.contains('closed') && minuteTimer===null") }
    precondition(delegate.fallback == nil && delegate.nudgeTimer == nil)
    clickHandle()
    wait { delegate.isOpen && delegate.panel.frame.width == openWidth && js("!document.body.classList.contains('closed')") }
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    precondition((readJSON(store.file("prefs.json")) as? [String: Any])?["open"] as? Bool == true)
    print("Section editing, dotted handle tuck, reopen and quit passed")
}
