import WebKit

/// The room to leave at each side of a page for window buttons that lie over it, and the height of the strip they stand in, in points.
struct ButtonSpace {
    let left, right, height: Double
}

/// A web view showing one Tuna, and what its page may do outside itself.
final class InstancePage: NSObject {
    let view: WKWebView
    var allowsMicrophone: (WKSecurityOrigin) -> Bool = { _ in false }
    var onFailure: (URL, String) -> Void = { _, _ in }
    /// Another document has taken the place of the one before.
    var onNewDocument: () -> Void = {}
    var onLoad: () -> Void = {}
    var onHello: () -> Void = {}
    var onOpenOutside: (URL) -> Void = { _ in }
    /// The page has given a key the modifiers the app holds, up to the press of this number.
    var onModifiersUsed: (Int) -> Void = { _ in }
    var buttonSpace: () -> ButtonSpace? = { nil }
    var onDragWindow: () -> Void = {}
    var onTitleBarDoubleClick: () -> Void = {}
    /// Whether no other site is shown in the view, and a link to one opens outside. Not for an instance on the web, whose
    /// sign-in may be on another site.
    var keepsToInstance = false
    #if os(iOS)
    /// Fetches what WebKit cannot download itself, as from an address of the app's own.
    var download: ((URL, String?) async throws -> URL)?
    var onDownloaded: (Result<URL, Error>) -> Void = { _ in }
    private var downloading: [ObjectIdentifier: URL] = [:]
    #endif
    private var ends: [ContinuousClock.Instant] = []
    private var asked: URL?
    private(set) var saidHello = false

