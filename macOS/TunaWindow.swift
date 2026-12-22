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

    private var press: NSEvent?

    override func mouseDown(with event: NSEvent) {
        press = event
        super.mouseDown(with: event)
    }

    // The page asks for this after it has seen the press, when the app's current event is another one or the press is over.
    func dragWindow() {
        guard let press, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        self.press = nil
        window?.performDrag(with: press)
    }
}

private final class Window: NSWindow {
    var titleBar = TitleBar.full {
        didSet { applyTitleBar() }
    }

    // AppKit shows the title bar again when the title changes.
    override var title: String {
        didSet { applyTitleBar() }
    }

    // The part of the content outside this rectangle drags the window and takes no clicks.
    override var contentLayoutRect: NSRect {
        titleBar == .full ? super.contentLayoutRect : NSRect(origin: .zero, size: frame.size)
    }

    private var buttons: [NSButton] { [.closeButton, .miniaturizeButton, .zoomButton].compactMap(standardWindowButton) }

    /// Leaves as much room past the buttons, and under them, as there is before and above them.
    var buttonSpace: ButtonSpace? {
        guard titleBar == .integrated, !styleMask.contains(.fullScreen) else { return nil }
        let space = buttons.map { $0.convert($0.bounds, to: nil) }.reduce(NSRect.null) { $0.union($1) }
        return ButtonSpace(left: space.maxX + space.minX, right: 0, height: 2 * (frame.height - space.midY))
    }

    func applyTitleBar() {
        buttons.forEach { $0.isHidden = titleBar == .hidden }
        // Full screen shows the title bar with the menu bar, and needs it to leave.
        buttons.first?.superview?.superview?.isHidden = titleBar == .hidden && !styleMask.contains(.fullScreen)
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

    init(instances: Instances, tuna: LocalTuna, settings: Settings) {
        self.instances = instances
        self.tuna = tuna
        self.settings = settings
        let view = TunaWebView(frame: .zero, configuration: InstancePage.configuration())
        page = InstancePage(view: view)
        frame = Window(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("Tuna")
        window.title = "Tuna"

        view.translatesAutoresizingMaskIntoConstraints = false
        view.pageZoom = settings.zoom
        content.addSubview(view)
        NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: content.topAnchor), view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                                     view.trailingAnchor.constraint(equalTo: content.trailingAnchor), view.bottomAnchor.constraint(equalTo: content.bottomAnchor)])
        page.allowsMicrophone = { [instances, tuna] origin in
            if instances.holds(host: origin.host, port: origin.port) { return true }
            guard case .running(let url) = tuna.state else { return false }
            return url.host() == origin.host && url.port == origin.port
        }
        page.onOpenOutside = { NSWorkspace.shared.open($0) }
        page.buttonSpace = { [weak self] in self?.frame.buttonSpace }
        page.onDragWindow = { [weak view] in view?.dragWindow() }
        page.onTitleBarDoubleClick = { [weak self] in self?.titleBarDoubleClicked() }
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
        let view = NSHostingView(rootView: StartView(instances: instances, tuna: tuna, settings: settings, problem: problem) { [weak self] in self?.show($0) })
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
        frame.titleBar = settings.titleBar
        window.setFrame(old, display: true)
        if start == nil { window.makeFirstResponder(page.view) }
        page.sendApp()
    }

    // As the user has set it for every title bar in System Settings. AppKit offers no action for its Fill, which zooms here.
    private func titleBarDoubleClicked() {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }

    private func fullScreenChanged() {
        frame.applyTitleBar()
        page.sendApp()
    }
}

extension TunaWindow: NSWindowDelegate {
    func windowDidEnterFullScreen(_ notification: Notification) { fullScreenChanged() }
    func windowDidExitFullScreen(_ notification: Notification) { fullScreenChanged() }
}
