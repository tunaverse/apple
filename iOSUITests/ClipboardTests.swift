import XCTest

/// Run by itself: tools/test-ios.sh looks for "from elsewhere and back" on the simulator's clipboard after it.
final class ClipboardTests: TunaUITestCase {
    func testTheClipboardIsThePhones() {
        // iOS gives the clipboard to the app in front alone.
        let test = XCUIApplication(bundleIdentifier: Bundle.main.bundleIdentifier!)
        test.activate()
        XCTAssert(test.wait(for: .runningForeground, timeout: 10))
        UIPasteboard.general.string = "from elsewhere"
        start()
        page.tap()
        // The keyboard offers it over its keys, some time after it has opened; XCTest calls it a button or a key.
        let paste = app.descendants(matching: .any)["RecentPaste"].firstMatch
        XCTAssert(paste.waitForExistence(timeout: 30))
        paste.tap()
        XCTAssert(shows("from elsewhere"))
        type(" and back")
        press("x", .control)
        press("h")
        press("w", .option)
        sleep(1)
    }
}
