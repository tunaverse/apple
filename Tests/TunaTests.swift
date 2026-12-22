import Foundation
import Testing
import WebKit

@Test(arguments: [
    ("tuna.example.org", "https://tuna.example.org/"), ("localhost:7339", "http://localhost:7339/"), (" 127.0.0.1:80/x ", "http://127.0.0.1:80/x"),
    ("localhost.example.org", "https://localhost.example.org/"), ("http://box:7339", "http://box:7339/"), ("", nil), ("ftp://box", nil), ("https://", nil),
])
func typedAddress(_ typed: String, _ address: String?) {
    #expect(Instances.url(typed: typed)?.absoluteString == address)
}

@Test func savedInstancesLast() {
    let name = "tests-\(UUID())", defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let url = URL(string: "https://tuna.example.org/")!
    let first = Instances(defaults: defaults)
    first.open(url)
    first.open(url)
    #expect(Instances(defaults: defaults).saved == [url])
    #expect(Instances(defaults: defaults).current == .remote(url))
    first.remove(url)
    #expect(Instances(defaults: defaults).saved.isEmpty)
    #expect(Instances(defaults: defaults).current == nil)
}

@Test func socketIsNamedAsTunaNamesIt() {
    #expect(LocalTuna.key("/Users/jay/.local/share/tuna") == "95b4b50998c5f44a")
    #expect(LocalTuna.socket(in: ["HOME": "/h", "XDG_RUNTIME_DIR": "/r"]) == "/r/tuna/server/" + LocalTuna.key("/h/.local/share/tuna"))
    #expect(LocalTuna.socket(in: ["HOME": "/h", "XDG_RUNTIME_DIR": ""]).hasPrefix("/tmp/tuna-\(getuid())/tuna/server/"))
}

@Test func environmentIsReadPastWhatTheShellPrints() async {
    let output = Data("welcome\n--tuna-environment--A=1\0B=x=y\nz\0SHLVL=2\0--tuna-environment--bye".utf8)
    #expect(ShellEnvironment.parse(output) == ["A": "1", "B": "x=y\nz"])
    #expect(ShellEnvironment.parse(Data("no marks".utf8)) == nil)
    #expect(await ShellEnvironment.resolve(shell: "/bin/sh")["PATH"] != nil)
}

@Test func aShellThatHangsIsGivenUp() async {
    let began = ContinuousClock.now
    #expect(await run("/bin/sh", ["-c", "sleep 20 & sleep 20"], environment: [:], timeout: .milliseconds(300)) == nil)
    #expect(ContinuousClock.now - began < .seconds(5))
}

private let tunaPage = "<script>tunaApp.heard = []; tunaApp.addEventListener('message', (e) => tunaApp.heard.push(JSON.parse(e.data)))</script>"

@MainActor private func post(_ message: String, in page: InstancePage) async throws {
    _ = try await page.view.callAsyncJavaScript("tunaApp.postMessage(message)", arguments: ["message": message], in: nil, contentWorld: .page)
}

/// Makes `address` the instance shown, and gives it a page as if `origin` had served it.
@MainActor private func show(_ html: String, from origin: String, as address: String, in page: InstancePage) async throws {
    page.load(URL(string: address)!)
    page.view.loadHTMLString(html + "<title>\(origin)</title>", baseURL: URL(string: origin))
    for _ in 0..<200 where page.view.title != origin || page.view.isLoading { try await Task.sleep(for: .milliseconds(50)) }
    #expect(page.view.title == origin)
}

/// What the page has been told since the last time it was asked.
@MainActor private func heard(in page: InstancePage) async throws -> [[String: Any]] {
    try await page.view.callAsyncJavaScript("return tunaApp.heard.splice(0)", contentWorld: .page) as? [[String: Any]] ?? []
}

