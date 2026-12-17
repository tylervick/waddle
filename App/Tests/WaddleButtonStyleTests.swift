import XCTest
import SwiftUI
@testable import Waddle

/// The glass buttons (#708): the frame the shelf's and the game page's
/// height budgets are built on, and the one pixel glyph.
@MainActor
final class WaddleButtonStyleTests: XCTestCase {

    private func height<V: View>(_ view: V, _ size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: 361, height: CGFloat.infinity)).height
    }

    private func budget(_ category: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        return max(Theme.minimumTapTarget,
                   UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).lineHeight
                       + Theme.buttonVerticalPadding * 2)
    }

    /// The capsule is the label plus the vertical padding, at least the tap
    /// target: what `ShelfView.welcomeButtonHeight` and the game page charge.
    /// `.glassProminent` would not keep this (50 pt at `.large`).
    func testBothStylesKeepTheBudgetedHeight() {
        for (size, category) in [(DynamicTypeSize.large, UIContentSizeCategory.large),
                                 (.accessibility3, .accessibilityExtraLarge),
                                 (.accessibility5, .accessibilityExtraExtraExtraLarge)] {
            let primary = height(Button("Play") {}.buttonStyle(.waddlePrimary), size)
            let secondary = height(Button("New Game") {}.buttonStyle(.waddleSecondary), size)
            XCTAssertEqual(primary, budget(category), accuracy: 1.5, "primary \(size)")
            XCTAssertEqual(secondary, budget(category), accuracy: 1.5, "secondary \(size)")
            XCTAssertGreaterThanOrEqual(primary, Theme.minimumTapTarget)
        }
    }

    /// The glyph is shorter than a line of body text, so Add Your Games is
    /// exactly as tall with it as without.
    func testTheGlyphAddsNoHeight() {
        let withGlyph = height(Button {} label: { AddYourGamesLabel() }.buttonStyle(.waddlePrimary), .large)
        let without = height(Button("Add Your Games") {}.buttonStyle(.waddlePrimary), .large)
        XCTAssertEqual(withGlyph, without, accuracy: 0.5)
    }

    /// 8×8 cells of 2 pt, every edge on a whole cell, inside a 16 pt square.
    func testTheGlyphIsEightByEightOnTwoPointCells() {
        XCTAssertEqual(PixelImportGlyph.rows.count, 8)
        XCTAssertTrue(PixelImportGlyph.rows.allSatisfy { $0.count == 8 })
        XCTAssertEqual(PixelImportGlyph.cellSize, 2)
        XCTAssertEqual(PixelImportGlyph.side, 16)
        let cells = PixelImportGlyph.cells
        XCTAssertFalse(cells.isEmpty)
        for cell in cells {
            XCTAssertEqual(cell.minX.truncatingRemainder(dividingBy: 2), 0)
            XCTAssertEqual(cell.minY.truncatingRemainder(dividingBy: 2), 0)
            XCTAssertEqual(cell.size, CGSize(width: 2, height: 2))
            XCTAssertLessThanOrEqual(cell.maxX, 16)
            XCTAssertLessThanOrEqual(cell.maxY, 16)
        }
        // An arrow down into a tray: the tray's floor is a full row.
        XCTAssertEqual(PixelImportGlyph.rows.last, "########")
    }

    /// The press is drawn by the styles, close to iOS 26 glass: it grows a
    /// little and brightens, and under Reduce Motion it only brightens.
    /// `.interactive()` glass is not used because on iOS 27 it swallows taps
    /// on a context menu shown over it (#708; GamePageTests' menu test).
    func testThePressGrowsAndBrightensAndOnlyBrightensUnderReduceMotion() {
        XCTAssertEqual(WaddleButtonPress.scale(isPressed: false, reduceMotion: false), 1)
        XCTAssertEqual(WaddleButtonPress.scale(isPressed: true, reduceMotion: false), 1.04, accuracy: 0.001)
        XCTAssertEqual(WaddleButtonPress.scale(isPressed: true, reduceMotion: true), 1)
        XCTAssertEqual(WaddleButtonPress.brightness(isPressed: false), 0)
        XCTAssertGreaterThan(WaddleButtonPress.brightness(isPressed: true), 0)
        // Brightening the black label must not cost it its contrast: 0.08
        // lifts black to 8% grey, still far above 4.5:1 on the accent.
        XCTAssertLessThanOrEqual(WaddleButtonPress.brightness(isPressed: true), 0.1)
    }
}
