import Foundation
import Testing
import UIKit
import WebKit

/// Answers at Tuna's scheme with one page, and keeps what was asked.
private final class RecordingScheme: NSObject, WKURLSchemeHandler {
    let html: String
    var asked: [String] = []
    init(html: String) { self.html = html }

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        let request = task.request, isAllowed = TunaScheme.isAllowed(request)
        asked.append("\(isAllowed ? "allowed" : "refused") \(request.httpMethod!) \(request.url!.path())")
        task.didReceive(HTTPURLResponse(url: request.url!, statusCode: isAllowed ? 200 : 403, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])!)
        task.didReceive(Data(html.utf8))
        task.didFinish()
    }

    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// Another site, whose address needs no network.
private final class OtherSite: NSObject, WKURLSchemeHandler {
    static let address = "elsewhere://site/"
    var asked = 0

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        asked += 1
        task.didReceive(HTTPURLResponse(url: task.request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])!)
        task.didReceive(Data(attacks.utf8))
        task.didFinish()
    }

    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {}
}

@MainActor private func page(_ handler: RecordingScheme, beside other: OtherSite = OtherSite()) -> InstancePage {
    let configuration = InstancePage.configuration(handler, for: TunaScheme.name)
    configuration.setURLSchemeHandler(other, forURLScheme: "elsewhere")
    let page = InstancePage(view: WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 800), configuration: configuration))
    page.keepsToInstance = true
    // A page that is in no window may be made to wait.
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.addSubview(page.view)
    return page
}

@MainActor private func wait(seconds: Double = 20, until isTrue: () async throws -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(seconds)
    while try await !isTrue() {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(50))
    }
}

/// Every way for a page to have a request sent to Tuna.
private let attacks = """
    <form id="form" method="post" target="_self" action="tuna://localhost/form"></form>
    <iframe name="inner"></iframe>
    <form id="inside" method="post" target="inner" action="tuna://localhost/inside"></form>
    <img src="tuna://localhost/img"><script src="tuna://localhost/script"></script><link rel="stylesheet" href="tuna://localhost/link">
    <iframe src="tuna://localhost/iframe"></iframe>
    <script>
    for (const [path, more] of [['get', {}], ['post', { method: 'POST', body: 'x' }], ['quiet', { method: 'POST', body: 'x', referrerPolicy: 'no-referrer' }]])
      for (const mode of ['cors', 'no-cors']) fetch('tuna://localhost/' + path, { mode, ...more }).catch(() => {});
    document.getElementById('inside').submit();
    window.open('tuna://localhost/window');
    try { top.location = 'tuna://localhost/top'; } catch (e) {}
    setTimeout(() => document.getElementById('form').submit(), 500);
    </script>
    """

@MainActor @Test(arguments: [true, false])
func aPageOfAnotherSiteInAFrameReachesNothing(isKept: Bool) async throws {
    let site = OtherSite(), handler = RecordingScheme(html: "<iframe src=\"\(OtherSite.address)\"></iframe>")
    let page = page(handler, beside: site)
    page.keepsToInstance = isKept
    var outside: [URL] = []
    page.onOpenOutside = { outside.append($0) }
    page.load(TunaScheme.address)
    try await wait { page.view.title != nil && !page.view.isLoading }
    if isKept { try await Task.sleep(for: .seconds(2)) } else { try await wait { handler.asked.count > 1 } }
    // With the rule against other sites taken out the attacks go through, so they are real ones.
    #expect((handler.asked == ["allowed GET /"]) == isKept, "\(handler.asked)")
    if isKept {
        #expect(site.asked == 0)
        #expect(outside == [])
        #expect(page.view.url == TunaScheme.address)
    }
}

@MainActor @Test func aLinkToAnotherSiteOpensOutside() async throws {
    let handler = RecordingScheme(html: "<a id=\"here\" href=\"https://example.org/\">x</a><a id=\"new\" target=\"_blank\" href=\"https://example.org/new\">x</a>")
    let page = page(handler)
    var outside: [String] = []
    page.onOpenOutside = { outside.append($0.absoluteString) }
    page.load(TunaScheme.address)
    try await wait { page.view.title != nil && !page.view.isLoading }
    for link in ["here", "new"] { _ = try await page.view.callAsyncJavaScript("document.getElementById('\(link)').click()", contentWorld: .page) }
    try await wait { outside.count == 2 }
    #expect(outside == ["https://example.org/", "https://example.org/new"])
    #expect(page.view.url == TunaScheme.address)
}

@MainActor @Test func aDownloadOfTunasOwnIsFetchedByTheApp() async throws {
    let handler = RecordingScheme(html: "<a id=\"link\" download=\"notes.txt\" href=\"/published/1\">x</a>")
    let page = page(handler)
    var asked: [URL] = [], got: [URL] = []
    page.download = { url, _ in
        asked.append(url)
        return URL(filePath: "/tmp/notes.txt")
    }
    page.onDownloaded = { got.append(try! $0.get()) }
    page.load(TunaScheme.address)
    try await wait { page.view.title != nil && !page.view.isLoading }
    _ = try await page.view.callAsyncJavaScript("document.getElementById('link').click()", contentWorld: .page)
    try await wait { got.count == 1 }
    #expect(asked == [URL(string: "tuna://localhost/published/1")!])
}

@MainActor @Test func aPageThatEndsTwiceIsNotLoadedAgain() async throws {
    let page = page(RecordingScheme(html: "x"))
    var reasons: [String] = []
    page.onFailure = { reasons.append($1) }
    page.load(TunaScheme.address)
    page.webViewWebContentProcessDidTerminate(page.view)
    #expect(reasons.isEmpty)
    page.webViewWebContentProcessDidTerminate(page.view)
    #expect(reasons.count == 1)
}
