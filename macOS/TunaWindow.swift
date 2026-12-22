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
    // A window without a title bar refuses both by default.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class TunaWindow: NSObject {
    let window: NSWindow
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
        window = Window(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: Self.style(settings.titleBar), backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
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
        let frame = window.frame
        window.styleMask = Self.style(settings.titleBar)
        window.titlebarAppearsTransparent = settings.titleBar == .buttons
        window.titleVisibility = settings.titleBar == .full ? .visible : .hidden
        window.setFrame(frame, display: true)
        content.wantsLayer = true
        content.layer?.cornerRadius = settings.titleBar == .hidden ? 10 : 0
        content.layer?.masksToBounds = true
        window.isOpaque = settings.titleBar != .hidden
        // Under the window buttons the page would get no clicks, so it starts below them.
        strip.constant = settings.titleBar == .buttons ? window.frame.height - window.contentLayoutRect.height : 0
        if page.view.superview != nil, start == nil { window.makeFirstResponder(page.view) }
    }

    private static func style(_ titleBar: TitleBar) -> NSWindow.StyleMask {
        switch titleBar {
        case .hidden: [.resizable, .closable, .miniaturizable]
        case .buttons: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView]
        case .full: [.titled, .resizable, .closable, .miniaturizable]
        }
    }
}
