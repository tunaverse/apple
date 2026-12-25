import XCTest

/// The row of keys that Tuna's page draws over the phone's keyboard, and the button that opens and closes it. The keys are
/// typed by touch: typeKey types as a hardware keyboard does, which puts the phone's away and the row with it.
final class PageKeysTests: TunaUITestCase {
    private var keyboard: XCUIElement { app.keyboards.firstMatch }

    private func key(_ name: String) -> XCUIElement { app.webViews.descendants(matching: .any)[name].firstMatch }

    private var toggle: XCUIElement { app.webViews.buttons["Keyboard"].firstMatch }

    private var control: XCUIElement { key("Control") }

    private var text: String { app.webViews.textViews.firstMatch.value as? String ?? "" }

    /// A letter has the name of the capital while the keyboard shows capitals.
    private func phoneKey(_ name: String) -> XCUIElement {
        let keys = app.keyboards.descendants(matching: .any)
        return keys[name].firstMatch.exists ? keys[name].firstMatch : keys[name.uppercased()].firstMatch
    }

    private func holdingControl(_ letters: String...) {
        for letter in letters {
            control.tap()
            phoneKey(letter).tap()
        }
    }

    private func openKeyboard() {
        // Until the page is drawn the app's cover lies over it, and in a simulator just booted that takes a while.
        XCTAssert(page.wait(for: \.isHittable, toEqual: true, timeout: 30))
        sleep(2)
        page.tap()
        if app.keyboards.buttons["Continue"].waitForExistence(timeout: 2) { app.keyboards.buttons["Continue"].tap() }
        XCTAssert(app.keyboards.keys.firstMatch.waitForExistence(timeout: 10))
        XCTAssert(control.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Run once more in a dark simulator with APPEARANCE set to dark, it pictures the row in the dark.
    func testTheRowComesWithTheKeyboardAndSitsOnIt() {
        let name = ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light"
        for (orientation, turned) in [(UIDeviceOrientation.portrait, "upright"), (.landscapeLeft, "sideways")] {
            XCUIDevice.shared.orientation = orientation
            start()
            XCTAssertFalse(control.exists, turned)
            openKeyboard()
            picture("page-keys-\(name)-\(turned)")
            // What iOS puts over the keys, its suggestions among them, is part of the keyboard, and XCTest's keyboard leaves it out.
            let keyboardTop = app.descendants(matching: .any)["inputView"].firstMatch.frame.minY
            XCTAssertEqual(key("Keys").frame.maxY, keyboardTop, accuracy: 1, turned)
            XCTAssertEqual(page.frame.maxY, keyboardTop, accuracy: 1, turned)
            for label in ["Escape", "tab", "Control", "meta", "super"] { XCTAssert(key(label).isHittable, "\(turned) \(label)") }
        }
    }

    func testControlSavesAFile() throws {
        start()
        try write("", to: "saved.txt")
        openKeyboard()
        holdingControl("x", "f")
        XCTAssert(shows("Find file:"))
        type("Documents/saved.txt\n")
        XCTAssert(shows("saved.txt"))
        type("saved")
        holdingControl("x", "s")
        let file = try home().appending(path: "Documents/saved.txt")
        let deadline = Date.now + 10
        while Date.now < deadline, try String(contentsOf: file, encoding: .utf8).isEmpty { usleep(100_000) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines), "saved")
        XCTAssert(keyboard.exists)
    }

    func testASwipedWordAfterControlIsText() {
        start()
        openKeyboard()
        type("so ")
        XCTAssert(control.waitForExistence(timeout: 10))
        control.tap()
        picture("page-keys-control-held")
        let middle = CGVector(dx: 0.5, dy: 0.5)
        phoneKey("p").coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.05, thenDragTo: phoneKey("t").coordinate(withNormalizedOffset: middle), withVelocity: 600, thenHoldForDuration: 0.05)
        sleep(3)
        picture("page-keys-swiped-word")
        XCTAssert(text.hasPrefix("so ") && text.count > 4, "the text is \(text)")
        XCTAssert(app.webViews.staticTexts["*scratch*"].exists)
        // Control has let go, so the next letter is text.
        let before = text.count
        phoneKey("k").tap()
        sleep(1)
        XCTAssertGreaterThan(text.count, before, "the text is \(text)")
    }

