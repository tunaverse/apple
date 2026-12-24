import XCTest

/// Nothing here goes through typeKey, which types as a keyboard of its own does and so closes the phone's.
final class KeyRowTests: TunaUITestCase {
    private var row: XCUIElement { app.otherElements["keys"] }

    private func key(_ name: String) -> XCUIElement { row.buttons[name] }

    /// A key of the phone's own keyboard. A letter has the name of the capital while the keyboard shows capitals.
    private func phoneKey(_ name: String) -> XCUIElement {
        let keys = app.keyboards.descendants(matching: .any)
        return keys[name].firstMatch.exists ? keys[name].firstMatch : keys[name.uppercased()].firstMatch
    }

    private func typed(_ name: String) { phoneKey(name).tap() }

    private func holding(_ modifier: String, _ letters: String...) {
        for letter in letters {
            key(modifier).tap()
            typed(letter)
        }
    }

    private func startTyping() {
        start()
        page.tap()
        if app.keyboards.buttons["Continue"].waitForExistence(timeout: 2) { app.keyboards.buttons["Continue"].tap() }
        XCTAssert(app.keyboards.keys.firstMatch.waitForExistence(timeout: 10))
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testAFileIsSaved() throws {
        startTyping()
        try write("", to: "saved.txt")
        holding("Control", "x", "f")
        XCTAssert(shows("Find file"))
        XCTAssert(app.keyboards.firstMatch.exists)
        type("Documents/saved.txt\n")
        XCTAssert(shows("saved.txt"))
        type("saved")
        key("Control").tap()
        XCTAssert(key("Control").isSelected)
        typed("x")
        XCTAssert(key("Control").wait(for: \.isSelected, toEqual: false, timeout: 5))
        holding("Control", "s")
        let file = try home().appending(path: "Documents/saved.txt")
        let deadline = Date.now + 10
        while Date.now < deadline, try String(contentsOf: file, encoding: .utf8).isEmpty { usleep(100_000) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines), "saved")
        XCTAssert(app.keyboards.firstMatch.exists)
        picture("keys upright")
    }

    func testACommandIsRunByName() {
        startTyping()
        key("Meta x").tap()
        XCTAssert(shows("M-x"))
        XCTAssert(app.keyboards.firstMatch.exists)
        type("goto-line\n")
        XCTAssert(shows("Go to line"))
        key("Control g").tap()
        XCTAssert(app.webViews.staticTexts["Go to line (default 1): "].waitForNonExistence(timeout: 10))
        XCTAssert(app.keyboards.firstMatch.exists)
    }

    func testTheEndsOfABufferAndTheArrows() {
        startTyping()
        type("one\ntwo")
        typed("numbers")
        typed("symbols")
        key("Meta").tap()
        typed("<")
        XCTAssert(key("Meta").wait(for: \.isSelected, toEqual: false, timeout: 5))
        type("a")
        XCTAssert(shows("aone"))
        key("Right").tap()
        type("b")
        XCTAssert(shows("aobne"))
        key("Down").tap()
        key("Left").tap()
        type("c")
        XCTAssert(shows("twco"))
        key("Left").press(forDuration: 1.5)
        type("d")
        XCTAssert(shows("daobne"))
    }

    func testALockedModifierStays() {
        startTyping()
        type("one two three")
        key("Control").doubleTap()
        XCTAssertEqual(key("Control").value as? String, "Locked")
        typed("a")
        typed("k")
        XCTAssert(app.webViews.staticTexts["one two three"].waitForNonExistence(timeout: 10))
        XCTAssertEqual(key("Control").value as? String, "Locked")
        key("Control").tap()
        XCTAssertFalse(key("Control").isSelected)
        typed("k")
        XCTAssert(shows("k"))
    }

