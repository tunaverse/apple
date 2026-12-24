import Foundation
import Testing

@MainActor @Test(arguments: [
    ([:], true), (["Origin": "tuna://localhost"], true), (["Origin": "https://example.org"], false), (["Origin": "null"], false),
    (["Referer": "tuna://localhost/"], true), (["Referer": "https://example.org/tuna://localhost/"], false),
])
func onlyTunasPageMayAsk(fields: [String: String], isAllowed: Bool) {
    var request = URLRequest(url: URL(string: "tuna://localhost/input")!)
    fields.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    #expect(TunaScheme.isAllowed(request) == isAllowed)
}

@MainActor @Test func aPageOfAnotherSiteMayNotAsk() {
    var request = URLRequest(url: URL(string: "tuna://localhost/")!)
    request.mainDocumentURL = URL(string: "https://example.org/")
    #expect(!TunaScheme.isAllowed(request))
    #expect(!TunaScheme.isAllowed(URLRequest(url: URL(string: "tuna://elsewhere/")!)))
}

@MainActor @Test func aRequestIsWrittenAsHTTP() {
    var request = URLRequest(url: URL(string: "tuna://localhost/a%20b?c=%26")!)
    request.httpMethod = "POST"
    request.httpBody = Data([1, 2])
    request.setValue("br", forHTTPHeaderField: "Accept-Encoding")
    request.setValue("x", forHTTPHeaderField: "Tuna-Client")
    let text = String(decoding: SocketRequest.message(request), as: UTF8.self)
    #expect(text.hasPrefix("POST /a%20b?c=%26 HTTP/1.1\r\nHost: localhost\r\n"))
    #expect(text.contains("\r\nContent-Length: 2\r\n") && text.contains("\r\nTuna-Client: x\r\n") && !text.contains("Accept-Encoding"))
    #expect(text.hasSuffix("\r\n\r\n\u{1}\u{2}"))
}

@MainActor @Test(arguments: [
    ("/screen?datastar=%7B%22client%22%3A%22abc%22%7D", "abc"), ("/screen", nil), ("/screen?datastar=%7B%7D", nil), ("/input?datastar=%7B%22client%22%3A%22abc%22%7D", nil),
])
func aPageIsKnownByTheScreensItAsksFor(_ path: String, _ client: String?) {
    #expect(TunaScheme.client(of: URLRequest(url: URL(string: "tuna://localhost" + path)!)) == client)
}
