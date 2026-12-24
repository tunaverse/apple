import XCTest

/// One app installed over another: tools/test-ios.sh runs the first test with the older build and the second with the newer.
final class UpdateTests: TunaUITestCase {
    override var keepsFiles: Bool { true }

    func testOlderBuild() throws {
        start()
        end()
        let first = try String(contentsOf: initFile, encoding: .utf8)
        try (first + "\n;; mine\n").write(to: initFile, atomically: true, encoding: .utf8)
        start()
        page.tap()
        type("scratch text")
        open("saved.txt")
        type("saved line\n")
        save()
        type("unsaved line")
        XCTAssert(shows("unsaved line"))
        sleep(2)
        end()
    }

    func testNewerBuild() throws {
        start()
        XCTAssert(try String(contentsOf: initFile, encoding: .utf8).hasSuffix("\n;; mine\n"))
        XCTAssertEqual(try String(contentsOf: home().appending(path: "Documents/saved.txt"), encoding: .utf8), "saved line\n")
        XCTAssert(shows("unsaved line"))
        page.tap()
        press("/", .control)
        XCTAssert(app.webViews.staticTexts["unsaved line"].waitForNonExistence(timeout: 10))
        press("x", .control)
        press("b")
        type("*scratch*\n")
        XCTAssert(shows("scratch text"))
    }
}
