import XCTest

final class PageEdgesTests: TunaUITestCase {
    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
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
        start()
        for (orientation, turned) in [(UIDeviceOrientation.portrait, "upright"), (.landscapeLeft, "sideways")] {
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            picture("\(name)-\(turned)")
            try checkEdges(isDark: name == "dark", "\(name) \(turned)")
        }
        XCUIDevice.shared.orientation = .portrait
        page.tap()
        sleep(2)
        picture("\(name)-keyboard")
    }

    func testADarkPageOnALightPhoneReachesEveryEdge() throws {
        start()
        end()
        try write(":root { color-scheme: dark; }\n", to: "tuna/dark.css")
        let first = try String(contentsOf: initFile, encoding: .utf8)
        try (first + "(tables:set! web:stylesheets 'dark \"dark.css\")\n").write(to: initFile, atomically: true, encoding: .utf8)
        start()
        sleep(2)
        picture("dark page")
        try checkEdges(isDark: true, "dark page")
    }
}
