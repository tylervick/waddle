import SwiftUI
import UIKit
import XCTest
@testable import Waddle

/// The shelf over the wall (#709): where the pool starts, what is behind the
/// words that stand on the wall, the player arrow, and the two accessibility
/// settings the backdrop and the beds over it answer to.
@MainActor
final class ShelfBackdropTests: XCTestCase {

    // MARK: The horizon

    /// A strip at the foot of the window, 64 pt deep and less than a course
    /// more, wherever the first row ends above it; on a whole 32 pt course;
    /// and never behind the first row.
    func testThePoolIsAStripAtTheFootOfTheWindow() {
        XCTAssertEqual(ShelfBackdrop.poolTop(windowHeight: 874, firstRowBottom: 470), 800)
        XCTAssertEqual(ShelfBackdrop.poolTop(windowHeight: 874, firstRowBottom: nil), 800)
        XCTAssertEqual(ShelfBackdrop.poolTop(windowHeight: 874, firstRowBottom: 660), 800)
        XCTAssertEqual(ShelfBackdrop.poolTop(windowHeight: 1017, firstRowBottom: 500), 928)
        for height in stride(from: CGFloat(350), through: 1376, by: 13) {
            for row in stride(from: CGFloat(0), through: height * 1.5, by: 7) {
                guard let top = ShelfBackdrop.poolTop(windowHeight: height, firstRowBottom: row) else { continue }
                XCTAssertGreaterThanOrEqual(top, row + ShelfBackdrop.clearance)
                XCTAssertEqual(top.truncatingRemainder(dividingBy: 32), 0)
                XCTAssertGreaterThanOrEqual(height - top, ShelfBackdrop.shallowestPool)
                XCTAssertLessThan(height - top, ShelfBackdrop.shallowestPool + 32)
            }
        }
    }

    /// No room under the first row: the wall goes to the floor.
    func testAWindowTheFirstRowFillsHasNoPool() {
        XCTAssertNil(ShelfBackdrop.poolTop(windowHeight: 874, firstRowBottom: 800))
        XCTAssertNil(ShelfBackdrop.poolTop(windowHeight: 402, firstRowBottom: 900))
    }

    // MARK: What is behind the words

