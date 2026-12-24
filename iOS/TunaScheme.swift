import WebKit

/// Gives Tuna's page what it asks for at tuna://localhost, over Tuna's socket file. No port is open that another app or a
/// web page could find.
final class TunaScheme: NSObject, WKURLSchemeHandler {
    static let name = "tuna"
    static let address = URL(string: "\(name)://localhost/")!
    static let origin = "\(name)://localhost"

    private let socketFile: String
    private var requests: [ObjectIdentifier: SocketRequest] = [:]
    /// The names Tuna gave the pages that have asked for their screens.
    private var clients: Set<String> = []
    /// How long a request waits for a Tuna that is still starting.
    var patience = Duration.seconds(60)

    init(socketFile: String) { self.socketFile = socketFile }

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        guard Self.isAllowed(task.request) else {
            task.didReceive(HTTPURLResponse(url: task.request.url!, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: [:])!)
            task.didFinish()
            return
        }
        if let client = Self.client(of: task.request) { clients.insert(client) }
        let id = ObjectIdentifier(task)
        requests[id] = SocketRequest(task.request, to: socketFile, patience: patience, .init(
            answered: { task.didReceive($0) }, received: { task.didReceive($0) },
            finished: { [weak self] in
                self?.requests[id] = nil
                task.didFinish()
            },
            failed: { [weak self] error in
                self?.requests[id] = nil
                task.didFailWithError(error)
            }))
    }

    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {
        requests.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    /// Tells Tuna that the pages shown until now are gone, which a page at a scheme of the app's own cannot say as it goes.
    func sayGoodbye() {
        for client in clients {
            var request = URLRequest(url: Self.address.appending(path: "goodbye"))
            request.httpMethod = "POST"
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["client": client])
            let key = NSObject(), id = ObjectIdentifier(key)
            let forget = { [weak self] in withExtendedLifetime(key) { self?.requests[id] = nil } }
            requests[id] = SocketRequest(request, to: socketFile, patience: .zero, .init(answered: { _ in }, received: { _ in }, finished: { forget() }, failed: { _ in forget() }))
        }
        clients = []
    }

    static func client(of request: URLRequest) -> String? {
        guard let url = request.url, url.path() == "/screen",
              let signals = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "datastar" })?.value,
              let fields = try? JSONSerialization.jsonObject(with: Data(signals.utf8)) as? [String: Any] else { return nil }
        return fields["client"] as? String
    }

    /// Whether a request comes from Tuna's own page. One from a frame of another site names that site, as its origin or as
    /// the page that led here.
    static func isAllowed(_ request: URLRequest) -> Bool {
        guard request.url?.host() == address.host(), request.url?.port == nil else { return false }
        if let origin = request.value(forHTTPHeaderField: "Origin"), origin != Self.origin { return false }
        if let referrer = request.value(forHTTPHeaderField: "Referer"), !referrer.hasPrefix(address.absoluteString), referrer != Self.origin { return false }
        return request.mainDocumentURL.map { $0.scheme == name } ?? true
    }

    /// Fetches an address of Tuna's into a file of its own name.
    func download(_ url: URL, suggestedName: String? = nil) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "downloads/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file: URL?, output: FileHandle?
        let key = NSObject(), id = ObjectIdentifier(key)
        defer { withExtendedLifetime(key) { requests[id] = nil } }
        return try await withCheckedThrowingContinuation { done in
            requests[id] = SocketRequest(URLRequest(url: url), to: socketFile, patience: .zero, .init(
                answered: { response in
                    guard response.statusCode == 200 else { return }
                    let name = (suggestedName ?? response.suggestedFilename ?? url.lastPathComponent).replacing("/", with: ":")
                    let target = folder.appending(path: name.isEmpty || name.hasPrefix(".") ? "download" + name : name)
                    FileManager.default.createFile(atPath: target.path(percentEncoded: false), contents: nil)
                    file = target
                    output = try? FileHandle(forWritingTo: target)
                },
                received: { try? output?.write(contentsOf: $0) },
                finished: {
                    try? output?.close()
                    if let file { done.resume(returning: file) } else { done.resume(throwing: URLError(.resourceUnavailable)) }
                },
                failed: { done.resume(throwing: $0) }))
        }
    }
}