    private func closeKeyboard() {
        toggle.tap()
        XCTAssert(keyboard.waitForNonExistence(timeout: 10))
        XCTAssert(control.waitForNonExistence(timeout: 10))
    }

    func testTheButtonClosesAndOpensTheKeyboard() {
        start()
        openKeyboard()
        for _ in 0..<2 {
            closeKeyboard()
            sleep(3)
            XCTAssertFalse(keyboard.exists)
            toggle.tap()
            XCTAssert(keyboard.waitForExistence(timeout: 10))
            XCTAssert(control.waitForExistence(timeout: 10))
        }
        closeKeyboard()
        openKeyboard()
    }

    func testTheClosedKeyboardStaysClosedWhenTunaDraws() throws {
        start()
        end()
        let first = try String(contentsOf: initFile, encoding: .utf8)
        try (first + """

            (import (timers) (echo-area))
            (define (tick n) (echo-area:message! "tick ~a" n) (timers:run-after 1 (lambda () (tick (+ n 1)))))
            (tick 0)

            """).write(to: initFile, atomically: true, encoding: .utf8)
        start()
        openKeyboard()
        closeKeyboard()
        let tick = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'tick '")).firstMatch
        XCTAssert(tick.waitForExistence(timeout: 10))
        let closedAt = tick.label
        sleep(6)
        XCTAssertNotEqual(tick.label, closedAt)
        XCTAssertFalse(keyboard.exists)
        XCTAssertFalse(control.exists)
        picture("page-keys-stays-closed")
        openKeyboard()
    }

    func testTheWholePageIsNotDraggedOverTheKeyboard() {
        start()
        openKeyboard()
        type("short")
        XCTAssert(control.waitForExistence(timeout: 10))
        sleep(1)
        let modeLine = app.webViews.staticTexts["*scratch*"].firstMatch
        let line = modeLine.frame, row = control.frame
        for from in [modeLine, control, app.webViews.textViews.firstMatch] {
            for distance in [-250.0, 150] {
                let start = from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: 400, thenHoldForDuration: 1)
                sleep(1)
                XCTAssert(keyboard.exists)
                XCTAssertEqual(modeLine.frame, line)
                XCTAssertEqual(control.frame, row)
            }
        }
        picture("page-keys-dragged")
    }

    /// In text that can be edited, iOS answers a long press and a drag by moving the cursor, and selects from a double tap.
    func testALongPressMovesTheCursorAndADoubleTapAndADragSelect() {
        start()
        openKeyboard()
        type("alpha bravo charlie delta")
        XCTAssert(control.waitForExistence(timeout: 10))
        sleep(1)
        // Of the line as it is now: typing in it makes its elements anew.
        let line = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'bravo'")).firstMatch.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func place(_ character: Double, below: Double = 0) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: line.minX + line.width * character / 25, dy: line.midY + below))
        }
        place(20).press(forDuration: 1, thenDragTo: place(5), withVelocity: 100, thenHoldForDuration: 0.5)
        sleep(1)
        picture("page-keys-long-press")
        phoneKey("x").tap()
        XCTAssert(shows("alphax bravo"), "the text is \(text)")
        sleep(1)
        place(9).doubleTap()
        XCTAssert(app.menuItems["Copy"].waitForExistence(timeout: 5) || app.buttons["Copy"].exists, app.debugDescription)
        // The handle that ends the selection hangs under the end of the word. Tuna's status line counts what is selected,
        // here from "bravo" to the end of "charlie".
        place(12, below: 14).press(forDuration: 0.3, thenDragTo: place(20, below: 14), withVelocity: 100, thenHoldForDuration: 0.5)
        sleep(1)
        picture("page-keys-selected")
        XCTAssert(shows("13 characters"), app.debugDescription)
    }
}
