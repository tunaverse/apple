import XCTest

/// What the tests do with the app: type, look, and reach its folder, which only the simulator lets them.
@MainActor class TunaUITestCase: XCTestCase {
    var app: XCUIApplication { XCUIApplication() }
    var page: XCUIElement { app.webViews.firstMatch }

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        killApp()
        _ = app.wait(for: .notRunning, timeout: 10)
        // Each test starts as a first start does. A failed one ends where it stands and puts nothing back.
        if keepsFiles { return }
        try forgetFiles()
    }

    /// Leaves the app as before its first start. It has no folder till it has been started once.
    func forgetFiles() throws {
        for folder in ["Documents", "Library/Application Support", "Library/Caches"] {
            guard let folder = try? home().appending(path: folder) else { return }
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
        }
    }

    var keepsFiles: Bool { false }

    private static let containers = URL(filePath: NSHomeDirectory()).deletingLastPathComponent()

    private static func folder(in containers: URL, of identifier: String) throws -> URL {
        for folder in try FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil) {
            let about = NSDictionary(contentsOf: folder.appending(path: ".com.apple.mobile_container_manager.metadata.plist"))
            if about?["MCMMetadataIdentifier"] as? String == identifier { return folder }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    /// The app's own folder, which exists once the app has been started.
    func home() throws -> URL { try Self.folder(in: Self.containers, of: "org.tungo.tuna-app") }

    func bundle() throws -> URL {
        let bundles = Self.containers.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Bundle/Application")
        return try Self.folder(in: bundles, of: "org.tungo.tuna-app").appending(path: "Tuna.app")
    }

    func write(_ text: String, to file: String) throws {
        try text.write(to: home().appending(path: "Documents/" + file), atomically: true, encoding: .utf8)
    }

    /// The simulator's processes are this Mac's, and those of its own are children of the same launchd as this one.
    private func processes(named name: String) -> [pid_t] {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        sysctl(&query, 3, nil, &size, nil, 0)
        var all = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 50)
        size = all.count * MemoryLayout<kinfo_proc>.stride
        sysctl(&query, 3, &all, &size, nil, 0)
        return all.prefix(size / MemoryLayout<kinfo_proc>.stride).filter {
            $0.kp_eproc.e_ppid == getppid() && withUnsafeBytes(of: $0.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == name
        }.map(\.kp_proc.p_pid)
    }

    func endPageProcess() {
        // The system keeps 16 characters of a process's name.
        let pages = processes(named: String("com.apple.WebKit.WebContent".prefix(16)))
        XCTAssertFalse(pages.isEmpty)
        for page in pages { kill(page, SIGKILL) }
    }

    var initFile: URL { get throws { try home().appending(path: "Documents/tuna/init.ss") } }

    func start() {
        app.launch()
        XCTAssert(app.webViews.textViews.firstMatch.waitForExistence(timeout: 60))
    }

    /// Ended as iOS ends an app, with no word to it. XCTest's own way sends SIGTERM first, on which Tuna saves what it has.
    func end() {
        killApp()
        XCTAssert(app.wait(for: .notRunning, timeout: 10))
    }

    private func killApp() { for app in processes(named: "Tuna") { kill(app, SIGKILL) } }

    func shows(_ text: String, within seconds: Double = 10) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch.waitForExistence(timeout: seconds)
    }

    func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) { app.typeKey(key, modifierFlags: modifiers) }

    /// XCTest types as a hardware keyboard may, and iOS then puts the phone's away for some two seconds. What lies over it
    /// moves with it, and a touch meant for that would miss.
    func type(_ text: String) {
        let keyboard = app.keyboards.firstMatch, wasOpen = keyboard.exists
        app.typeText(text)
        guard wasOpen else { return }
        var last = CGRect.null
        for _ in 0..<40 {
            let now = keyboard.exists ? keyboard.frame : .null
            if !now.isNull, now == last { return }
            last = now
            usleep(500_000)
        }
    }

    /// Visits a file of the folder that the Files app shows, from the scratch buffer, whose folder is the home folder.
    func open(_ file: String) {
        if app.keyboards.firstMatch.exists { holdingControl("x", "f") } else { press("x", .control); press("f", .control) }
        XCTAssert(shows("Find file:"))
        type("Documents/\(file)\n")
        XCTAssert(shows(file))
    }

    /// A letter has the name of the capital while the keyboard shows capitals.
    func phoneKey(_ name: String) -> XCUIElement {
        let keys = app.keyboards.descendants(matching: .any)
        return keys[name].firstMatch.exists ? keys[name].firstMatch : keys[name.uppercased()].firstMatch
    }

    /// Each letter with Control from the row that Tuna's page draws over the phone's keyboard, which must be open.
    func holdingControl(_ letters: String...) {
        for letter in letters {
            app.webViews.descendants(matching: .any)["Control"].firstMatch.tap()
            phoneKey(letter).tap()
        }
    }

    /// Not by press: when a hardware key puts the phone's keyboard away, iOS now and then drops a letter of a chord.
    func save() { holdingControl("x", "s") }
}
