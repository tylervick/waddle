import XCTest
import SwiftUI
@testable import Waddle

/// The bevelled button's block (#708), read cell by cell: what a press, a
/// disabled button and the light do to it, and that it stays on whole
/// `Theme.pixelSize` cells inside the frame the button has always had.
final class PixelBlockTests: XCTestCase {

    private typealias P = Theme.ButtonPalette

    /// A press sinks the face 4 pt, which is two 2 pt cells.
    func testAPressSinksTheFaceFourPoints() {
        for kind in [PixelBlock.Kind.primary, .secondary] {
            let idle = PixelBlock(columns: 80, rows: 22, kind: kind, state: .idle)
            let pressed = PixelBlock(columns: 80, rows: 22, kind: kind, state: .pressed)
            let sink = pressed.faceRows.lowerBound - idle.faceRows.lowerBound
            XCTAssertEqual(CGFloat(sink) * Theme.pixelSize, 4, "\(kind)")
            // What the face sank past is the slot's dark floor, edge to edge.
            for y in 1..<pressed.faceRows.lowerBound {
                for x in 2..<(pressed.columns - 2) {
                    XCTAssertEqual(pressed.color(column: x, row: y), P.grey0b, "\(kind) (\(x), \(y))")
                }
            }
            // And the outer frame did not move: the block fills the same grid.
            XCTAssertEqual(pressed.runs.map(\.row).max(), idle.runs.map(\.row).max())
            XCTAssertEqual(PixelBlock.labelOffset(pressed: true) - PixelBlock.labelOffset(pressed: false), 4)
        }
    }

    /// Light from above-left: idle, the top ring is lighter than the bottom
    /// ring; pressed, the light has moved to the far edge.
    func testTheLightMovesToTheFarEdgeWhenPressed() {
        func luminance(_ c: PixelRGB?) -> Int {
            guard let c else { return -1 }
            return Int(c.red) * 2126 + Int(c.green) * 7152 + Int(c.blue) * 722
        }
        for kind in [PixelBlock.Kind.primary, .secondary] {
            for (state, lightOnTop) in [(PixelBlock.State.idle, true), (.pressed, false)] {
                let block = PixelBlock(columns: 80, rows: 22, kind: kind, state: state)
                let x = block.columns / 2
                let top = block.color(column: x, row: block.faceRows.lowerBound)
                let bottom = block.color(column: x, row: block.faceRows.upperBound)
                XCTAssertEqual(luminance(top) > luminance(bottom), lightOnTop, "\(kind) \(state)")
            }
        }
    }

    /// Disabled is a flat grey block: one face colour, and no bevel ring
    /// lighter than it anywhere.
    func testDisabledIsFlatWithNoBevelLight() {
        for kind in [PixelBlock.Kind.primary, .secondary] {
            let block = PixelBlock(columns: 80, rows: 22, kind: kind, state: .disabled)
            XCTAssertEqual(block.faceColors, [P.grey27])
            let colors = Set(block.runs.map(\.color))
            XCTAssertEqual(colors, [P.outline, P.grey27, P.grey1b, P.grey13, P.grey0b], "\(kind)")
        }
    }

    /// Opaque everywhere inside the outline: only the stepped corners leave
    /// the wall showing, so nothing depends on transparency.
    func testOnlyTheSteppedCornersAreLeftOpen() {
        for kind in [PixelBlock.Kind.primary, .secondary] {
            for state in [PixelBlock.State.idle, .pressed, .disabled] {
                let block = PixelBlock(columns: 40, rows: 22, kind: kind, state: state)
                var open = 0
                for y in 0..<block.rows {
                    for x in 0..<block.columns where block.color(column: x, row: y) == nil { open += 1 }
                }
                XCTAssertEqual(open, 4 * 3, "\(kind) \(state): three cells at each corner")
            }
        }
    }

    /// Whole cells, anchored at the origin, inside the frame at every size:
    /// a fractional frame loses its remainder rather than smearing a cell.
    func testTheBlockIsWholeCellsInsideTheFrame() {
        for size in [CGSize(width: 174.5, height: 44), CGSize(width: 361, height: 101.33),
                     CGSize(width: 44, height: 44)] {
            let block = PixelBlock(size: size, kind: .primary, state: .idle)
            XCTAssertLessThanOrEqual(CGFloat(block.columns) * Theme.pixelSize, size.width)
            XCTAssertLessThanOrEqual(CGFloat(block.rows) * Theme.pixelSize, size.height)
            XCTAssertGreaterThan(CGFloat(block.columns + 1) * Theme.pixelSize, size.width)
            XCTAssertGreaterThan(CGFloat(block.rows + 1) * Theme.pixelSize, size.height)
            for run in block.runs {
                XCTAssertGreaterThanOrEqual(run.column, 0)
                XCTAssertLessThanOrEqual(run.column + run.length, block.columns)
            }
        }
    }

    /// The label is centred on the face, which sits inside the frame's
    /// vertical padding at the smallest button: moved, it still clears the
    /// face's edges.
    func testTheLabelStaysOnTheFaceAtTheSmallestButton() {
        let padding = Theme.buttonVerticalPadding
        // Idle face: one outline cell on top; outline plus lip below.
        let idleTopRoom = padding + PixelBlock.labelOffset(pressed: false) - Theme.pixelSize
        let idleBottomRoom = padding - PixelBlock.labelOffset(pressed: false)
            - CGFloat(1 + PixelBlock.lip) * Theme.pixelSize
        XCTAssertGreaterThanOrEqual(idleTopRoom, 0)
        XCTAssertGreaterThanOrEqual(idleBottomRoom, 0)
        XCTAssertEqual(idleTopRoom, idleBottomRoom)
        let pressedTopRoom = padding + PixelBlock.labelOffset(pressed: true)
            - CGFloat(1 + PixelBlock.sinkCells) * Theme.pixelSize
        let pressedBottomRoom = padding - PixelBlock.labelOffset(pressed: true) - 2 * Theme.pixelSize
        XCTAssertEqual(pressedTopRoom, pressedBottomRoom)
        XCTAssertGreaterThanOrEqual(pressedTopRoom, 0)
    }
}
