import XCTest

final class TunaUITests: TunaUITestCase {
    func testTypedTextOutlivesTheApp() {
        start()
        let text = "typed\(Int.random(in: 1000...9999))"
        page.tap()
        type(text)
        XCTAssert(shows(text))
        sleep(1)
        end()
        start()
        XCTAssert(shows(text))
    }

    func testAnErrorInTheInitFileIsShownOnThePage() throws {
        start()
        end()
        let good = try String(contentsOf: initFile, encoding: .utf8)
        try (good + "(car 'broken)\n").write(to: initFile, atomically: true, encoding: .utf8)
        start()
        XCTAssert(shows("broken is not a pair"))
    }

    func testAnInitFileWithoutAPageIsMendedInTheApp() throws {
        start()
        end()
        let good = try String(contentsOf: initFile, encoding: .utf8)
        try "(broken".write(to: initFile, atomically: true, encoding: .utf8)
        app.launch()
        XCTAssert(app.staticTexts["Tuna has started without its page."].waitForExistence(timeout: 60))
        XCTAssert(app.staticTexts["reports"].label.contains("unexpected end-of-file"))
        app.buttons["Edit init.ss"].tap()
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7) + ";; mended")
        app.buttons["Save"].tap()
        XCTAssert(app.textViews.firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertEqual(try String(contentsOf: initFile, encoding: .utf8), ";; mended")
        try good.write(to: initFile, atomically: true, encoding: .utf8)
        end()
        start()
    }

    func testARenamedInitFileIsWrittenAnew() throws {
        start()
        end()
        let good = try String(contentsOf: initFile, encoding: .utf8), aside = try initFile.deletingLastPathComponent().appending(path: "init-old.ss")
        try "(broken".write(to: initFile, atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: initFile, to: aside)
        start()
        XCTAssertEqual(try String(contentsOf: initFile, encoding: .utf8), good)
    }

    func testTheKeyboardCoversNoLineBeingTyped() {
        start()
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            page.tap()
            type((1...40).map { "line \($0)\n" }.joined() + "last\(orientation.rawValue)")
            let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "last\(orientation.rawValue)")).firstMatch
            XCTAssert(line.waitForExistence(timeout: 30), "turned \(orientation.rawValue), the text ends \((app.webViews.textViews.firstMatch.value as? String ?? "gone").suffix(60))")
            let keyboard = app.keyboards.firstMatch
            XCTAssert(keyboard.exists, "turned \(orientation.rawValue), the keyboard is open")
            XCTAssertLessThanOrEqual(line.frame.maxY, keyboard.frame.minY)
            XCTAssertGreaterThanOrEqual(line.frame.minY, page.frame.minY)
        }
    }

    func testLeavingAsksNothingAndLosesNothing() {
        start()
        page.tap()
        type("before")
        XCUIDevice.shared.press(.home)
        XCTAssert(app.wait(for: .runningBackgroundSuspended, timeout: 20) || app.state == .runningBackground)
        sleep(10)
        app.activate()
        type("after")
        XCTAssert(shows("beforeafter"))
    }

    func testNothingInTheAppIsWritten() throws {
        let began = Date.now
        start()
        for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: bundle(), includingPropertiesForKeys: [.contentModificationDateKey])) {
            let changed = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            XCTAssertLessThan(try XCTUnwrap(changed), began, file.path())
        }
    }

    func testAnEmptyPromptKeepsTheKeyboard() {
        start()
        page.tap()
        press("x", .option)
        XCTAssert(shows("M-x"))
        type("write-file")
        XCTAssert(shows("files:write-file"))
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        sleep(1)
        XCTAssert(app.keyboards.firstMatch.exists)
        type("write-file")
        XCTAssert(shows("files:write-file"))
    }

    func testALinkOpensInSafari() {
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.terminate()
        start()
        page.tap()
        press("x", .option)
        XCTAssert(shows("M-x"))
        type("browse-url:open\n")
        XCTAssert(shows("URL:"))
        type("https://example.com/\n")
        // Safari's first start in a new simulator is slow.
        XCTAssert(safari.wait(for: .runningForeground, timeout: 90))
        app.activate()
        XCTAssert(shows("*scratch*"))
    }

    func testTheAppFollowsTheTurnedPhone() {
        start()
        let upright = app.frame
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssert(app.wait(for: \.frame.width, toEqual: upright.height, timeout: 10))
        page.tap()
        type("sideways")
        XCTAssert(shows("sideways"))
        XCUIDevice.shared.orientation = .portrait
        XCTAssert(app.wait(for: \.frame.width, toEqual: upright.width, timeout: 10))
        XCTAssert(shows("sideways"))
    }

    func testThePageComesBackWhenItsProcessEnds() {
        start()
        page.tap()
        type("kept")
        XCTAssert(shows("kept"))
        endPageProcess()
        XCTAssert(shows("kept", within: 20))
        // The new page shows its text a moment before its scripts take a touch beside it.
        sleep(1)
        page.tap()
        type("more")
        XCTAssert(shows("keptmore"))
        endPageProcess()
        XCTAssert(app.buttons["Try Again"].waitForExistence(timeout: 20))
        app.buttons["Try Again"].tap()
        XCTAssert(shows("keptmore", within: 20))
    }
}
