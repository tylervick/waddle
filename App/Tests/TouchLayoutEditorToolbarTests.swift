import SwiftUI
import UIKit
import XCTest
@testable import Waddle

/// The layout editor's toolbar at every text size (issue #422): Cancel,
/// Undo, Redo, Reset and Done since issue #676, and Cancel, Reset and Done
/// before it. In the band between MAP and MENU of a closed iPhone Duo the
/// three words used to share one squeezed row, and at the largest
/// accessibility size each broke two letters to a line.
///
/// The toolbar is measured as SwiftUI lays it out, in a hosting controller,
/// with the text size set in the environment so the answer does not follow
/// the simulator's own setting. What a whole word needs is measured
/// separately, from `UIFont`, and what an arrow needs by hosting the symbol
/// alone, and the two are compared: a toolbar one line tall cannot have
/// broken a word, and a taller one must be exactly as wide as the whole
/// words of one of its other two arrangements need. The squeezed row was
/// neither (204 pt tall and 251 pt wide where the widest word needs about
/// 190).
@MainActor
final class TouchLayoutEditorToolbarTests: XCTestCase {

    /// The safe area of a closed iPhone Duo held upright, the window the
    /// issue was measured in: 466x678 less the status column on the trailing
    /// edge. The column's width only narrows the band, so the layout's own
    /// figure for a full 466 pt is checked as well.
    private static let closedDuoSafeAreas = [CGSize(width: 382, height: 678),
                                             CGSize(width: 466, height: 678)]

