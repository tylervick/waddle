import XCTest
@testable import Waddle

/// What the detail page's art is laid out against: the width its `Form` row
/// offers and the height visible without scrolling. Written the same way as
/// `ShelfHeroLayoutTests` -- over supplied bounds, tolerating a few points
/// either way rather than pinning a rendered result, because what matters is
/// the relationship between the art and the controls under it.
private struct Sheet {
    let contentWidth: CGFloat
    let height: CGFloat

    /// Natural full-width height of the art here: TITLEPIC's own landscape
    /// shape, which is what it gets wherever it fits.
    var naturalArtHeight: CGFloat { contentWidth / Theme.heroAspectRatio }

    /// iPhone 17 Pro portrait, the device this bug was measured on: 402 pt
    /// wide, less 16 pt of `Form` row inset on each side; 874 pt tall, less
    /// the 116 pt of status bar and inline navigation bar above the form and
    /// the 34 pt home indicator below it (read off the live form, iOS 27,
    /// 2026-10-02).
    static let portraitPhone = Sheet(contentWidth: 402 - 32,
                                     height: 874 - 116 - 34)

    /// iPhone 17 Pro landscape: 874x402 pt, less 62 pt of sensor housing on
    /// each side and 16 pt row insets, and 78 pt above / 20 pt below (same
    /// measurement). The short viewport is the case a ratio alone gets wrong.
    /// This used to assume 874 - 32 by 402 - 54 - 21: 124 pt wider and 23 pt
    /// taller than the form the page actually gets.
    static let landscapePhone = Sheet(contentWidth: 874 - 62 * 2 - 32,
                                      height: 402 - 78 - 20)
}

final class PlayableDetailLayoutTests: XCTestCase {

    private func artHeight(_ sheet: Sheet,
                           captionHeight: CGFloat = PlayableDetailLayout.defaultCaptionHeight) -> CGFloat {
        PlayableDetailLayout.artHeight(contentWidth: sheet.contentWidth,
                                       viewportHeight: sheet.height,
                                       captionHeight: captionHeight)
    }

    // MARK: The bug this type exists for

    /// The regression proper. Portrait is the orientation both failing UI
    /// tests run in, and the art has to leave the whole of a preset's Contents
    /// section -- header through the Edit button that ends it -- above the
    /// fold, or a lazy `Form` never instantiates the rows the tests reach for.
    func testPortraitLeavesRoomForTheControlsBelowTheArt() {
        let sheet = Sheet.portraitPhone
        let art = artHeight(sheet)
        let used = art + PlayableDetailLayout.defaultCaptionHeight
        XCTAssertGreaterThanOrEqual(sheet.height - used,
                                    PlayableDetailLayout.minimumControlsPeek,
                                    "art plus header left \(sheet.height - used) pt for the controls")
    }

    /// The old behaviour, stated as the thing that must not come back: the
    /// tile's 3:4 crop at this width is 481 pt, which is more than the sheet
    /// has to spare once the header and controls are accounted for.
    ///
    /// The 3:4 is a literal, not `Theme.tileAspectRatio`: the bug was the
    /// header drawing art at the *portrait* tile shape of the time, and tiles
    /// have since gone 4:3 (spec §5, 2026-08-18). Reading the live constant
    /// made this measure 277 pt against a 269 pt budget — still "over", by 8
    /// pt, until the 2026-09-30 header slimmed the caption and the test
    /// flipped without the bug coming back. Re-anchored to the geometry it
    /// describes; see `docs/learnings/tile-aspect-is-an-input-to-the-fold-budget.md`.
    func testTileAspectRatioWouldNotHaveFit() {
        let sheet = Sheet.portraitPhone
        let portraitTileAspect: CGFloat = 3.0 / 4.0
        let tileShaped = sheet.contentWidth / portraitTileAspect
        let budget = sheet.height - PlayableDetailLayout.defaultCaptionHeight
            - PlayableDetailLayout.minimumControlsPeek
        XCTAssertGreaterThan(tileShaped, budget,
                             "the 3:4 crop would have fit, so this test no longer describes the bug")
        XCTAssertLessThanOrEqual(artHeight(sheet), budget)
    }

    // MARK: The cap

