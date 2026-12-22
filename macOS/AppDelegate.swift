import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    let instances = Instances()
    let tuna = LocalTuna()
    let settings = Settings()
    private(set) lazy var main = TunaWindow(instances: instances, tuna: tuna, settings: settings)
    private var settingsWindow: NSWindow?
    private let instancesMenu = NSMenu(title: "Instances")
    private var settlingQuit = false
    private var settledQuit = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Holding a key repeats it, as in a terminal, in place of offering accents.
        UserDefaults.standard.register(defaults: ["ApplePressAndHoldEnabled": false])
        NSApp.mainMenu = menuBar()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        observeTitleBar()
        main.show(instances.current ?? .local)
        main.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        main.window.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        settings.refreshLogin()
        Task { await tuna.refresh() }
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        // One started in a terminal is not the app's to end, and a question would hold up a logout.
        guard !settledQuit, tuna.isOurs, !loggingOut, settings.whenQuitting != .keep else { return .terminateNow }
        // Asking waits on Tuna, so this quit is refused and made again once it is settled.
        if !settlingQuit {
            settlingQuit = true
            Task {
                settledQuit = await settleQuit()
                settlingQuit = false
                if settledQuit { NSApp.terminate(nil) }
            }
        }
        return .terminateCancel
    }

    private var loggingOut: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEQuitApplication else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }

    /// Whether to go on quitting, after ending Tuna if that is what the user wants.
    private func settleQuit() async -> Bool {
        if settings.whenQuitting == .ask {
            let alert = NSAlert()
            alert.messageText = "Keep Tuna running in the background?"
            alert.informativeText = await tuna.questions().first ?? "Its buffers and programs stay as they are, and other devices stay connected."
            alert.addButton(withTitle: "Keep Running")
            alert.addButton(withTitle: "Stop Tuna")
            alert.addButton(withTitle: "Cancel")
            alert.showsSuppressionButton = true
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn { return false }
            let keep = answer == .alertFirstButtonReturn
            if alert.suppressionButton?.state == .on { settings.whenQuitting = keep ? .keep : .stop }
            if keep { return true }
        }
        await tuna.stop()
        return true
    }

    private func observeTitleBar() {
        // The change is told before it is made.
        withObservationTracking { _ = settings.titleBar } onChange: {
            Task { @MainActor in
                self.main.applyTitleBar()
                self.observeTitleBar()
            }
        }
    }

    // MARK: Menus

    private func menuBar() -> NSMenu {
        let bar = NSMenu()
        func add(_ menu: NSMenu) {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem { NSMenuItem(title: title, action: action, keyEquivalent: key) }

        // Tuna binds Command keys too, so only quitting and the text commands every Mac app has take one.
        let app = NSMenu(title: "Tuna")
        app.items = [item("About Tuna", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(), item("Settings…", #selector(showSettings)),
                     .separator(), item("Stop Tuna on This Mac…", #selector(stopTuna)), .separator(), item("Quit Tuna", #selector(NSApplication.terminate(_:)), "q")]
        add(app)
        let edit = NSMenu(title: "Edit")
        edit.items = [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z"), .separator(), item("Cut", #selector(NSText.cut(_:)), "x"),
                      item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")]
        add(edit)
        let view = NSMenu(title: "View")
        let titleBar = NSMenuItem(title: "Title Bar", action: nil, keyEquivalent: "")
        titleBar.submenu = NSMenu(title: "Title Bar")
        titleBar.submenu?.items = TitleBar.allCases.map {
            let choice = item($0.title, #selector(chooseTitleBar))
            choice.representedObject = $0
            return choice
        }
        view.items = [item("Reload", #selector(reload)), .separator(), item("Actual Size", #selector(actualSize)), item("Zoom In", #selector(zoomIn)),
                      item("Zoom Out", #selector(zoomOut)), .separator(), titleBar]
        add(view)
        instancesMenu.delegate = self
        add(instancesMenu)
        return bar
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let local = NSMenuItem(title: "This Mac", action: #selector(chooseInstance), keyEquivalent: "")
        local.state = instances.current == .local ? .on : .off
        let saved = instances.saved.map { url in
            let item = NSMenuItem(title: url.absoluteString, action: #selector(chooseInstance), keyEquivalent: "")
            item.representedObject = url
            item.state = instances.current == .remote(url) ? .on : .off
            return item
        }
        menu.items = [local] + saved + [.separator(), NSMenuItem(title: "Add Instance…", action: #selector(addInstance), keyEquivalent: ""),
                                        NSMenuItem(title: "Remove Current Instance", action: #selector(removeInstance), keyEquivalent: "")]
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(stopTuna): return tuna.running != nil
        case #selector(removeInstance):
            if case .remote = instances.current { return true }
            return false
        case #selector(chooseTitleBar):
            item.state = item.representedObject as? TitleBar == settings.titleBar ? .on : .off
            return true
        default: return true
        }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings)))
            window.title = "Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func stopTuna() {
        Task {
            let alert = NSAlert()
            alert.messageText = "Stop Tuna on this Mac?"
            alert.informativeText = await tuna.questions().first ?? "Anything connected to it will be disconnected."
            alert.addButton(withTitle: "Stop Tuna")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            await tuna.stop()
            if instances.current == .local { main.showStart() }
        }
    }

    @objc private func chooseInstance(_ item: NSMenuItem) {
        main.show((item.representedObject as? URL).map(Instances.Choice.remote) ?? .local)
        main.window.makeKeyAndOrderFront(nil)
    }

    @objc private func addInstance() {
        main.showStart()
        main.window.makeKeyAndOrderFront(nil)
    }

    @objc private func removeInstance() {
        guard case .remote(let url) = instances.current else { return }
        instances.remove(url)
        main.showStart()
    }

    @objc private func chooseTitleBar(_ item: NSMenuItem) {
        if let choice = item.representedObject as? TitleBar { settings.titleBar = choice }
    }

    @objc private func reload() { main.page.reload() }
    @objc private func actualSize() { zoom(to: 1) }
    @objc private func zoomIn() { zoom(to: settings.zoom * 1.1) }
    @objc private func zoomOut() { zoom(to: settings.zoom / 1.1) }

    private func zoom(to zoom: Double) {
        settings.zoom = min(max(zoom, 0.5), 3)
        main.page.view.pageZoom = settings.zoom
        main.page.sendApp()
    }
}