    private func fittedSize(_ size: DynamicTypeSize, offered width: CGFloat) -> CGSize {
        let toolbar = TouchLayoutEditorToolbar(cancel: {}, done: {})
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: toolbar)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    /// The size a symbol is drawn at `size`, alone: a font cannot say
    /// (docs/learnings/words-broken-mid-word-at-accessibility-sizes.md).
    private func symbol(_ name: String, _ size: DynamicTypeSize) -> CGSize {
        let image = Image(systemName: name).environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: image)
            .sizeThatFits(in: CGSize(width: CGFloat(2000), height: CGFloat(2000)))
    }

    /// What the toolbar's five arrangements come to at `size`, from its
    /// parts measured one at a time.
    private struct Arrangements {
        let lineHeight: CGFloat
        /// All five in one row.
        let row: CGSize
        /// The three words over the two arrows.
        let twoRows: CGSize
        /// Cancel, then the arrows and the word Reset, then Done.
        let columnWithReset: CGSize
        /// Cancel, then the arrows and Reset's symbol, then Done.
        let columnWithSymbol: CGSize
        /// Cancel, the menu's symbol, Done: Undo and Redo are in the menu.
        let columnWithMenu: CGSize

        /// In the order the toolbar tries them.
        var inOrder: [(name: String, size: CGSize)] {
            [("row", row), ("two rows", twoRows), ("column with Reset", columnWithReset),
             ("column with a symbol", columnWithSymbol), ("column with a menu", columnWithMenu)]
        }
    }

    /// Which arrangement a toolbar of `fitted` size is: the first, in the
    /// toolbar's order, that it matches in width and height. Nil for a
    /// toolbar that is none of them, which is what a squeezed one is.
    private func arrangement(of fitted: CGSize, _ size: DynamicTypeSize) -> String? {
        arrangements(size).inOrder.first {
            abs($0.size.width - fitted.width) <= 6 && abs($0.size.height - fitted.height) <= 6
        }?.name
    }

    /// Whether Undo and Redo are in the menu in a toolbar of `fitted` size:
    /// it is the last column, and narrower than the column that shows them.
    private func arrowsAreInTheMenu(_ fitted: CGSize, _ size: DynamicTypeSize) -> Bool {
        let expected = arrangements(size)
        return lines(fitted.height, size) == 3 && fitted.width < expected.columnWithSymbol.width - 3
    }

    private func arrangements(_ size: DynamicTypeSize) -> Arrangements {
        let (widths, lineHeight) = words(size)
        let undo = symbol(TouchLayoutEditorToolbar.undoSymbol, size)
        let redo = symbol(TouchLayoutEditorToolbar.redoSymbol, size)
        let more = symbol(TouchLayoutEditorToolbar.moreSymbol, size)
        let spacing = TouchLayoutEditorToolbar.rowSpacing
        let sides = TouchLayoutEditorToolbar.horizontalPadding * 2
        let ends = TouchLayoutEditorToolbar.verticalPadding * 2
        let gap = TouchLayoutEditorToolbar.columnSpacing
        let threeWords = widths.reduce(0, +) + spacing * 2
        return Arrangements(
            lineHeight: lineHeight,
            row: CGSize(width: threeWords + undo.width + redo.width + spacing * 2 + sides,
                        height: max(lineHeight, undo.height, redo.height) + ends),
            twoRows: CGSize(width: threeWords + sides,
                            height: lineHeight + max(undo.height, redo.height) + gap + ends),
            columnWithReset: CGSize(
                width: max(widths.max() ?? 0, undo.width + redo.width + widths[1] + spacing * 2) + sides,
                height: lineHeight * 2 + max(lineHeight, undo.height, redo.height) + gap * 2 + ends),
            columnWithSymbol: CGSize(
                width: max(widths.max() ?? 0, undo.width + redo.width + more.width + spacing * 2) + sides,
                height: lineHeight * 2 + max(lineHeight, undo.height, redo.height, more.height) + gap * 2 + ends),
            columnWithMenu: CGSize(width: max(widths.max() ?? 0, more.width) + sides,
                                   height: lineHeight * 2 + max(lineHeight, more.height) + gap * 2 + ends))
    }

    /// Which of the three a toolbar `height` tall is, by how many lines
    /// that is: 1, 2 or 3.
    private func lines(_ height: CGFloat, _ size: DynamicTypeSize) -> Int {
        let expected = arrangements(size)
        if height < (expected.row.height + expected.twoRows.height) / 2 { return 1 }
        if height < (expected.twoRows.height + expected.columnWithMenu.height) / 2 { return 2 }
        return 3
    }

    /// The width each word needs on one line at `size`, and the line's height.
    private func words(_ size: DynamicTypeSize) -> (widths: [CGFloat], lineHeight: CGFloat) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let semibold = UIFont.systemFont(ofSize: body.pointSize, weight: .semibold)
        func width(_ word: String, _ font: UIFont) -> CGFloat {
            ceil((word as NSString).size(withAttributes: [.font: font]).width)
        }
        return ([width("Cancel", body), width("Reset", body), width("Done", semibold)],
                body.lineHeight)
    }

    /// The test's own foundation: the environment's text size reaches the
    /// hosted toolbar. If it did not, every size below would measure the
    /// same toolbar and prove nothing.
    func testTheHostedToolbarFollowsTheTextSizeItIsGiven() {
        let small = fittedSize(.large, offered: 2000)
        let huge = fittedSize(.accessibility5, offered: 2000)
        XCTAssertGreaterThan(huge.width, small.width * 1.5)
        XCTAssertGreaterThan(huge.height, small.height * 1.5)
    }

    /// The property the issue asks for: at every text size, in the band a
    /// closed Duo leaves between MAP and MENU, no word is broken and the
    /// toolbar stays inside the band.
    func testNoWordIsBrokenAtAnyTextSizeOnAClosedDuo() {
        for safeArea in Self.closedDuoSafeAreas {
            let band = TouchLayoutEditorToolbar.availableWidth(in: safeArea)
            for size in DynamicTypeSize.allCases {
                let fitted = fittedSize(size, offered: band)
                let (widths, lineHeight) = words(size)
                let expected = arrangements(size)
                let context = "\(size) in \(band) pt: toolbar \(fitted), words \(widths), line \(lineHeight), "
                    + "arrangements \(expected)"

                XCTAssertLessThanOrEqual(fitted.width, band + 0.5,
                                         "the toolbar is wider than the band between MAP and MENU: \(context)")

                switch lines(fitted.height, size) {
                case 1:
                    // One line tall: a row, and as wide as three whole
                    // words and two arrows.
                    XCTAssertEqual(fitted.width, expected.row.width, accuracy: 6,
                                   "a row of other than whole words: \(context)")
                    XCTAssertEqual(fitted.height, expected.row.height, accuracy: 6,
                                   "a row of other than one line: \(context)")
                    XCTAssertLessThan(fitted.height, lineHeight * 1.5 + TouchLayoutEditorToolbar.verticalPadding * 2,
                                      "a row taller than a line: \(context)")
                case 2:
                    // Two lines: the three whole words in a row, and the
                    // arrows under them.
                    XCTAssertEqual(fitted.width, expected.twoRows.width, accuracy: 6,
                                   "two lines tall, and not a row of three whole words: \(context)")
                    XCTAssertEqual(fitted.height, expected.twoRows.height, accuracy: 6,
                                   "two rows of other than two lines: \(context)")
                default:
                    // Taller: it must be a column, three lines tall and as
                    // wide as its widest line of whole words and symbols.
                    // A squeezed row is wider than that and its words are
                    // in pieces.
                    let columns = [expected.columnWithReset, expected.columnWithSymbol, expected.columnWithMenu]
                    XCTAssertTrue(columns.contains { abs($0.width - fitted.width) <= 4 },
                                  "taller than two lines, and not a column of whole words: \(context)")
                    XCTAssertEqual(fitted.height, expected.columnWithMenu.height, accuracy: 6,
                                   "a column of other than three lines: \(context)")
                }

                // And it is the first arrangement that fits: nothing the
                // band has room for was passed over. An arrangement within
                // 3 pt of the band is left to the layout to judge.
                let name = arrangement(of: fitted, size)
                XCTAssertNotNil(name, "none of the five arrangements: \(context)")
                for earlier in expected.inOrder {
                    if earlier.name == name { break }
                    XCTAssertGreaterThan(earlier.size.width, band - 3,
                                         "the \(earlier.name) fits and \(name ?? "nothing") was drawn: \(context)")
                }
            }
        }
    }

    /// Every arrangement is really used on a closed Duo: a row at the
    /// default size, where nothing was wrong and nothing should move, the
    /// column at the largest accessibility size, where no row fits, and
    /// two rows at the largest ordinary size between them. Without this
    /// the test above could pass on a toolbar that is always a column.
    func testADefaultSizeRowAndALargestSizeColumn() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: Self.closedDuoSafeAreas[0])
        let chrome = TouchLayoutEditorToolbar.verticalPadding * 2
        XCTAssertLessThan(fittedSize(.large, offered: band).height,
                          words(.large).lineHeight * 1.5 + chrome)
        XCTAssertGreaterThan(fittedSize(.accessibility5, offered: band).height,
                             words(.accessibility5).lineHeight * 2.5 + chrome)
        XCTAssertEqual(lines(fittedSize(.large, offered: band).height, .large), 1)
        XCTAssertEqual(lines(fittedSize(.xxxLarge, offered: band).height, .xxxLarge), 2)
        XCTAssertEqual(lines(fittedSize(.accessibility5, offered: band).height, .accessibility5), 3)
    }

    /// The row of five is what an ordinary phone held upright shows at the
    /// default text size, not only a Duo: 402 pt wide less nothing.
    func testAnUprightPhoneHasTheRowAtTheDefaultTextSize() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: CGSize(width: 402, height: 778))
        let fitted = fittedSize(.large, offered: band)
        XCTAssertEqual(lines(fitted.height, .large), 1, "\(fitted) in \(band)")
        XCTAssertEqual(fitted.width, arrangements(.large).row.width, accuracy: 6)
    }

    /// No column is taller than the column of three words was before Undo,
    /// by more than a symbol is taller than a word: the chrome has no
    /// height to give it at the largest text size
    /// (`testTheChromeNeverCoversAButtonAtItsDefaultPlace`). A fourth line
    /// would be about a line more.
    func testEveryColumnIsThreeLinesAtEveryTextSize() {
        var widthsSeen = Set<Int>()
        for size in DynamicTypeSize.allCases {
            let lineHeight = words(size).lineHeight
            let threeWords = lineHeight * 3 + TouchLayoutEditorToolbar.columnSpacing * 2
                + TouchLayoutEditorToolbar.verticalPadding * 2
            let expected = arrangements(size)
            // Offered each column's own width, and the least there is.
            for offered in [expected.columnWithReset.width + 1, expected.columnWithSymbol.width + 1,
                            TouchLayoutEditorToolbar.minimumWidth] {
                let fitted = fittedSize(size, offered: offered)
                guard lines(fitted.height, size) == 3 else { continue }
                widthsSeen.insert(Int(fitted.width))
                XCTAssertLessThan(fitted.height, threeWords + lineHeight * 0.25, "\(size), \(offered): \(fitted)")
            }
        }
        XCTAssertGreaterThan(widthsSeen.count, 12, "the loop above did not look at more than one column")
    }

    /// Where Undo and Redo are buttons and where they are in the menu
    /// (review of #684). They are in the menu only where the two arrows and
    /// a symbol are wider than the band between MAP and MENU, and in the
    /// windows the editor is shown in that is one place at most: the
    /// largest text size on a 360 pt phone held upright. Everywhere else,
    /// at every text size, they are drawn.
    func testUndoAndRedoAreInTheMenuOnlyWhereTheArrowsDoNotFitTheBand() {
        var inTheMenu: [String] = []
        for window in Self.windows {
            let band = TouchLayoutEditorToolbar.availableWidth(in: window.safeArea)
            for size in DynamicTypeSize.allCases {
                let fitted = fittedSize(size, offered: band)
                let needed = arrangements(size).columnWithSymbol.width
                let context = "\(window.name), \(size): toolbar \(fitted) in \(band), the arrows need \(needed)"
                if arrowsAreInTheMenu(fitted, size) {
                    inTheMenu.append("\(window.name), \(size)")
                    XCTAssertGreaterThan(needed, band - 3, "the arrows fit and are in the menu: \(context)")
                } else {
                    XCTAssertLessThan(needed, band + 3, "the arrows are drawn where they do not fit: \(context)")
                }
            }
        }
        // That one place is a matter of a point (the arrows need about
        // 243 pt of a 242 pt band), and the symbols are not drawn the same
        // width on every device these tests run on: on an iPad they fit
        // and nothing is in the menu at all. So the list is that case or
        // nothing, and never anything else.
        XCTAssertTrue(inTheMenu.allSatisfy { $0 == "iPhone 13 mini upright, accessibility5" },
                      "Undo and Redo are in the menu in \(inTheMenu)")
    }

    /// The menu is still what a window narrower than any phone's gets, at
    /// the size where nothing else fits it.
    func testTheNarrowestWindowHasTheMenuAtTheLargestTextSize() {
        let fitted = fittedSize(.accessibility5, offered: TouchLayoutEditorToolbar.minimumWidth)
        XCTAssertTrue(arrowsAreInTheMenu(fitted, .accessibility5), "\(fitted)")
        XCTAssertEqual(arrangement(of: fitted, .accessibility5), "column with a menu")
    }

    /// An upright phone above the ordinary sizes: the word Reset beside
    /// the arrows while it fits, and its symbol after that.
    func testAnUprightPhoneKeepsTheArrowsAtEveryAccessibilitySize() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: CGSize(width: 402, height: 778))
        var drawn: [String] = []
        for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3,
                     .accessibility4, .accessibility5] {
            let fitted = fittedSize(size, offered: band)
            XCTAssertFalse(arrowsAreInTheMenu(fitted, size), "\(size): \(fitted) in \(band)")
            drawn.append(arrangement(of: fitted, size) ?? "none")
        }
        XCTAssertTrue(drawn.contains("column with Reset"), "\(drawn)")
        XCTAssertEqual(drawn.last, "column with a symbol", "\(drawn)")
    }

    /// Where there is room for the row it is used, whatever the text size:
    /// an open Duo held upright (951x669) has a band wider than the five
    /// at the largest accessibility size.
    func testAWideWindowKeepsTheRowAtTheLargestTextSize() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: CGSize(width: 867, height: 669))
        let fitted = fittedSize(.accessibility5, offered: band)
        XCTAssertLessThan(fitted.height, words(.accessibility5).lineHeight * 1.5
                          + TouchLayoutEditorToolbar.verticalPadding * 2)
        XCTAssertLessThanOrEqual(fitted.width, band + 0.5)
        XCTAssertEqual(fitted.width, arrangements(.accessibility5).row.width, accuracy: 6,
                       "the row at the largest text size is not all five")
    }

    /// The width the toolbar is offered is the band between MAP and MENU as
    /// the overlay lays them out, less the clearance on each side, in the
    /// window the suite is really running in. So on each CI destination
    /// (phone, iPad, closed Duo) the toolbar is clear of both buttons with
    /// the safe area the system reports, not one typed into a fixture.
    func testTheOfferedWidthIsInsideTheLiveWindowsBand() throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = try XCTUnwrap(scenes.flatMap(\.windows).first(where: \.isKeyWindow)
                                   ?? scenes.flatMap(\.windows).first, "no window to measure")
        let usable = window.bounds.inset(by: window.safeAreaInsets)
        let layout = TouchOverlayLayout(bounds: window.bounds, safeAreaInsets: window.safeAreaInsets,
                                        hudReserve: 0)
        let offered = TouchLayoutEditorToolbar.availableWidth(in: usable.size)
        // The toolbar is centred in the safe area.
        let toolbar = CGRect(x: usable.midX - offered / 2, y: usable.minY, width: offered, height: 1)
        let context = "window \(window.bounds), insets \(window.safeAreaInsets), offered \(offered)"
        XCTAssertGreaterThanOrEqual(toolbar.minX - layout.defaultFrame(for: .automap).maxX,
                                    TouchLayoutEditorToolbar.clearance - 0.01, "too close to MAP: \(context)")
        XCTAssertGreaterThanOrEqual(layout.defaultFrame(for: .menu).minX - toolbar.maxX,
                                    TouchLayoutEditorToolbar.clearance - 0.01, "too close to MENU: \(context)")
    }

    // MARK: The size control (issue #647)

    private func fittedSizeControl(_ size: DynamicTypeSize, offered width: CGFloat,
                                   selection: TouchOverlayControl?) -> CGSize {
        let control = TouchLayoutEditorSizeControl(
            overrides: .constant(.none), selection: .constant(selection),
            layout: TouchLayoutEditorChrome.layout(in: CGSize(width: width, height: 678)))
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: control)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    /// The size control stays inside the band between MAP and MENU at every
    /// text size, on the narrowest window the editor is shown in, for the
    /// control with the longest name and with none selected. Its label
    /// wraps between words to do it.
    func testTheSizeControlFitsTheBandAtEveryTextSize() {
        for safeArea in Self.closedDuoSafeAreas {
            let band = TouchLayoutEditorToolbar.availableWidth(in: safeArea)
            for size in DynamicTypeSize.allCases {
                for selection in [TouchOverlayControl?.none, .weaponPrev, .fire] {
                    let fitted = fittedSizeControl(size, offered: band, selection: selection)
                    XCTAssertLessThanOrEqual(fitted.width, band + 0.5,
                                             "\(size), \(String(describing: selection)): \(fitted) in \(band)")
                    XCTAssertLessThan(fitted.height, safeArea.height / 2,
                                      "the size control takes half the screen: \(size), \(fitted)")
                }
            }
        }
    }

    /// The slider is there only once a button is selected, and then the
    /// control is taller by it.
    func testTheSliderAppearsWithASelection() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: Self.closedDuoSafeAreas[0])
        let without = fittedSizeControl(.large, offered: band, selection: nil)
        let with = fittedSizeControl(.large, offered: band, selection: .fire)
        XCTAssertGreaterThan(with.height, without.height + 20)
    }

    /// What the label says: the button's name in words (a glyph such as ◀
    /// is no name to read out) and its size against its default.
    func testTheSizeLabelNamesTheButtonAndItsSize() {
        var overrides = TouchOverlayLayoutOverrides.none
        func title(_ control: TouchOverlayControl?, in safeArea: CGSize = CGSize(width: 874, height: 402)) -> String {
            TouchLayoutEditorSizeControl.title(
                for: control, in: TouchLayoutEditorChrome.layout(in: safeArea, overrides: overrides))
        }
        XCTAssertEqual(title(nil), "Button Size")
        XCTAssertEqual(title(.fire), "Fire size: 100%")
        overrides.setDiameter(126, for: .fire)
        XCTAssertEqual(title(.fire), "Fire size: 150%")
        XCTAssertEqual(title(.weaponPrev), "Previous weapon size: 100%")

        // The label is the size drawn, not the number stored (review of
        // #648). On a phone the scale is under 1 and the previous-weapon
        // button is drawn under 44 pt untouched, so a stored 44 draws its
        // default and reads 100%, where it used to read 92% over a button
        // that had grown; FIRE stops at the 50 that draws 44 pt and reads
        // that, not the 44 stored.
        let phone = CGSize(width: 402, height: 778)
        overrides.setDiameter(44, for: .weaponPrev)
        overrides.setDiameter(44, for: .fire)
        XCTAssertEqual(title(.weaponPrev, in: phone), "Previous weapon size: 100%")
        XCTAssertEqual(title(.fire, in: phone), "Fire size: 60%")
        XCTAssertEqual(title(.weaponPrev), "Previous weapon size: 92%", "at the reference scale 44 is 44")
        for control in TouchOverlayControl.allCases {
            XCTAssertNotNil(TouchLayoutEditorCanvas.names[control], "\(control.rawValue) has no name")
        }
    }

    /// Every control's default is inside the slider's range, so opening the
    /// slider on an untouched button never moves it.
    func testEveryDefaultSizeIsInsideTheRange() {
        for control in TouchOverlayControl.allCases {
            XCTAssertTrue(TouchOverlayLayoutOverrides.diameterRange.contains(control.baseDiameter),
                          control.rawValue)
        }
    }

    // MARK: The chrome as the editor composes it (review of #648)

    /// Safe areas the editor is shown in, with the insets taken off them:
    /// the phones upright and sideways (the 360 pt mini is the narrowest
    /// the target admits), a closed and an open iPhone Duo, and an iPad.
    private static let windows: [(name: String, safeArea: CGSize, insets: UIEdgeInsets)] = [
        ("iPhone 18 Pro upright", CGSize(width: 402, height: 778),
         UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
        ("iPhone 18 Pro sideways", CGSize(width: 750, height: 381),
         UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        ("iPhone 13 mini upright", CGSize(width: 360, height: 696),
         UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0)),
        ("iPhone 13 mini sideways", CGSize(width: 680, height: 339),
         UIEdgeInsets(top: 0, left: 50, bottom: 21, right: 50)),
        ("closed Duo upright", CGSize(width: 382, height: 678), .zero),
        ("open Duo upright", CGSize(width: 867, height: 669), .zero),
        ("iPad Pro 13 upright", CGSize(width: 1032, height: 1316),
         UIEdgeInsets(top: 32, left: 0, bottom: 28, right: 0)),
        ("iPad Pro 13 sideways", CGSize(width: 1376, height: 972),
         UIEdgeInsets(top: 32, left: 0, bottom: 28, right: 0)),
    ]

    /// The shape of the window one of `windows` is, by its safe area: the
    /// shape is the whole window's, insets included (issue #677).
    private func shape(of safeArea: CGSize) -> TouchLayoutShape {
        let insets = Self.windows.first { $0.safeArea == safeArea }?.insets ?? .zero
        return TouchLayoutShape(windowSize: CGSize(width: safeArea.width + insets.left + insets.right,
                                                   height: safeArea.height + insets.top + insets.bottom))
    }

    /// The chrome's rect in the safe area's coordinates, as the editor
    /// places it: top centre, under its padding, at the size it takes when
    /// offered the safe area.
    private func chromeRect(_ size: DynamicTypeSize, in safeArea: CGSize, insets: UIEdgeInsets,
                            selection: TouchOverlayControl?) -> CGRect {
        let draft = TouchLayoutEditorDraft()
        draft.selection = selection
        draft.shape = shape(of: safeArea)
        let chrome = TouchLayoutEditorChrome(
            safeAreaSize: safeArea, safeAreaInsets: insets, draft: draft, cancel: {}, done: {})
            .environment(\.dynamicTypeSize, size)
        let fitted = UIHostingController(rootView: chrome).sizeThatFits(in: safeArea)
        return CGRect(x: (safeArea.width - fitted.width) / 2, y: TouchLayoutEditorChrome.topPadding,
                      width: fitted.width, height: fitted.height)
    }

    /// What is under the toolbar in a chrome of `chrome` size, worked out
    /// from how tall it is: the size control alone, the label over it, or
    /// the hint between the two as well.
    private enum Column: Equatable { case sizeControl, label, labelAndHint }

    private func column(of chrome: CGRect, _ size: DynamicTypeSize, in safeArea: CGSize,
                        selection: TouchOverlayControl?) -> Column {
        let band = TouchLayoutEditorToolbar.availableWidth(in: safeArea)
        let bare = fittedSize(size, offered: band).height + TouchLayoutEditorChrome.spacing
            + fittedSizeControl(size, offered: min(band, TouchLayoutEditorSizeControl.maximumWidth),
                                selection: selection).height
        let label = fittedLabel(size, shape(of: safeArea), offered: band).height
        if chrome.height <= bare + 2 { return .sizeControl }
        if chrome.height <= bare + TouchLayoutEditorChrome.spacing + label + 2 { return .label }
        return .labelAndHint
    }

    /// The chrome as the two rects it is drawn in, each centred: the
    /// toolbar on top at its own size, and the column under it. One box
    /// round both would be wrong sideways at the largest text sizes, where
    /// the toolbar is a row hundreds of points wide a long way above USE
    /// and the column under it does not reach USE's column.
    ///
    /// The column is as wide as the widest thing in it: the size control,
    /// the label when it is there (issue #677), and the hint, which is
    /// taken to be as wide as it may be.
    private func chromeParts(_ chrome: CGRect, _ size: DynamicTypeSize, in safeArea: CGSize,
                             selection: TouchOverlayControl?) -> [CGRect] {
        let band = TouchLayoutEditorToolbar.availableWidth(in: safeArea)
        let toolbar = fittedSize(size, offered: band)
        let control = fittedSizeControl(size, offered: min(band, TouchLayoutEditorSizeControl.maximumWidth),
                                        selection: selection)
        let label = fittedLabel(size, shape(of: safeArea), offered: band)
        let lowerWidth: CGFloat
        switch column(of: chrome, size, in: safeArea, selection: selection) {
        case .sizeControl: lowerWidth = control.width
        case .label: lowerWidth = max(control.width, label.width)
        case .labelAndHint:
            lowerWidth = max(control.width, label.width, min(band, TouchLayoutEditorSizeControl.maximumWidth))
        }
        return [
            CGRect(x: chrome.midX - toolbar.width / 2, y: chrome.minY,
                   width: toolbar.width, height: toolbar.height),
            CGRect(x: chrome.midX - lowerWidth / 2, y: chrome.minY + toolbar.height,
                   width: lowerWidth, height: chrome.height - toolbar.height),
        ]
    }

    /// The toolbar, the label, the hint and the size control together never
    /// cover a button at its default place: at every text size, in every window,
    /// with nothing selected and with the slider up. At the largest
    /// accessibility size on a phone held upright the hint wraps to six
    /// lines, and with it the size control used to sit on USE and the
    /// previous-weapon button and take their touches.
    func testTheChromeNeverCoversAButtonAtItsDefaultPlace() {
        for window in Self.windows {
            let buttons = TouchLayoutEditorChrome.defaultFrames(in: window.safeArea, insets: window.insets)
            for size in DynamicTypeSize.allCases {
                for selection in [TouchOverlayControl?.none, .fire, .weaponPrev] {
                    let chrome = chromeRect(size, in: window.safeArea, insets: window.insets, selection: selection)
                    let parts = chromeParts(chrome, size, in: window.safeArea, selection: selection)
                    for (control, button) in zip(TouchOverlayControl.allCases, buttons) {
                        for part in parts {
                            XCTAssertFalse(part.intersects(button),
                                           "\(window.name), \(size), \(String(describing: selection)): "
                                           + "chrome \(chrome), part \(part) covers \(control.rawValue) at \(button)")
                        }
                    }
                    XCTAssertGreaterThanOrEqual(chrome.minX, -0.5, "\(window.name), \(size): \(chrome)")

                    // And nothing in it is squeezed to do that. The chrome
                    // is at least as tall as its toolbar and its size
                    // control are when each is given all the height it
                    // wants; a label cut to one line ("Fire size: 10…")
                    // makes it shorter. That happened sideways on a phone
                    // at the largest text size, where the limit was taken
                    // from a weapon button the chrome is nowhere near, and
                    // a test of the limit alone passed.
                    let band = TouchLayoutEditorToolbar.availableWidth(in: window.safeArea)
                    let whole = fittedSize(size, offered: band).height + TouchLayoutEditorChrome.spacing
                        + fittedSizeControl(size, offered: min(band, TouchLayoutEditorSizeControl.maximumWidth),
                                            selection: selection).height
                    XCTAssertGreaterThanOrEqual(chrome.height, whole - 1,
                                                "\(window.name), \(size), \(String(describing: selection)): "
                                                + "the chrome is \(chrome.height) pt tall and its parts need \(whole)")
                }
            }
        }
    }

    /// The hint is there where there is room for it, and it is what goes
    /// where there is not: on the upright phone it is shown at the default
    /// text size and left out at the largest. Without the first half the
    /// test above would pass on a chrome that never shows the hint.
    func testTheHintIsShownWhereItFitsAndLeftOutWhereItDoesNot() {
        let phone = Self.windows[0]
        func height(_ size: DynamicTypeSize, _ selection: TouchOverlayControl?) -> CGFloat {
            chromeRect(size, in: phone.safeArea, insets: phone.insets, selection: selection).height
        }
        let band = TouchLayoutEditorToolbar.availableWidth(in: phone.safeArea)
        func parts(_ size: DynamicTypeSize) -> CGFloat {
            fittedSize(size, offered: band).height + TouchLayoutEditorChrome.spacing
                + fittedSizeControl(size, offered: band, selection: nil).height
        }
        // The label is under the toolbar at both sizes (issue #677); the
        // hint is what the default size has besides.
        func label(_ size: DynamicTypeSize) -> CGFloat {
            TouchLayoutEditorChrome.spacing + fittedLabel(size, .upright, offered: band).height
        }
        XCTAssertGreaterThan(height(.large, nil), parts(.large) + label(.large) + 10,
                             "no hint at the default text size")
        XCTAssertEqual(height(.accessibility5, nil), parts(.accessibility5) + label(.accessibility5), accuracy: 2,
                       "the hint was kept at the largest text size, where it does not fit")
        let chrome = chromeRect(.accessibility5, in: phone.safeArea, insets: phone.insets, selection: nil)
        XCTAssertLessThanOrEqual(chrome.height, TouchLayoutEditorChrome.availableHeight(
            in: phone.safeArea, insets: phone.insets, width: chrome.width) + 0.5)
    }

    /// The limit is taken from the buttons under the chrome's own width.
    /// Sideways on a phone the previous-weapon button is inside the band
    /// between MAP and MENU and well outside a chrome 320 pt wide, so it
    /// limits the first and not the second; upright it is under both.
    func testTheHeightLimitCountsOnlyButtonsUnderTheChrome() {
        let sideways = Self.windows[1], upright = Self.windows[0]
        let band = TouchLayoutEditorToolbar.availableWidth(in: sideways.safeArea)
        let underBand = TouchLayoutEditorChrome.availableHeight(
            in: sideways.safeArea, insets: sideways.insets, width: band)
        let underChrome = TouchLayoutEditorChrome.availableHeight(
            in: sideways.safeArea, insets: sideways.insets, width: TouchLayoutEditorSizeControl.maximumWidth)
        XCTAssertLessThan(underBand, 200, "the premise: a button under the band limits it")
        XCTAssertEqual(underChrome, sideways.safeArea.height - TouchLayoutEditorToolbar.clearance
                       - TouchLayoutEditorChrome.topPadding, accuracy: 0.001,
                       "nothing stands under the middle 320 pt, and the limit is not the window's")
        XCTAssertLessThan(TouchLayoutEditorChrome.availableHeight(
            in: upright.safeArea, insets: upright.insets, width: 200), upright.safeArea.height - 100)
    }

    /// The reported screen itself: sideways at the largest text size with a
    /// button selected, the size control inside the chrome is as tall as it
    /// is on its own with its label wrapped whole.
    func testTheSizeLabelIsWholeSidewaysAtTheLargestTextSize() {
        let sideways = Self.windows[1]
        let band = TouchLayoutEditorToolbar.availableWidth(in: sideways.safeArea)
        for selection in [TouchOverlayControl.fire, .weaponPrev] {
            let chrome = chromeRect(.accessibility5, in: sideways.safeArea, insets: sideways.insets,
                                    selection: selection)
            let toolbar = fittedSize(.accessibility5, offered: band).height
            let control = fittedSizeControl(.accessibility5, offered: TouchLayoutEditorSizeControl.maximumWidth,
                                            selection: selection).height
            // The label's line is over it (issue #677), and takes nothing
            // from it.
            let label = fittedLabel(.accessibility5, .sideways, offered: band).height
            XCTAssertEqual(chrome.height, toolbar + TouchLayoutEditorChrome.spacing + label
                           + TouchLayoutEditorChrome.spacing + control, accuracy: 1,
                           "\(selection.rawValue)")
            // Two lines of the label at least: one line is the cut one.
            let line = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: UITraitCollection(
                preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)).lineHeight
            XCTAssertGreaterThan(control, line * 2 + TouchLayoutEditorToolbar.verticalPadding * 2,
                                 "the label is on one line, so it cannot be whole at this size")
        }
    }

    /// The chrome's own layout is the canvas's: the same frames for the
    /// same window, moved to the safe area's origin.
    func testTheChromeMeasuresAgainstTheCanvasLayout() {
        for window in Self.windows {
            let bounds = CGRect(x: 0, y: 0,
                                width: window.safeArea.width + window.insets.left + window.insets.right,
                                height: window.safeArea.height + window.insets.top + window.insets.bottom)
            let canvas = TouchLayoutEditorCanvas(overrides: .none)
            canvas.frame = bounds
            let expected = TouchOverlayLayout(bounds: bounds, safeAreaInsets: window.insets, hudReserve: 0,
                                              pictureRect: TouchOverlayLayout.predictedPictureRect(in: bounds))
            let frames = TouchLayoutEditorChrome.defaultFrames(in: window.safeArea, insets: window.insets)
            for (control, frame) in zip(TouchOverlayControl.allCases, frames) {
                XCTAssertEqual(frame, expected.defaultFrame(for: control)
                    .offsetBy(dx: -window.insets.left, dy: -window.insets.top), "\(window.name) \(control.rawValue)")
            }
        }
    }

    // MARK: The label naming the layout on screen (issue #677)

    private func fittedLabel(_ size: DynamicTypeSize, _ shape: TouchLayoutShape, offered width: CGFloat) -> CGSize {
        let label = TouchLayoutEditorShapeLabel(shape: shape, targets: TouchLayoutShape.allCases.filter { $0 != shape })
            .environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: label)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    /// What the label's three forms come to at `size`, from their parts:
    /// the two words and the menu's mark, the name and the mark, the name.
    private func labelForms(_ size: DynamicTypeSize, _ shape: TouchLayoutShape)
        -> (forms: [(name: String, width: CGFloat)], lineHeight: CGFloat) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let font = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits)
        func width(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        let mark = Image(systemName: TouchLayoutEditorShapeLabel.markSymbol).imageScale(.small).font(.footnote)
            .environment(\.dynamicTypeSize, size)
        let markWidth = UIHostingController(rootView: mark)
            .sizeThatFits(in: CGSize(width: CGFloat(2000), height: CGFloat(2000))).width
            + TouchLayoutEditorShapeLabel.markSpacing
        let sides = TouchLayoutEditorToolbar.horizontalPadding * 2
        return ([("two words", width(TouchLayoutEditorShapeLabel.title(for: shape)) + markWidth + sides),
                 ("the name", width(shape.name) + markWidth + sides),
                 ("the name alone", width(shape.name) + sides)], font.lineHeight)
    }

    /// The label says which layout is on screen in the words the issue
    /// gives, and its menu's items are named for where the copy goes.
    func testTheLabelNamesTheLayoutAndItsCopies() {
        XCTAssertEqual(TouchLayoutEditorShapeLabel.title(for: .upright), "Upright layout")
        XCTAssertEqual(TouchLayoutEditorShapeLabel.title(for: .sideways), "Sideways layout")
        XCTAssertEqual(TouchLayoutEditorShapeLabel.title(for: .tabletop), "Tabletop layout")
        XCTAssertEqual(TouchLayoutShape.allCases.map(TouchLayoutEditorShapeLabel.copyTitle(to:)),
                       ["Copy to Upright", "Copy to Sideways", "Copy to Tabletop"])
        XCTAssertEqual(TouchLayoutShape.allCases.map(TouchLayoutEditorShapeLabel.copyIdentifier(to:)),
                       ["layoutEditorCopyTo.upright", "layoutEditorCopyTo.sideways", "layoutEditorCopyTo.tabletop"])
    }

    /// Rule 11, the label alone: in every window at every text size it is
    /// one line inside the band between MAP and MENU, it is one of its
    /// three forms whole, and it is the first of them that fits. A label
    /// merely squeezed would break "layout" across lines, as the toolbar's
    /// words once were.
    func testTheLabelIsOneLineOfWholeWordsInTheBandAtEveryTextSize() {
        var formsSeen = Set<String>()
        for window in Self.windows {
            let band = TouchLayoutEditorToolbar.availableWidth(in: window.safeArea)
            let shape = shape(of: window.safeArea)
            for size in DynamicTypeSize.allCases {
                let fitted = fittedLabel(size, shape, offered: band)
                let (forms, lineHeight) = labelForms(size, shape)
                let context = "\(window.name), \(size): label \(fitted) in \(band), forms \(forms)"
                XCTAssertLessThanOrEqual(fitted.width, band + 0.5, "the label is wider than the band: \(context)")
                XCTAssertLessThan(fitted.height, lineHeight * 1.5 + TouchLayoutEditorShapeLabel.verticalPadding * 2,
                                  "the label is more than one line: \(context)")
                let form = forms.first { abs($0.width - fitted.width) <= 4 }
                XCTAssertNotNil(form, "none of the label's three forms: \(context)")
                guard let form else { continue }
                formsSeen.insert(form.name)
                for earlier in forms {
                    if earlier.name == form.name { break }
                    XCTAssertGreaterThan(earlier.width, band - 3,
                                         "\(earlier.name) fits and \(form.name) was drawn: \(context)")
                }
            }
        }
        XCTAssertTrue(formsSeen.contains("two words"), "\(formsSeen)")
        XCTAssertGreaterThan(formsSeen.count, 1, "the label never had to shrink, so shrinking was not tested")
    }

    /// At the default text size the label is the two words, in every
    /// window: nothing is shortened where nobody has changed anything.
    func testTheLabelIsBothWordsAtTheDefaultTextSize() {
        for window in Self.windows {
            let band = TouchLayoutEditorToolbar.availableWidth(in: window.safeArea)
            let shape = shape(of: window.safeArea)
            XCTAssertEqual(fittedLabel(.large, shape, offered: band).width,
                           labelForms(.large, shape).forms[0].width, accuracy: 4, window.name)
        }
    }

    /// Where the label is shown and where it gives way. It is under the
    /// toolbar in every window at every text size with no button selected,
    /// and with one selected everywhere except where the toolbar and the
    /// size control alone are all the room above the buttons holds: a
    /// phone at the largest text size. There it is left out, and only
    /// there. The first half is what makes
    /// `testTheChromeNeverCoversAButtonAtItsDefaultPlace` a test of a
    /// chrome with the label in it.
    func testTheLabelIsLeftOutOnlyWhereThereIsNoRoomForIt() {
        var leftOut: [String] = []
        for window in Self.windows {
            let band = TouchLayoutEditorToolbar.availableWidth(in: window.safeArea)
            let shape = shape(of: window.safeArea)
            for size in DynamicTypeSize.allCases {
                for selection in [TouchOverlayControl?.none, .fire, .weaponPrev] {
                    let chrome = chromeRect(size, in: window.safeArea, insets: window.insets, selection: selection)
                    let context = "\(window.name), \(size), \(String(describing: selection)): chrome \(chrome)"
                    guard column(of: chrome, size, in: window.safeArea, selection: selection) == .sizeControl
                    else { continue }
                    leftOut.append("\(window.name), \(size), \(selection?.rawValue ?? "nothing")")

                    // It does not fit: the toolbar, the label and the size
                    // control are taller than the room above the buttons
                    // under the wider of the label and the size control.
                    let control = fittedSizeControl(
                        size, offered: min(band, TouchLayoutEditorSizeControl.maximumWidth), selection: selection)
                    let label = fittedLabel(size, shape, offered: band)
                    let needed = fittedSize(size, offered: band).height + label.height + control.height
                        + TouchLayoutEditorChrome.spacing * 2
                    let room = TouchLayoutEditorChrome.availableHeight(
                        in: window.safeArea, insets: window.insets, width: max(label.width, control.width))
                    XCTAssertGreaterThan(needed, room - 1, "the label fits and was left out: \(context)")
                    XCTAssertNotNil(selection, "the label is left out with no button selected: \(context)")
                    XCTAssertTrue(size == .accessibility5
                                  && min(window.safeArea.width, window.safeArea.height) < 500,
                                  "the label is left out somewhere other than a phone at the "
                                  + "largest text size: \(context)")
                }
            }
        }
        // The case the toolbar's own learning measured: 11 pt to spare
        // under the size control, with the previous-weapon button selected.
        XCTAssertTrue(leftOut.contains("closed Duo upright, accessibility5, weaponPrevButton"), "\(leftOut)")
        // Measured on an iPhone 18 Pro simulator: that case, the same on a
        // 360 pt phone, and a 360 pt phone sideways with either button
        // selected, where the toolbar and the size control alone are
        // already taller than the window.
        XCTAssertLessThanOrEqual(leftOut.count, 4, "the label is left out in \(leftOut)")
    }
}