    /// Where it fits, the art is not shrunk: portrait has room for the natural
    /// landscape shape, and a cap that clipped it there would be trading away
    /// the header's whole point for nothing.
    func testNaturalHeightIsKeptWhereItFits() {
        let sheet = Sheet.portraitPhone
        XCTAssertEqual(artHeight(sheet), sheet.naturalArtHeight, accuracy: 0.5)
    }

    /// Landscape is the case an aspect ratio alone gets wrong: the art is
    /// wider there, so its natural height grows exactly as the viewport
    /// shrinks.
    func testLandscapeCapsTheArtWellBelowItsNaturalHeight() {
        let sheet = Sheet.landscapePhone
        let art = artHeight(sheet)
        XCTAssertLessThan(art, sheet.naturalArtHeight)
        XCTAssertLessThan(art, sheet.height)
    }

    /// The floor holds even when the arithmetic asks for less than nothing --
    /// a viewport this short cannot show everything at once, and the answer is
    /// art that still reads as art plus scrolling, not a zero-height strip.
    func testNeverShrinksBelowTheFloor() {
        let cramped = Sheet(contentWidth: 800, height: 200)
        XCTAssertEqual(artHeight(cramped), PlayableDetailLayout.minimumArtHeight, accuracy: 0.5)
    }

    /// Zero and non-finite viewports mean "not measured yet" -- the first
    /// frame must show the natural shape rather than flash a clamped one.
    func testUnmeasuredViewportKeepsTheNaturalHeight() {
        let width = Sheet.portraitPhone.contentWidth
        let natural = width / Theme.heroAspectRatio
        XCTAssertEqual(PlayableDetailLayout.artHeight(contentWidth: width, viewportHeight: 0),
                       natural, accuracy: 0.5)
        XCTAssertEqual(PlayableDetailLayout.artHeight(contentWidth: width, viewportHeight: .nan),
                       natural, accuracy: 0.5)
        XCTAssertEqual(PlayableDetailLayout.artHeight(contentWidth: width, viewportHeight: .infinity),
                       natural, accuracy: 0.5)
    }

    /// A negative width is nonsense, not a reason to return a negative height.
    func testNegativeWidthClampsToZero() {
        XCTAssertEqual(PlayableDetailLayout.artHeight(contentWidth: -50, viewportHeight: 0), 0,
                       accuracy: 0.5)
    }

    // MARK: Side by side (design-system spec §8)

    /// iPad Pro 13-inch (M4) landscape: 1376 x 1032 pt, less the Form's row
    /// insets, and 86 pt above / 25 pt below (measured as above).
    private static let landscapePad = Sheet(contentWidth: 1376 - 32, height: 1032 - 86 - 25)