    /// The pixels behind each caption that stands on the wall, where the wall
    /// is lightest: centred on the lamp, which scrolling can bring any of them
    /// to. The captions are the shelf's own, drawn with their words clear.
    func testTheCaptionsClearAAOnThePixelsBehindThem() async throws {
        let played = Date(timeIntervalSinceNow: -7200)
        for size in [DynamicTypeSize.large, .accessibility5] {
            try await check("stacked \(size)", at: size, isolating: nil,
                            HeroStackedCaption(title: "Freedoom Phase 1", lastPlayed: played,
                                               actionColor: .clear, secondaryColor: .clear))
            let text = HeroSideBySideCaption.lastPlayedText(played)
            let category = UIContentSizeCategory(size)
            // The two lines only: the buttons under them are their own glass.
            let lines = HeroSideBySideCaption.titleHeight("Doom", width: 300, category: category)
                + ShelfHeroLayout.captionSpacing
                + UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith:
                    UITraitCollection(preferredContentSizeCategory: category)).lineHeight
            try await check("side by side \(size)", at: size, isolating: lines,
                            HeroSideBySideCaption(title: "Doom", lastPlayed: text,
                                                  buttonArrangement: .column, secondaryColor: .clear))
        }
    }

    private func check(_ name: String, at size: DynamicTypeSize, isolating lines: CGFloat?,
                       _ caption: some View) async throws {
        let window = CGSize(width: 402, height: 874)
        let layout = WallBackdropComposer.Layout(points: window, ground: .wall, darkening: 0)
        _ = await WallBackdropCache.shared.frames(for: layout)
        let captionSize = UIHostingController(rootView: caption.environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: 300, height: CGFloat.infinity))
        // The lamp's own course.
        let top = CGFloat(layout.lampRow) * 2
        let image = try render(
            ZStack(alignment: .top) {
                WallBackdrop(ground: .wall)
                caption
                    // What the title, which names no colour, is drawn in.
                    .foregroundStyle(.clear)
                    .environment(\.dynamicTypeSize, size)
                    .frame(width: 300, alignment: .leading)
                    .padding(.top, top)
            }
            .ignoresSafeArea(), size: window)
        // As much of it as the text covers at the least: a text's first
        // letters, from its leading edge.
        let region = CGRect(x: (window.width - 300) / 2, y: top, width: 60,
                            height: lines ?? captionSize.height)
        let behind = try lightest(in: region, of: image)
        XCTAssertGreaterThan(behind, 0.01, "\(name): no wall was drawn behind the caption; the case proves nothing")
        for (colour, text) in [("secondary", UIColor(Color.appSecondaryText)), ("accent", UIColor(Color.appAccent)),
                               ("white", UIColor.white)] {
            let ratio = (luminance(text) + 0.05) / (behind + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name): \(colour) on the lightest pixel behind it")
        }
    }

    // MARK: Reduce Motion and Reduce Transparency

    /// The real shelf, as a first launch has it: its pool turns, then holds
    /// still; with Reduce Motion on it never moves.
    func testTheShelfsPoolTurnsBrieflyThenHoldsStill() async throws {
        for reduceMotion in [false, true] {
            let fixture = ShelfPreviewFixture.firstLaunch()
            let host = UIHostingController(rootView: NavigationStack {
                ShelfView(library: fixture.library, importer: fixture.importer,
                          lastExitCode: .constant(nil), panelModel: ShelfPanelModel())
            }
            .environment(\._accessibilityReduceMotion, reduceMotion))
            let size = CGSize(width: 402, height: 874)
            let window = try show(host, size: size)
            defer { window.isHidden = true }
            // The strip at the foot, below the last row of tiles' reach.
            let pool = CGRect(x: 0, y: 810, width: 402, height: 56)
            // Until the pool's green is up, which is composed off the main thread.
            let deadline = Date().addingTimeInterval(10)
            while try !isGreen(pool, of: capture(window)), Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(try isGreen(pool, of: capture(window)), "no pool below a first launch's shelf")
            var seen = Set<[UInt32]>()
            for _ in 0..<12 {
                seen.insert(try pixels(in: pool, of: capture(window)))
                try await Task.sleep(for: .milliseconds(90))
            }
            if reduceMotion {
                XCTAssertEqual(seen.count, 1, "the pool moved with Reduce Motion on")
                continue
            }
            XCTAssertGreaterThan(seen.count, 1, "the pool never moved, so the cases below prove nothing")
            // Past the turn, which began when the pool appeared.
            try await Task.sleep(for: .seconds(2.5))
            seen = []
            for _ in 0..<12 {
                seen.insert(try pixels(in: pool, of: capture(window)))
                try await Task.sleep(for: .milliseconds(90))
            }
            XCTAssertEqual(seen.count, 1, "the pool still moves after its turn")
        }
    }

    /// The real shelf with a Continue hero at the largest text size: its first
    /// layout passes put the first row, and so the pool, at several heights
    /// within one frame, and the last leaves no room for a pool. The picture
    /// that stays is the last one's: wall to the floor, no pool behind a tile.
    ///
    /// Which heights land on the fault differs by device, so it tries several,
    /// all too short for a pool under the first row on any of them.
    func testThePictureIsTheLastLayoutsAtTheLargestTextSize() async throws {
        for height in [CGFloat(760), 800, 850] {
            // Empty the cache, with pictures no shelf may borrow: one already
            // there would be shown whether or not the shelf ever asked for it.
            for i in 1...WallBackdropCache.capacity {
                _ = await WallBackdropCache.shared.frames(for: WallBackdropComposer.Layout(
                    width: 16 * i, height: 16, ground: .wall, darkening: WallBackdropComposer.maxDarkening))
            }
            let fixture = ShelfPreviewFixture.continueHero()
            let host = UIHostingController(rootView: NavigationStack {
                ShelfView(library: fixture.library, importer: fixture.importer,
                          lastExitCode: .constant(nil), panelModel: ShelfPanelModel())
            }
            .environment(\.dynamicTypeSize, .accessibility5))
            let window = try show(host, size: CGSize(width: 440, height: height))
            defer { window.isHidden = true }
            // The strip of wall beside the tiles, at the floor.
            let floor = CGRect(x: 0, y: height - 100, width: 12, height: 90)
            func isDrawn() throws -> Bool { try Set(pixels(in: floor, of: capture(window))).count > 3 }
            let deadline = Date().addingTimeInterval(10)
            while try !isDrawn(), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(try isDrawn(), "\(height) pt: no wall was drawn, so the case proves nothing")
            // Long enough for a picture still being composed to arrive.
            try await Task.sleep(for: .seconds(1))
            XCTAssertFalse(try isGreen(floor, of: capture(window)),
                           "\(height) pt: a pool from an earlier layout pass is behind the first tile row")
        }
    }

    /// Over white, a bed that lets anything through is lighter than its own
    /// colour; with Reduce Transparency on none is.
    func testTheBedsAreOpaqueWithReduceTransparency() throws {
        func brightest(_ bed: some View, reduce: Bool) throws -> Double {
            let image = try render(ZStack { Color.white; bed }
                .environment(\._accessibilityReduceTransparency, reduce), size: CGSize(width: 100, height: 100))
            return try lightest(in: CGRect(x: 30, y: 2, width: 40, height: 96), of: image)
        }
        let surface = luminance(UIColor(Color.appSurface))
        XCTAssertGreaterThan(try brightest(TileScrimBackground(), reduce: false), surface + 0.1)
        XCTAssertEqual(try brightest(TileScrimBackground(), reduce: true), surface, accuracy: 0.005)
        XCTAssertGreaterThan(try brightest(WallTextScrim(), reduce: false), surface + 0.1)
        XCTAssertEqual(try brightest(WallTextScrim(), reduce: true),
                       luminance(UIColor(Color.appBackground)), accuracy: 0.005)
        // Opaque whatever the setting.
        XCTAssertEqual(try brightest(Color.clear.waddleCard(), reduce: false), surface, accuracy: 0.02)
    }

    // MARK: The pixel art

    private static let sizes: [(DynamicTypeSize, UIContentSizeCategory)] =
        DynamicTypeSize.allCases.map { ($0, UIContentSizeCategory($0)) }

    /// Whole device pixels a cell, growing with the type, and never taller
    /// than the line it stands in, so the caption keeps its height.
    func testTheArrowIsWholePixelsAndFitsItsLine() {
        XCTAssertTrue(PlayerArrow.rows.allSatisfy { $0.count == PlayerArrow.rows.count })
        XCTAssertEqual(PlayerArrow.rows, PlayerArrow.rows.reversed(), "the arrow points straight along the line")
        for scale in [CGFloat(2), 3] {
            var last: CGFloat = 0
            for (size, category) in Self.sizes {
                let cell = PlayerArrow.cellSize(for: size, displayScale: scale)
                XCTAssertEqual((cell * scale).rounded(), cell * scale, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(cell, last, "\(size) at \(scale)x")
                last = cell
                let line = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith:
                    UITraitCollection(preferredContentSizeCategory: category)).lineHeight
                XCTAssertLessThanOrEqual(cell * CGFloat(PlayerArrow.rows.count), line, "\(size) at \(scale)x")
            }
            XCTAssertGreaterThan(last, PlayerArrow.cellSize(for: .large, displayScale: scale) * 2)
        }
    }

    /// The arrow takes the line no further than `play.fill` did, and adds no
    /// height to it, so the caption breaks and stands as it did.
    func testTheArrowTakesNoMoreRoomThanTheGlyphItReplaced() {
        func fitted(_ view: some View, _ size: DynamicTypeSize) -> CGSize {
            UIHostingController(rootView: view.font(Theme.Typography.secondary).environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 2000, height: 2000))
        }
        for (size, _) in Self.sizes {
            let arrow = fitted(HStack(spacing: 4) { PlayerArrow(); Text("Continue") }, size)
            let glyph = fitted(HStack(spacing: 4) { Image(systemName: "play.fill"); Text("Continue") }, size)
            XCTAssertLessThanOrEqual(arrow.width, glyph.width + 1, "\(size)")
            XCTAssertLessThanOrEqual(arrow.height, glyph.height, "\(size)")
        }
    }

    /// The Add Games outline is drawn in the wall's 2 pt pixels.
    func testTheAddGamesDashesAreWholePixelsOfTheWall() {
        let stroke = ShelfView.addHintStroke
        XCTAssertEqual(stroke.lineWidth, 2)
        XCTAssertFalse(stroke.dash.isEmpty)
        for length in stroke.dash { XCTAssertEqual(length.truncatingRemainder(dividingBy: 2), 0) }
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
        return window
    }

    private func render(_ view: some View, size: CGSize) throws -> CGImage {
        let window = try show(UIHostingController(rootView: view.ignoresSafeArea()), size: size)
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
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

    private func isGreen(_ region: CGRect, of image: CGImage) throws -> Bool {
        let all = try pixels(in: region, of: image)
        let (r, g) = all.reduce((0, 0)) { ($0.0 + Int($1 & 0xFF), $0.1 + Int(($1 >> 8) & 0xFF)) }
        return g > r * 3 / 2 && g > all.count * 20
    }

    private func lightest(in region: CGRect, of image: CGImage) throws -> Double {
        try XCTUnwrap(pixels(in: region, of: image).map {
            luminance(Double($0 & 0xFF) / 255, Double(($0 >> 8) & 0xFF) / 255, Double(($0 >> 16) & 0xFF) / 255)
        }.max())
    }

    private func luminance(_ colour: UIColor) -> Double {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return luminance(Double(r), Double(g), Double(b))
    }

    /// WCAG 2 relative luminance.
    private func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
}
