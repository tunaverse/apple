import XCTest

/// An init.ss that names the plugins' repository at the commit the app was built from, as one carried over from a
/// computer may. tools/test-ios.sh gives the commit.
final class SourceTests: TunaUITestCase {
    private var store: URL { get throws { try home().appending(path: "Library/Application Support/tuna/store") } }

    /// The objects a start has compiled, with when: what it loads from the app's own is not among them.
    private func compiled() throws -> [String: Date] {
        let folder = try home().appending(path: "Library/Caches/tuna/compiled")
        var found: [String: Date] = [:]
        for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) ?? .init()
        where file.pathExtension == "so" {
            found[file.path(percentEncoded: false).replacing(folder.path(percentEncoded: false), with: "")] = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return found
    }

    private var reports: [Substring] {
        get throws {
            try String(contentsOf: home().appending(path: "Library/Logs/Tuna/tuna.log"), encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("! ") }
        }
    }

    private func write(initFileWith lines: [String]) throws {
        let carried = try String(contentsOf: bundle().appending(path: "init.ss"), encoding: .utf8)
        try FileManager.default.createDirectory(at: initFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The first line says it is Tuna code.
        var all = carried.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        all.insert(contentsOf: lines, at: 1)
        try all.joined(separator: "\n").write(to: initFile, atomically: true, encoding: .utf8)
    }

    /// Starts the app and waits for the page, asking for it again where the app has given up on a Tuna still installing.
    private func timedStart(_ what: String) {
        let began = Date.now
        app.launch()
        var gaveUp: Double?
        while !app.webViews.textViews.firstMatch.waitForExistence(timeout: 1) {
            XCTAssertLessThan(-began.timeIntervalSinceNow, 600, "\(what): no page")
            if app.buttons["Try Again"].exists {
                gaveUp = gaveUp ?? -began.timeIntervalSinceNow
                app.buttons["Try Again"].tap()
            }
        }
        print("TIMING \(what): the page after \(-began.timeIntervalSinceNow) s" + (gaveUp.map { ", the app having given up after \($0) s" } ?? ""))
    }

    func testASourceInTheInitFileRunsTheAppsOwnCodeAndInstallsTheRest() throws {
        let commit = try XCTUnwrap(ProcessInfo.processInfo.environment["PLUGINS_COMMIT"])
        let source = "(source plugins (git \"https://github.com/tunaverse/plugins\") (commit \"\(commit)\"))"

        // What a start of the app's own init.ss reports, which iOS may cause, as one that cannot start programs.
        start()
        end()
        timedStart("a start of the app's own init.ss")
        sleep(2)
        let usual = try reports
        print("USUAL REPORTS \(usual)")
        end()
        try forgetFiles()
        let fetched = try store.appending(path: "repositories/.pins/github.com/lucide-icons/lucide.git/shallow")
        try write(initFileWith: [source])
        timedStart("the first start")
        XCTAssertEqual(try compiled().keys.sorted(), [], "compiled by the first start")
        XCTAssertEqual(try reports, usual)
        XCTAssert(FileManager.default.fileExists(atPath: try store.appending(path: "repositories/github.com/tunaverse/plugins.git/HEAD").path(percentEncoded: false)))
        end()

        timedStart("the second start")
        end()

        try write(initFileWith: [source, "(use-plugin conflicts)", "(use-plugin lucide)"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: fetched.path(percentEncoded: false)))
        try write("<<<<<<< HEAD\nkept side\n=======\ndropped side\n>>>>>>> other\n", to: "conflicted.txt")
        timedStart("the start that installs conflicts and lucide")
        let made = try compiled()
        print("COMPILED \(made.count): \(made.keys.map { $0.split(separator: "/").suffix(2).joined(separator: "/") }.sorted())")
        XCTAssert(FileManager.default.fileExists(atPath: fetched.path(percentEncoded: false)), "lucide's icons fetched, without their history")
        XCTAssertEqual(try reports, usual)
        page.tap()
        open("conflicted.txt")
        XCTAssert(shows("dropped side"))
        press("x", .option)
        XCTAssert(shows("M-x"))
        type("conflicts:start\n")
        press("x", .option)
        XCTAssert(shows("M-x"))
        type("conflicts:keep-upper\n")
        XCTAssert(app.webViews.staticTexts["dropped side"].waitForNonExistence(timeout: 10))
        XCTAssert(shows("kept side"))
        end()

        timedStart("the restart")
        XCTAssertEqual(try compiled(), made, "compiled by the restart")
        XCTAssertEqual(try reports, usual)
    }
}
