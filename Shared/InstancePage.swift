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
    var onOpenOutside: (URL) -> Void = { _ in }
    var buttonSpace: () -> ButtonSpace? = { nil }
    var onDragWindow: () -> Void = {}
    var onTitleBarDoubleClick: () -> Void = {}
    private var asked: URL?
    private var saidHello = false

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

    static func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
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
        guard saidHello else { return }
        #if os(macOS)
        let system = "macos"
        #else
        let system = "ios"
        #endif
        let buttons = buttonSpace().map { ["left": $0.left / view.pageZoom, "right": $0.right / view.pageZoom, "height": $0.height / view.pageZoom] }
        let message: [String: Any] = ["type": "app", "system": system, "abilities": ["open-url"], "buttons": buttons ?? NSNull()]
        guard let json = try? JSONSerialization.data(withJSONObject: message) else { return }
        view.callAsyncJavaScript("tunaApp.dispatchEvent(new MessageEvent('message', { data }))", arguments: ["data": String(decoding: json, as: UTF8.self)],
                                 in: nil, in: .page)
    }

    private func openOutside(_ url: URL) {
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
        case "open-url":
            if let url = (fields["url"] as? String).flatMap(URL.init(string:)) { openOutside(url) }
        case "drag-window": onDragWindow()
        case "title-bar-double-click": onTitleBarDoubleClick()
        default: break
        }
    }

    private func isInstance(_ origin: WKSecurityOrigin) -> Bool {
        guard let asked, let address = URLComponents(url: asked, resolvingAgainstBaseURL: true) else { return false }
        let usual = address.scheme == "https" ? 443 : 80
        // WebKit gives the usual port as 0, and a host in lower case.
        return origin.protocol == address.scheme && origin.host == address.encodedHost?.lowercased()
            && (origin.port == 0 ? usual : origin.port) == address.port ?? usual
    }
}

extension InstancePage: WKNavigationDelegate {
    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { saidHello = false }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .download
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload { return .download }
        guard let url = action.request.url, action.targetFrame?.isMainFrame == true, url.scheme == "mailto" else { return .allow }
        onOpenOutside(url)
        return .cancel
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { reload() }

    func webView(_ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }

    func webView(_ view: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
}

extension InstancePage: WKUIDelegate {
    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openOutside(url) }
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
        return nil
        #endif
    }
}