    init(view: WKWebView) {
        self.view = view
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = true
        view.allowsBackForwardNavigationGestures = false
        let scripts = view.configuration.userContentController
        scripts.add(self, name: "tunaApp")
        scripts.addUserScript(WKUserScript(source: """
            window.tunaApp = Object.assign(new EventTarget(), { postMessage: (text) => webkit.messageHandlers.tunaApp.postMessage(text) });
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// With a handler, the page's address may be of the scheme it answers for.
    static func configuration(_ handler: (any WKURLSchemeHandler)? = nil, for scheme: String = "") -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        if let handler { configuration.setURLSchemeHandler(handler, forURLScheme: scheme) }
        configuration.mediaTypesRequiringUserActionForPlayback = []
        return configuration
    }

    func load(_ url: URL) {
        asked = url
        view.load(URLRequest(url: url))
    }

    func reload() {
        if let asked, view.url == nil { load(asked) } else { view.reload() }
    }

    /// Tells a page that has said hello what this app is and does. To be called whenever any of it changes.
    func sendApp() {
        #if os(macOS)
        let system = "macos"
        #else
        let system = "ios"
        #endif
        let buttons = buttonSpace().map { ["left": $0.left / view.pageZoom, "right": $0.right / view.pageZoom, "height": $0.height / view.pageZoom] }
        send(["type": "app", "system": system, "abilities": ["open-url"], "buttons": buttons ?? NSNull()])
    }

    /// Gives Tuna a message through its page, which must have said hello.
    func send(_ message: [String: Any]) {
        guard saidHello, let json = try? JSONSerialization.data(withJSONObject: message) else { return }
        view.callAsyncJavaScript("tunaApp.dispatchEvent(new MessageEvent('message', { data }))", arguments: ["data": String(decoding: json, as: UTF8.self)],
                                 in: nil, in: .page)
    }

    private func openOutside(_ url: URL) {
        #if os(iOS)
        // No other app can reach what the app's own Tuna serves.
        if isInstance(url), download != nil { return startDownload(url) }
        #endif
        if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) { onOpenOutside(url) }
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        // A load given up for another, as when a page redirects or a link becomes a download.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        guard let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? asked else { return }
        onFailure(url, error.localizedDescription)
    }
}

extension InstancePage: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, isInstance(message.frameInfo.securityOrigin), let text = message.body as? String,
              let fields = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        switch fields["type"] as? String {
        case "hello":
            saidHello = true
            sendApp()
            onHello()
        case "open-url":
            if let url = (fields["url"] as? String).flatMap(URL.init(string:)) { openOutside(url) }
        case "modifiers-used": if let press = fields["press"] as? Int { onModifiersUsed(press) }
        case "drag-window": onDragWindow()
        case "title-bar-double-click": onTitleBarDoubleClick()
        default: break
        }
    }

    /// A page of another site inside a frame may not have Tuna's own addresses asked for.
    private func mayAsk(_ action: WKNavigationAction) -> Bool {
        !keepsToInstance || action.sourceFrame.isMainFrame || isInstance(action.sourceFrame.securityOrigin)
    }

    private func isInstance(_ origin: WKSecurityOrigin) -> Bool {
        // WebKit gives the usual port as 0, and a host in lower case.
        isInstance(scheme: origin.protocol, host: origin.host, port: origin.port == 0 ? nil : origin.port)
    }

    private func isInstance(_ url: URL) -> Bool {
        guard let address = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return isInstance(scheme: address.scheme, host: address.encodedHost?.lowercased(), port: address.port)
    }

    private func isInstance(scheme: String?, host: String?, port: Int?) -> Bool {
        guard let asked, let address = URLComponents(url: asked, resolvingAgainstBaseURL: true) else { return false }
        let usual = address.scheme == "https" ? 443 : 80
        return scheme == address.scheme && host == address.encodedHost?.lowercased() && port ?? usual == address.port ?? usual
    }
}

extension InstancePage: WKNavigationDelegate {
    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        saidHello = false
        onNewDocument()
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { onLoad() }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        #if os(iOS)
        if let url = response.response.url, download != nil, isInstance(url) {
            let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
            if response.canShowMIMEType, disposition?.lowercased().hasPrefix("attachment") != true { return .allow }
            startDownload(url)
            return .cancel
        }
        #endif
        return response.canShowMIMEType ? .allow : .download
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        #if os(iOS)
        if action.shouldPerformDownload, download != nil, isInstance(url) {
            startDownload(url)
            return .cancel
        }
        #endif
        if action.shouldPerformDownload { return .download }
        if isInstance(url), !mayAsk(action) { return .cancel }
        // WebKit does not say which frame an image or a script is for, so no request of another site's frame could be refused.
        if keepsToInstance, action.targetFrame?.isMainFrame == false, !isInstance(url), !["about", "blob", "data"].contains(url.scheme) { return .cancel }
        guard action.targetFrame?.isMainFrame == true, url.scheme == "mailto" || keepsToInstance && !isInstance(url) else { return .allow }
        openOutside(url)
        return .cancel
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    // As WebKit's own rule, which a delegate that answers this takes over.
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        let now = ContinuousClock.now
        ends = ends.filter { now - $0 < .seconds(30) } + [now]
        if ends.count > 1, let asked { onFailure(asked, "Its page ended twice within half a minute.") } else { reload() }
    }

    func webView(_ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }

    func webView(_ view: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
}

extension InstancePage: WKUIDelegate {
    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, mayAsk(action) { openOutside(url) }
        return nil
    }

    func webView(_ view: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        type == .microphone && allowsMicrophone(origin) ? .grant : .deny
    }

    #if os(macOS)
    func webView(_ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.begin() == .OK ? panel.urls : nil
    }
    #endif
}

extension InstancePage: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename name: String) async -> URL? {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = .downloadsDirectory
        guard await panel.begin() == .OK, let url = panel.url else { return nil }
        // The panel has asked about replacing a file, which a download refuses to do.
        try? FileManager.default.removeItem(at: url)
        return url
        #else
        let folder = FileManager.default.temporaryDirectory.appending(path: "downloads/\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return nil }
        let url = folder.appending(path: name)
        downloading[ObjectIdentifier(download)] = url
        return url
        #endif
    }

    #if os(iOS)
    func downloadDidFinish(_ download: WKDownload) {
        if let url = downloading.removeValue(forKey: ObjectIdentifier(download)) { onDownloaded(.success(url)) }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloading[ObjectIdentifier(download)] = nil
        onDownloaded(.failure(error))
    }

    private func startDownload(_ url: URL, name: String? = nil) {
        guard let download else { return }
        Task {
            do { onDownloaded(.success(try await download(url, name))) } catch { onDownloaded(.failure(error)) }
        }
    }
    #endif
}
