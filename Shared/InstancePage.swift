import WebKit

/// A web view showing one Tuna, and what its page may do outside itself.
final class InstancePage: NSObject {
    let view: WKWebView
    var allowsMicrophone: (WKSecurityOrigin) -> Bool = { _ in false }
    var onFailure: (URL, String) -> Void = { _, _ in }
    var onOpenOutside: (URL) -> Void = { _ in }
    private var asked: URL?

    init(view: WKWebView) {
        self.view = view
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = true
        view.allowsBackForwardNavigationGestures = false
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

    private func failed(_ error: Error) {
        let error = error as NSError
        // A load given up for another, as when a page redirects or a link becomes a download.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        guard let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? asked else { return }
        onFailure(url, error.localizedDescription)
    }
}

extension InstancePage: WKNavigationDelegate {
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
        if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme) { onOpenOutside(url) }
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
