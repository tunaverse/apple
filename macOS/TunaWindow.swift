import AppKit
import SwiftUI
import WebKit

final class TunaWebView: WKWebView {
    // Tuna's page takes every key it is given, Command-Q too, and quitting must work when Tuna does not.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "q" {
            NSApp.terminate(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class Window: NSWindow {
    var hidesTitleBar = false {
        didSet { applyTitleBar() }
    }

    // AppKit shows the title bar again when the title changes.
    override var title: String {
        didSet { applyTitleBar() }
    }

    // The part of the content outside this rectangle drags the window and takes no clicks.
    override var contentLayoutRect: NSRect {
        hidesTitleBar ? NSRect(origin: .zero, size: frame.size) : super.contentLayoutRect
    }

    func applyTitleBar() {
        let buttons = [.closeButton, .miniaturizeButton, .zoomButton].compactMap(standardWindowButton)
        buttons.forEach { $0.isHidden = hidesTitleBar }
        // Full screen shows the title bar with the menu bar, and needs it to leave.
        buttons.first?.superview?.superview?.isHidden = hidesTitleBar && !styleMask.contains(.fullScreen)
    }
}

final class TunaWindow: NSObject {
    var window: NSWindow { frame }
    private let frame: Window
    let page: InstancePage
    private let instances: Instances
    private let tuna: LocalTuna
    private let settings: Settings
    private let content = NSView()
    private var start: NSView?
    private var observers: [NSKeyValueObservation] = []
    private var strip: NSLayoutConstraint!

    init(instances: Instances, tuna: LocalTuna, settings: Settings) {
        self.instances = instances
        self.tuna = tuna
        self.settings = settings
        page = InstancePage(view: TunaWebView(frame: .zero, configuration: InstancePage.configuration()))
        frame = Window(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("Tuna")
        window.title = "Tuna"

        let view = page.view
        view.translatesAutoresizingMaskIntoConstraints = false
        view.pageZoom = settings.zoom
        content.addSubview(view)
        strip = view.topAnchor.constraint(equalTo: content.topAnchor)
        NSLayoutConstraint.activate([strip, view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                                     view.trailingAnchor.constraint(equalTo: content.trailingAnchor), view.bottomAnchor.constraint(equalTo: content.bottomAnchor)])
        page.allowsMicrophone = { [instances, tuna] origin in
            if instances.holds(host: origin.host, port: origin.port) { return true }
            guard case .running(let url) = tuna.state else { return false }
            return url.host() == origin.host && url.port == origin.port
        }
        page.onOpenOutside = { NSWorkspace.shared.open($0) }
        page.onFailure = { [weak self] url, reason in
            guard let self, let choice = self.instances.current else { return }
            showStart(.init(choice: choice, url: url, reason: reason))
        }
        tuna.onEnd = { [weak self] in
            guard let self, self.instances.current == .local, start == nil else { return }
            showStart()
        }
        observers = [
            view.observe(\.title) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.window.title = view.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Tuna" }
            },
            view.observe(\.underPageBackgroundColor) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.window.backgroundColor = view.underPageBackgroundColor }
            },
        ]
        applyTitleBar()
    }

    func show(_ choice: Instances.Choice) {
        switch choice {
        case .remote(let url):
            instances.open(url)
            showPage(url)
        case .local:
            instances.current = .local
            if tuna.running == nil { showStart() }
            Task {
                await tuna.open()
                guard instances.current == .local else { return }
                if case .running(let url) = tuna.state { showPage(url) } else { showStart() }
            }
        }
    }

    func showStart(_ problem: StartView.Unreachable? = nil) {
        start?.removeFromSuperview()
        let view = NSHostingView(rootView: StartView(instances: instances, tuna: tuna, problem: problem) { [weak self] in self?.show($0) })
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        // The window keeps the size the user gave it.
        view.sizingOptions = []
        content.addSubview(view)
        page.view.isHidden = true
        window.backgroundColor = .windowBackgroundColor
        start = view
    }

    private func showPage(_ url: URL) {
        start?.removeFromSuperview()
        start = nil
        page.view.isHidden = false
        page.load(url)
        window.makeFirstResponder(page.view)
    }

    func applyTitleBar() {
        let old = window.frame
        if settings.titleBar == .full { window.styleMask.remove(.fullSizeContentView) } else { window.styleMask.insert(.fullSizeContentView) }
        window.titlebarAppearsTransparent = settings.titleBar != .full
        window.titleVisibility = settings.titleBar == .full ? .visible : .hidden
        frame.hidesTitleBar = settings.titleBar == .hidden
        window.setFrame(old, display: true)
        // Under the window buttons the page would get no clicks, so it starts below them.
        strip.constant = settings.titleBar == .buttons ? window.frame.height - window.contentLayoutRect.height : 0
        if start == nil { window.makeFirstResponder(page.view) }
    }
}

extension TunaWindow: NSWindowDelegate {
    func windowDidEnterFullScreen(_ notification: Notification) { frame.applyTitleBar() }
    func windowDidExitFullScreen(_ notification: Notification) { frame.applyTitleBar() }
}
