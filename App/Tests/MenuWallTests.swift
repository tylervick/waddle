import SwiftUI
import UIKit
import XCTest
@testable import Waddle

/// The menus' wall (#710, #711): the game page, Settings and every screen
/// under it stand on BRICK9 `WallBackdrop.menuDarkening` steps darker than
/// the shelf's, and their section headers and footers stand straight on it,
/// with no bed behind them.
///
/// What a header is held to. The wall is fixed and the list scrolls over it,
/// so any header or footer can come to rest over any pixel of the wall, the
/// lamp's lit courses included. The lightest pixel of the whole wall, as it
/// is drawn at each window the menus are shown in, therefore bounds the
/// pixels behind every one of them. A test against the strip's lightest
/// texel alone would be the same number by another road; this one renders
/// the wall, so a change to how it is composed is caught too.
@MainActor
final class MenuWallTests: XCTestCase {
    private var seededGameIDs: [UUID] = []

    override func tearDown() async throws {
        for id in seededGameIDs {
            try? FileManager.default.removeItem(at: LibraryService.savesDirectory(forGameID: id))
        }
        seededGameIDs = []
    }

    /// The windows the menus are drawn in: an iPhone 18 Pro, a closed iPhone
    /// Duo, the open Duo's panel side and an iPad Pro 13-inch, upright and
    /// turned.
    private static let windows: [(String, CGSize)] = [
        ("iPhone", CGSize(width: 402, height: 874)),
        ("iPhone turned", CGSize(width: 874, height: 402)),
        ("closed Duo", CGSize(width: 466, height: 678)),
        ("open Duo", CGSize(width: 951, height: 669)),
        ("iPad", CGSize(width: 1032, height: 1376)),
        ("iPad turned", CGSize(width: 1376, height: 1032)),
    ]

    // MARK: The wall itself

    /// `AppSecondaryText`, the colour of every `WaddleSectionHeader`, and the
    /// system's secondary label, the colour of a section's footer, each at
    /// 4.5:1 or better on the lightest pixel of the menus' wall.
    func testHeadersAndFootersClearAAOnTheLightestPixelOfTheWall() async throws {
        for (name, size) in Self.windows {
            let layout = WallBackdropComposer.Layout(points: size, ground: .wall,
                                                     darkening: WallBackdrop.menuDarkening)
            _ = await WallBackdropCache.shared.frames(for: layout)
            let image = try render(MenuWall(), size: size)
            let lightest = try lightest(in: CGRect(origin: .zero, size: size), of: image)
            XCTAssertGreaterThan(lightest.luminance, 0.005, "\(name): no wall was drawn; the case proves nothing")
            assertTextClearsAA(on: lightest, name)
        }
    }

    /// The shelf's own wall, undarkened, fails the same test: the darkening
    /// is what the headers stand on, not a margin to spare.
    func testTheShelfsWallWouldNotDo() async throws {
        let size = CGSize(width: 402, height: 874)
        let layout = WallBackdropComposer.Layout(points: size, ground: .wall, darkening: 0)
        _ = await WallBackdropCache.shared.frames(for: layout)
        let image = try render(WallBackdrop(ground: .wall), size: size)
        let lightest = try lightest(in: CGRect(origin: .zero, size: size), of: image)
        XCTAssertLessThan(contrast(UIColor(Color.appSecondaryText), on: lightest), 4.5)
    }

    // MARK: The screens on it

    /// Settings, hosted: what shows in its margins, beside the rows and
    /// under its headers, is the menus' wall, at the ordinary text size and
    /// the largest, and with Reduce Transparency on. Before, a flat
    /// `appBackground`.
    func testSettingsStandsOnTheMenusWall() async throws {
        let fixture = ShelfPreviewFixture.factory()
        try await assertStandsOnTheWall("Settings", PlayerSettingsView(library: fixture.library))
    }

    /// The game page, hosted: the menus' wall in its margins, where the
    /// title art, blurred, used to be.
    func testTheGamePageStandsOnTheMenusWall() async throws {
        let fixture = ShelfPreviewFixture.continueHero()
        let game = try XCTUnwrap(try fixture.library.shelfGames().first)
        seededGameIDs.append(game.id)
        try await assertStandsOnTheWall("game page", NavigationStack {
            GamePageView(game: game, library: fixture.library, onPlay: { _, _ in }, onChanged: {}, onClose: {})
        })
    }

