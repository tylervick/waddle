import UIKit
import XCTest

/// The menus' rows are opaque `AppSurface` wherever the menu is shown (#710,
/// #711): the game page and Settings stand on the wall, and the wall must
/// not show through behind a row's text.
///
/// Before, `listRowBackground` was put on the `List`. It is a trait of the
/// row, and from there it reached the rows of some hosts and not others.
/// Measured with it there (iOS 27.0, 2026-12-22): on an iPhone 18 Pro the
/// pushed game page's rows took it, Settings' sheet kept the system's
/// opaque grey, (44, 44, 46), and on an iPad Pro 13-inch (M4) both screens,
/// in the panel, kept the system's glass, with the wall's bricks showing
/// through behind the rows' text. These read the pixels of a row from a
/// screenshot of the real app: on an iPhone the sheet and the pushed page,
/// on an iPad the panel. Without `waddleRowSurface()` three of those four
/// fail; the iPhone's game page passes either way.
final class MenuRowsTests: XCTestCase {

    @MainActor
    func testSettingsRowsAreOpaque() throws {
        let app = launch()
        let gear = app.buttons["touchSchemeMenu"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "gear missing")
        gear.tap()
        let row = app.buttons["hiddenGamesButton"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no Hidden Games row in Settings")
        try assertOpaqueSurface(row, "Settings' Hidden Games row")
    }

    @MainActor
    func testGamePageRowsAreOpaque() throws {
        let app = launch()
        openGamePage(app, tile: "playFreedoom1")
        let row = app.buttons["duplicateButton"]
        scrollTo(row, in: app, swiping: app.descendants(matching: .any).matching(identifier: "gamePage").firstMatch)
        try assertOpaqueSurface(row, "the game page's Duplicate row")
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 90), "the shelf never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 2) { ok.tap() }
        return app
    }

    /// The stretch of the row between its label and its trailing edge, a
    /// few points high across its middle, is every pixel `AppSurface`.
    @MainActor
    private func assertOpaqueSurface(_ row: XCUIElement, _ name: String,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        // Let a sheet or a panel finish arriving, and the wall be drawn.
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCUIScreen.main.screenshot()
        let image = try XCTUnwrap(shot.image.cgImage, file: file, line: line)
        let scale = CGFloat(image.width) / shot.image.size.width
        let frame = row.frame
        let region = CGRect(x: frame.minX + frame.width * 0.62, y: frame.midY - 2,
                            width: frame.width * 0.13, height: 4)
        let pixels = try rgb(in: CGRect(x: region.minX * scale, y: region.minY * scale,
                                        width: region.width * scale, height: region.height * scale), of: image)
        let surface = try Self.surface()
        let off = pixels.filter { pixel in zip(pixel, surface).contains { abs($0 - $1) > 3 } }
        if !off.isEmpty {
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(off.isEmpty, "\(name): \(off.count) of \(pixels.count) pixels are not AppSurface \(surface), "
                      + "e.g. \(off.prefix(4)); the row lets something show through, or is another fill",
                      file: file, line: line)
    }

    /// Each pixel as sRGB 0...255.
    private func rgb(in region: CGRect, of image: CGImage) throws -> [[Int]] {
        let crop = try XCTUnwrap(image.cropping(to: region.integral))
        let (w, h) = (crop.width, crop.height)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try data.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                                  bytesPerRow: w * 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return stride(from: 0, to: data.count, by: 4).map { [Int(data[$0]), Int(data[$0 + 1]), Int(data[$0 + 2])] }
    }

    /// `AppSurface` as the catalog ships it, read from its colorset (the
    /// UI test bundle carries no asset catalog; `ThemeContrastTests` reads
    /// it the same way).
    private static func surface() throws -> [Int] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Assets.xcassets/AppSurface.colorset/Contents.json")
        struct File: Decodable {
            struct Entry: Decodable { let color: Colour }
            struct Colour: Decodable { let components: [String: String] }
            let colors: [Entry]
        }
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        let components = try XCTUnwrap(file.colors.first).color.components
        return try ["red", "green", "blue"].map { key in
            let value = try XCTUnwrap(Double(XCTUnwrap(components[key])))
            return Int((value <= 1 ? value * 255 : value).rounded())
        }
    }
}