    func testASwipedWordLetsAHeldModifierGo() {
        startTyping()
        type("so ")
        key("Control").tap()
        phoneKey("p").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: phoneKey("t").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: 600, thenHoldForDuration: 0.05)
        let isLetGo = key("Control").wait(for: \.isSelected, toEqual: false, timeout: 10)
        picture("swiped")
        XCTAssert(isLetGo, "Control is held, and the text is \(app.webViews.textViews.firstMatch.value ?? "gone")")
    }

    func testASwipedWordIsTextWhileAModifierIsLocked() {
        startTyping()
        type("so ")
        key("Control").doubleTap()
        phoneKey("p").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: phoneKey("t").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: 600, thenHoldForDuration: 0.05)
        sleep(2)
        picture("swiped while locked")
        let text = app.webViews.textViews.firstMatch.value as? String ?? ""
        XCTAssert(text.hasPrefix("so ") && text.count > 4, "the text is \(text)")
        XCTAssert(key("Control").isSelected)
        XCTAssert(app.webViews.staticTexts["*scratch*"].exists)
    }

    func testTheKeyboardClosesAndOpensAndTheKeysStay() {
        startTyping()
        picture("open")
        key("Keyboard").tap()
        XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        XCTAssert(row.exists)
        picture("closed")
        key("Meta x").tap()
        XCTAssert(shows("M-x"))
        key("Control g").tap()
        key("Keyboard").tap()
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        key("Keyboard").press(forDuration: 1)
        app.buttons["Show Keys Without Keyboard"].tap()
        key("Keyboard").tap()
        XCTAssert(row.waitForNonExistence(timeout: 10))
        page.tap()
        XCTAssert(row.waitForExistence(timeout: 10))
        key("Keyboard").press(forDuration: 1)
        app.buttons["Show Keys Without Keyboard"].tap()
    }

    func testTheKeyboardOpensBeforeTheTextIsTouched() {
        start()
        key("Keyboard").tap()
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        typed("a")
        XCTAssert(shows("A") || shows("a"))
    }

    /// The colours at the four corners of the screen and at the middle of its sides, as the screen itself has them.
    private func edges() throws -> [String: [UInt8]] {
        let screen = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let places: [(String, Double, Double)] = [("top left", 0, 0), ("top right", 1, 0), ("left", 0, 0.5), ("right", 1, 0.5), ("bottom left", 0, 1), ("bottom right", 1, 1)]
        var colors: [String: [UInt8]] = [:]
        for (name, x, y) in places {
            var color = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(data: &color, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let at = CGPoint(x: 2 + x * Double(screen.width - 5), y: 2 + y * Double(screen.height - 5))
            context.draw(try XCTUnwrap(screen.cropping(to: CGRect(origin: at, size: CGSize(width: 1, height: 1)))), in: CGRect(x: 0, y: 0, width: 1, height: 1))
            colors[name] = color
        }
        return colors
    }

    private func checkEdges(isDark: Bool, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let colors = try edges(), corner = try XCTUnwrap(colors["top left"])
        for (place, color) in colors { XCTAssert(zip(color, corner).allSatisfy { abs(Int($0) - Int($1)) <= 1 }, "\(name), \(place): \(colors)", file: file, line: line) }
        XCTAssertEqual(corner[0] < 128, isDark, name, file: file, line: line)
    }

    /// tools/test-ios.sh runs it once more with the simulator dark, which XCTest's own setting does not make a new one.
    func testThePageReachesEveryEdge() throws {
        let name = ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light"
        startTyping()
        type("(define (hello) 'world)")
        for (orientation, turned) in [(UIDeviceOrientation.portrait, "upright"), (.landscapeLeft, "sideways")] {
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            picture("\(name)-\(turned)-keyboard")
            key("Keyboard").tap()
            sleep(2)
            picture("\(name)-\(turned)")
            try checkEdges(isDark: name == "dark", "\(name) \(turned)")
            page.tap()
            sleep(2)
        }
    }

    func testADarkPageOnALightPhoneReachesEveryEdge() throws {
        start()
        end()
        try write(":root { color-scheme: dark; }\n", to: "tuna/dark.css")
        let first = try String(contentsOf: initFile, encoding: .utf8)
        try (first + "(tables:set! web:stylesheets 'dark \"dark.css\")\n").write(to: initFile, atomically: true, encoding: .utf8)
        startTyping()
        picture("dark page-keyboard")
        key("Keyboard").tap()
        sleep(2)
        picture("dark page")
        try checkEdges(isDark: true, "dark page")
    }
}