    private func assertStandsOnTheWall(_ name: String, _ screen: some View) async throws {
        let size = CGSize(width: 402, height: 874)
        let layout = WallBackdropComposer.Layout(points: size, ground: .wall,
                                                 darkening: WallBackdrop.menuDarkening)
        _ = await WallBackdropCache.shared.frames(for: layout)
        // Every colour the menus' wall has at this window.
        let wall = Set(try pixels(in: CGRect(origin: .zero, size: size), of: render(MenuWall(), size: size)))
        for (typeSize, reduce) in [(DynamicTypeSize.large, false), (.accessibility5, false), (.large, true)] {
            let label = "\(name), \(typeSize)\(reduce ? ", Reduce Transparency" : "")"
            let window = try show(UIHostingController(rootView: screen
                .environment(\.dynamicTypeSize, typeSize)
                .environment(\._accessibilityReduceTransparency, reduce)), size: size)
            defer { window.isHidden = true }
            // The leading margin, below the navigation bar: no row, header or
            // button reaches into its first 12 pt.
            let margin = CGRect(x: 0, y: 140, width: 12, height: size.height - 240)
            var image = try capture(window)
            // The wall's picture is composed off the main thread.
            for _ in 0..<40 where try Set(pixels(in: margin, of: image)).count <= 3 {
                try await Task.sleep(for: .milliseconds(50))
                image = try capture(window)
            }
            XCTAssertGreaterThan(try Set(pixels(in: margin, of: image)).count, 3,
                                 "\(label): the margin is flat; the wall is not behind the screen")
            let strangers = try pixels(in: margin, of: image).filter { !wall.contains($0) }
            XCTAssertTrue(strangers.isEmpty, "\(label): \(strangers.count) pixels of the margin are no colour of "
                          + "the menus' wall; something else is behind the screen")
            assertTextClearsAA(on: try lightest(in: margin, of: image), label)
        }
    }

    // MARK: Contrast

    private func assertTextClearsAA(on background: Pixel, _ name: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let header = contrast(UIColor(Color.appSecondaryText), on: background)
        XCTAssertGreaterThanOrEqual(header, 4.5, "\(name): a section header", file: file, line: line)
        // The footer's colour is see-through: blended over the pixel it is on.
        let footer = contrast(UIColor.secondaryLabel, on: background)
        XCTAssertGreaterThanOrEqual(footer, 4.5, "\(name): a section footer", file: file, line: line)
    }

    /// The text's colour, resolved dark and, where it is see-through as the
    /// system's labels are, laid over the pixel first.
    private func contrast(_ text: UIColor, on background: Pixel) -> Double {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        text.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
        func over(_ c: CGFloat, _ under: Double) -> Double { Double(c) * Double(a) + under * (1 - Double(a)) }
        let foreground = Self.luminance(over(r, background.r), over(g, background.g), over(b, background.b))
        let (hi, lo) = (max(foreground, background.luminance), min(foreground, background.luminance))
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: Drawing

    private func show(_ host: UIViewController, size: CGSize) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return window
    }

    private func render(_ view: some View, size: CGSize) throws -> CGImage {
        let window = try show(UIHostingController(rootView: view.ignoresSafeArea()), size: size)
        defer { window.isHidden = true }
        return try capture(window)
    }

    /// At one pixel a point.
    private func capture(_ window: UIWindow) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return try XCTUnwrap(UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }.cgImage)
    }

    private func pixels(in region: CGRect, of image: CGImage) throws -> [UInt32] {
        try XCTUnwrap(WallBackdropTexture.rgba(of: XCTUnwrap(image.cropping(to: region))))
    }

    private struct Pixel {
        let r: Double, g: Double, b: Double
        var luminance: Double { MenuWallTests.luminance(r, g, b) }
    }

    private func lightest(in region: CGRect, of image: CGImage) throws -> Pixel {
        try XCTUnwrap(pixels(in: region, of: image).map {
            Pixel(r: Double($0 & 0xFF) / 255, g: Double(($0 >> 8) & 0xFF) / 255, b: Double(($0 >> 16) & 0xFF) / 255)
        }.max { $0.luminance < $1.luminance })
    }

    /// WCAG 2 relative luminance.
    private nonisolated static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
}