@MainActor @Test func thePageLearnsTheSpaceOfTheWindowButtons() async throws {
    let name = "tests-\(UUID())", defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = Settings(defaults: defaults)
    let main = TunaWindow(instances: Instances(defaults: defaults), tuna: LocalTuna(environment: [:], defaults: defaults), settings: settings)
    let address = "http://localhost:7339/"
    try await show(tunaPage, from: address, as: address, in: main.page)
    try await post(#"{"type":"hello"}"#, in: main.page)
    let first = try #require(try await heard(in: main.page).first)
    #expect(first["type"] as? String == "app")
    #expect(first["system"] as? String == "macos")
    #expect(first["abilities"] as? [String] == ["open-url"])
    #expect(first["buttons"] is NSNull)

    func buttons() async throws -> [String: Double]? { try await heard(in: main.page).last?["buttons"] as? [String: Double] }
    settings.titleBar = .integrated
    main.applyTitleBar()
    let space = try #require(try await buttons())
    let close = main.window.standardWindowButton(.closeButton)!, zoom = main.window.standardWindowButton(.zoomButton)!
    #expect(space["left"] == Double(zoom.convert(zoom.bounds, to: nil).maxX + close.convert(close.bounds, to: nil).minX))
    #expect(space["right"] == 0)
    #expect((20...60).contains(space["height"] ?? 0))
    main.page.view.pageZoom = 1.5
    main.page.sendApp()
    let zoomed = try #require(try await buttons())
    #expect(abs(zoomed["left"]! * 1.5 - space["left"]!) < 0.001)
    #expect(abs(zoomed["height"]! * 1.5 - space["height"]!) < 0.001)
    settings.titleBar = .full
    main.applyTitleBar()
    #expect(try await heard(in: main.page).last?["buttons"] is NSNull)
}

@MainActor @Test(arguments: [
    ("http://localhost:7339/", "http://localhost:7339/other", true), ("http://localhost:7339/", "http://localhost:7340/", false),
    ("http://localhost:7339/", "https://localhost:7339/", false), ("http://localhost:7339/", "http://localhost/", false),
    ("http://localhost:7339/", "http://127.0.0.1:7339/", false), ("https://Box.example/", "https://box.example:443/", true),
    ("https://box.example:443/", "https://box.example/", true), ("http://[::1]:7339/", "http://[::1]:7339/", true),
    ("https://b\u{fc}cher.example/", "https://xn--bcher-kva.example/", true),
])
func onlyTheInstanceShownIsHeard(address: String, origin: String, isHeard: Bool) async throws {
    let page = InstancePage(view: WKWebView(frame: .zero, configuration: InstancePage.configuration()))
    try await show(tunaPage, from: origin, as: address, in: page)
    try await post(#"{"type":"hello"}"#, in: page)
    #expect(try await heard(in: page).count == (isHeard ? 1 : 0))
}

@MainActor @Test func aMessageIsCheckedBeforeItIsDone() async throws {
    let page = InstancePage(view: WKWebView(frame: .zero, configuration: InstancePage.configuration()))
    var opened: [String] = [], drags = 0, doubleClicks = 0
    page.onOpenOutside = { opened.append($0.absoluteString) }
    page.onDragWindow = { drags += 1 }
    page.onTitleBarDoubleClick = { doubleClicks += 1 }
    let address = "http://localhost:7339/"
    let frame = "<iframe srcdoc=\"<script>webkit.messageHandlers.tunaApp.postMessage(JSON.stringify({ type: 'drag-window' })); parent.framePosted = true</script>\"></iframe>"
    try await show(tunaPage + frame, from: address, as: address, in: page)
    #expect(try await page.view.callAsyncJavaScript("return framePosted", contentWorld: .page) as? Bool == true)
    #expect(drags == 0)
    for message in ["", "[]", "{}", #"{"type":1}"#, #"{"type":"unknown"}"#, #"{"type":"open-url"}"#, #"{"type":"open-url","url":["https://a.example/"]}"#,
                    #"{"type":"open-url","url":"file:///etc/passwd"}"#, #"{"type":"open-url","url":"javascript:alert(1)"}"#, #"{"type":"open-url","url":""}"#,
                    #"{"type":"open-url","url":"https://a.example/?b=%22c%22","later":1}"#, #"{"type":"open-url","url":"mailto:a@a.example"}"#,
                    #"{"type":"drag-window"}"#, #"{"type":"title-bar-double-click"}"#] {
        try await post(message, in: page)
    }
    #expect(opened == ["https://a.example/?b=%22c%22", "mailto:a@a.example"])
    #expect(drags == 1)
    #expect(doubleClicks == 1)
}

@MainActor @Test func anotherDocumentIsToldNothingUntilItSaysHello() async throws {
    let page = InstancePage(view: WKWebView(frame: .zero, configuration: InstancePage.configuration()))
    let address = "http://localhost:7339/"
    try await show(tunaPage, from: address, as: address, in: page)
    page.sendApp()
    #expect(try await heard(in: page).isEmpty)
    try await post(#"{"type":"hello"}"#, in: page)
    page.sendApp()
    #expect(try await heard(in: page).count == 2)
    try await show(tunaPage, from: address + "login", as: address, in: page)
    page.sendApp()
    #expect(try await heard(in: page).isEmpty)
    try await post(#"{"type":"hello"}"#, in: page)
    #expect(try await heard(in: page).count == 1)
}