    /// Portrait and unmeasured pages stack; a page wider than it is tall puts
    /// the art beside the caption. This is the rule that takes a landscape
    /// phone off the 96 pt floor.
    func testArrangementFollowsTheViewportsShape() {
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: 370, viewportHeight: 724), .stacked)
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: 842, viewportHeight: 327), .sideBySide)
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: 1334, viewportHeight: 950), .sideBySide)
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: 842, viewportHeight: 0), .stacked)
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: 842, viewportHeight: .nan), .stacked)
    }

    /// Issue #425: the shelf's panel on an open iPhone Duo is about 340 pt of
    /// content (376 less the form's insets). With the rename prompt's
    /// keyboard up it is shorter than it is wide, and side by side left the
    /// title a column two letters across at the largest text size. "SCYTHE"
    /// with its pencil measures about 280 pt there.
    func testAPageTooNarrowForItsCaptionStacksHoweverShortItIs() {
        let panelWidth: CGFloat = 376 - 32
        let underTheKeyboard: CGFloat = 300
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: panelWidth,
                                                        viewportHeight: underTheKeyboard),
                       .sideBySide, "the shape alone says side by side; this is the case the caption has to veto")
        let column = PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: panelWidth,
                                                                 viewportHeight: underTheKeyboard)
        XCTAssertLessThan(column, 280)
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: panelWidth,
                                                        viewportHeight: underTheKeyboard,
                                                        minimumCaptionWidth: 280),
                       .stacked)
    }

    /// The veto is only for a caption that does not fit: the landscape phone
    /// and iPad the arrangement exists for have room for the same word, and
    /// a caption exactly as wide as its column fits it.
    func testACaptionThatFitsStaysBesideTheArt() {
        for sheet in [Sheet.landscapePhone, Self.landscapePad] {
            XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: sheet.contentWidth,
                                                            viewportHeight: sheet.height,
                                                            minimumCaptionWidth: 280),
                           .sideBySide)
            let column = PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: sheet.contentWidth,
                                                                     viewportHeight: sheet.height)
            XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: sheet.contentWidth,
                                                            viewportHeight: sheet.height,
                                                            minimumCaptionWidth: column),
                           .sideBySide)
            XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: sheet.contentWidth,
                                                            viewportHeight: sheet.height,
                                                            minimumCaptionWidth: column + 1),
                           .stacked)
        }
    }

    /// Review of pull request 435: on a closed iPhone Duo held sideways the
    /// hero row measured about 11 pt wider than the width the art is sized
    /// from, and "SCYTHE" with its pencil fitted beside the art in that
    /// difference. Judged against the narrower width it was stacked, with
    /// the art on its 96 pt floor, where `main` drew it side by side.
    func testTheCaptionIsJudgedAgainstTheRowsOwnWidth() {
        let contentWidth: CGFloat = 538, viewport: CGFloat = 390, word: CGFloat = 270
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: contentWidth, viewportHeight: viewport,
                                                        minimumCaptionWidth: word),
                       .stacked, "the unmeasured row no longer vetoes, so this case no longer describes the defect")
        XCTAssertEqual(PlayableDetailLayout.arrangement(contentWidth: contentWidth, viewportHeight: viewport,
                                                        minimumCaptionWidth: word, rowWidth: 549),
                       .sideBySide)
        // The row's width changes what is left for the caption and nothing
        // about the art.
        XCTAssertEqual(PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: contentWidth, viewportHeight: viewport,
                                                                   rowWidth: 549)
                       - PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: contentWidth, viewportHeight: viewport),
                       11, accuracy: 0.01)
        // An unmeasured row is the content width, not a zero-width column.
        XCTAssertEqual(PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: contentWidth, viewportHeight: viewport,
                                                                   rowWidth: 0),
                       PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: contentWidth, viewportHeight: viewport))
    }

    /// The art and the caption column share the row with one gap between.
    func testTheCaptionColumnIsWhatTheArtLeaves() {
        for sheet in [Sheet.landscapePhone, Self.landscapePad] {
            let art = PlayableDetailLayout.sideBySideArtWidth(contentWidth: sheet.contentWidth,
                                                              viewportHeight: sheet.height)
            let column = PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: sheet.contentWidth,
                                                                     viewportHeight: sheet.height)
            XCTAssertEqual(art + PlayableDetailLayout.captionSpacing + column, sheet.contentWidth, accuracy: 0.01)
        }
        XCTAssertEqual(PlayableDetailLayout.sideBySideCaptionWidth(contentWidth: 0, viewportHeight: 300), 0)
    }

    /// The point of the arrangement: on a landscape phone the art is a
    /// picture, well above the floor the stacked budget left it on.
    func testSideBySideLiftsTheLandscapePhoneOffTheFloor() {
        let sheet = Sheet.landscapePhone
        let stacked = artHeight(sheet)
        let beside = PlayableDetailLayout.sideBySideArtHeight(contentWidth: sheet.contentWidth,
                                                              viewportHeight: sheet.height)
        XCTAssertEqual(stacked, PlayableDetailLayout.minimumArtHeight, accuracy: 0.5,
                       "the stacked case no longer floors, so this test no longer describes the trade")
        XCTAssertGreaterThan(beside, stacked * 2)
    }

    /// The art never takes more than its share of the row, so the title and
    /// two buttons always have at least half the width.
    func testSideBySideArtNeverExceedsHalfTheRow() {
        for sheet in [Sheet.landscapePhone, Self.landscapePad] {
            let width = PlayableDetailLayout.sideBySideArtWidth(contentWidth: sheet.contentWidth,
                                                                viewportHeight: sheet.height)
            XCTAssertLessThanOrEqual(width, sheet.contentWidth * PlayableDetailLayout.sideBySideArtWidthFraction + 0.5,
                                     "\(sheet.contentWidth) wide")
        }
    }

    /// Whatever the viewport, one tap target of the next section stays below
    /// the hero row -- the side-by-side twin of the stacked peek rule.
    func testSideBySideLeavesATapTargetOfPeek() {
        for sheet in [Sheet.landscapePhone, Self.landscapePad,
                      Sheet(contentWidth: 812 - 44 * 2 - 32, height: 375 - 78 - 20)] { // iPhone 13 mini landscape
            let art = PlayableDetailLayout.sideBySideArtHeight(contentWidth: sheet.contentWidth,
                                                               viewportHeight: sheet.height)
            let row = PlayableDetailLayout.captionTopPadding + art + PlayableDetailLayout.captionBottomPadding
            XCTAssertGreaterThanOrEqual(sheet.height - row, Theme.minimumTapTarget - 0.5,
                                        "\(sheet.contentWidth)x\(sheet.height)")
        }
    }

    /// The budget is on the whole row, not only the art: with the caption a
    /// resumable game shows at the default text size (title, Continue, New
    /// Game stacked), the taller of art and caption still leaves a tap target
    /// of the next section on every landscape viewport.
    func testSideBySideRowLeavesATapTargetOfPeekWithTheDefaultCaption() {
        let caption = PlayableDetailLayout.sideBySideCaptionHeight(titleLineHeight: 26.3,
                                                                   buttonLineHeight: 20.3,
                                                                   primaryButtonCount: 2)
        for sheet in [Sheet.landscapePhone, Self.landscapePad,
                      Sheet(contentWidth: 812 - 44 * 2 - 32, height: 375 - 78 - 20)] {
            let row = PlayableDetailLayout.sideBySideRowHeight(contentWidth: sheet.contentWidth,
                                                               viewportHeight: sheet.height,
                                                               captionHeight: caption)
            XCTAssertGreaterThanOrEqual(sheet.height - row, Theme.minimumTapTarget - 0.5,
                                        "\(sheet.contentWidth)x\(sheet.height)")
        }
    }

    /// And when the caption alone is taller than the room -- accessibility
    /// text on a landscape phone -- the row is the caption's height, not
    /// something shorter: the model does not pretend a shorter art would
    /// have bought the peek back.
    func testSideBySideRowIsTheCaptionWhenTheCaptionIsTaller() {
        let sheet = Sheet.landscapePhone
        // A three-line title at the largest accessibility size, over two
        // stacked buttons: 156 + 12 + 2 x 65 + 12 = 310, past the 259 pt the
        // art is allowed on this viewport.
        let tall = PlayableDetailLayout.sideBySideCaptionHeight(titleLineHeight: 52 * 3,
                                                                buttonLineHeight: 41,
                                                                primaryButtonCount: 2)
        XCTAssertGreaterThan(tall, PlayableDetailLayout.sideBySideArtHeight(contentWidth: sheet.contentWidth,
                                                                            viewportHeight: sheet.height),
                             "fixture no longer describes a caption taller than the art")
        let row = PlayableDetailLayout.sideBySideRowHeight(contentWidth: sheet.contentWidth,
                                                           viewportHeight: sheet.height,
                                                           captionHeight: tall)
        XCTAssertEqual(row, PlayableDetailLayout.captionTopPadding + tall + PlayableDetailLayout.captionBottomPadding,
                       accuracy: 0.001)
        XCTAssertGreaterThan(row, sheet.height)
    }

    /// Where there is room, the art keeps its shape at its full share: the
    /// landscape iPad is natural-bound, not peek-bound.
    func testSideBySideKeepsTheNaturalHeightOnAPad() {
        let sheet = Self.landscapePad
        let natural = (sheet.contentWidth - PlayableDetailLayout.captionSpacing)
            * PlayableDetailLayout.sideBySideArtWidthFraction / Theme.heroAspectRatio
        XCTAssertEqual(PlayableDetailLayout.sideBySideArtHeight(contentWidth: sheet.contentWidth,
                                                                viewportHeight: sheet.height),
                       natural, accuracy: 0.5)
    }

    /// Width and height agree on TITLEPIC's shape.
    func testSideBySideArtKeepsTheHeroAspect() {
        let sheet = Sheet.landscapePhone
        let h = PlayableDetailLayout.sideBySideArtHeight(contentWidth: sheet.contentWidth, viewportHeight: sheet.height)
        let w = PlayableDetailLayout.sideBySideArtWidth(contentWidth: sheet.contentWidth, viewportHeight: sheet.height)
        XCTAssertEqual(w / h, Theme.heroAspectRatio, accuracy: 0.001)
    }

    /// The floor holds here too.
    func testSideBySideNeverShrinksBelowTheFloor() {
        XCTAssertEqual(PlayableDetailLayout.sideBySideArtHeight(contentWidth: 800, viewportHeight: 120),
                       PlayableDetailLayout.minimumArtHeight, accuracy: 0.5)
    }

    // MARK: The caption it budgets against

    /// Two primary buttons (Continue and New Game) reserve more than one
    /// (Play), because the item with a save to resume is the one whose header
    /// is taller -- budgeting for the shorter header would push its controls
    /// back off the bottom.
    func testResumableItemReservesMoreThanAFreshOne() {
        let one = PlayableDetailLayout.captionHeight(titleLineHeight: 26.3,
                                                     buttonLineHeight: 20.3,
                                                     primaryButtonCount: 1)
        let two = PlayableDetailLayout.captionHeight(titleLineHeight: 26.3,
                                                     buttonLineHeight: 20.3,
                                                     primaryButtonCount: 2)
        XCTAssertGreaterThan(two, one)
        XCTAssertEqual(one, PlayableDetailLayout.defaultCaptionHeight, accuracy: 0.5)
    }

    /// Accessibility type sizes reserve more, which is the whole reason
    /// `GamePageView` measures this from `UIFont` instead of taking the
    /// default constant.
    func testLargerTypeReservesMoreRoom() {
        let ordinary = PlayableDetailLayout.captionHeight(titleLineHeight: 26.3,
                                                          buttonLineHeight: 20.3,
                                                          primaryButtonCount: 1)
        let accessible = PlayableDetailLayout.captionHeight(titleLineHeight: 52,
                                                            buttonLineHeight: 41,
                                                            primaryButtonCount: 1)
        XCTAssertGreaterThan(accessible, ordinary)
    }

    /// A taller caption comes out of the art's budget, not the controls'.
    func testTallerCaptionShrinksTheArt() {
        let sheet = Sheet.landscapePhone
        let ordinary = artHeight(sheet)
        let accessible = artHeight(sheet, captionHeight: PlayableDetailLayout.defaultCaptionHeight * 2)
        XCTAssertLessThanOrEqual(accessible, ordinary)
    }

    /// The hero puts the form's own row margins back as its insets (#708).
    /// The figures are the ones measured on the simulators.
    func testTheFormRowInsetsAreReadFromACellsContentArea() {
        typealias Insets = PlayableDetailLayout.RowInsets
        func insets(_ row: ClosedRange<CGFloat>?, form: ClosedRange<CGFloat>) -> Insets {
            PlayableDetailLayout.formRowInsets(cellContent: row, form: form)
        }
        XCTAssertEqual(insets(32...370, form: 0...402), Insets(leading: 16, trailing: 16),
                       "iPhone 18 Pro, portrait")
        XCTAssertEqual(insets(94...780, form: 62...812), Insets(leading: 16, trailing: 16),
                       "iPhone 18 Pro, landscape, inside its 62 pt safe areas")
        XCTAssertEqual(insets(688...1000, form: 656...1032), Insets(leading: 16, trailing: 16),
                       "iPad panel")
        XCTAssertEqual(insets(40...362, form: 0...382), Insets(leading: 20, trailing: 0),
                       "closed iPhone Duo, beside its 84 pt status column")
        let fallback = Insets(leading: PlayableDetailLayout.rowHorizontalInset,
                              trailing: PlayableDetailLayout.rowHorizontalInset)
        XCTAssertEqual(insets(nil, form: 0...402), fallback, "before layout")
        XCTAssertEqual(insets(0...100, form: 10...402), fallback, "a nonsense reading")
    }
}

