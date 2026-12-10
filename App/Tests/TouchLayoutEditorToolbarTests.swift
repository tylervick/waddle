import SwiftUI
import UIKit
import XCTest
@testable import Waddle

/// The layout editor's Cancel / Reset / Done toolbar at every text size
/// (issue #422). In the band between MAP and MENU of a closed iPhone Duo the
/// three words used to share one squeezed row, and at the largest
/// accessibility size each broke two letters to a line.
///
/// The toolbar is measured as SwiftUI lays it out, in a hosting controller,
/// with the text size set in the environment so the answer does not follow
/// the simulator's own setting. What a whole word needs is measured
/// separately, from `UIFont`, and the two are compared: a toolbar one line
/// tall cannot have broken a word, and a taller one must be exactly as wide
/// as its widest whole word needs. The squeezed row was neither (204 pt tall
/// and 251 pt wide where the widest word needs about 190).
@MainActor
final class TouchLayoutEditorToolbarTests: XCTestCase {

    /// The safe area of a closed iPhone Duo held upright, the window the
    /// issue was measured in: 466x678 less the status column on the trailing
    /// edge. The column's width only narrows the band, so the layout's own
    /// figure for a full 466 pt is checked as well.
    private static let closedDuoSafeAreas = [CGSize(width: 382, height: 678),
                                             CGSize(width: 466, height: 678)]

    private func fittedSize(_ size: DynamicTypeSize, offered width: CGFloat) -> CGSize {
        let toolbar = TouchLayoutEditorToolbar(cancel: {}, reset: {}, done: {})
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: toolbar)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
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
                let context = "\(size) in \(band) pt: toolbar \(fitted), words \(widths), line \(lineHeight)"
                let padding = TouchLayoutEditorToolbar.horizontalPadding * 2

                XCTAssertLessThanOrEqual(fitted.width, band + 0.5,
                                         "the toolbar is wider than the band between MAP and MENU: \(context)")

                if fitted.height < lineHeight * 1.5 + TouchLayoutEditorToolbar.verticalPadding * 2 {
                    // One line tall: a row, and as wide as three whole words.
                    let row = widths.reduce(0, +) + TouchLayoutEditorToolbar.rowSpacing * 2 + padding
                    XCTAssertEqual(fitted.width, row, accuracy: 6, "a row of other than whole words: \(context)")
                } else {
                    // Taller: it must be the column, as wide as its widest
                    // whole word and three lines tall. A squeezed row is
                    // wider than that and its words are in pieces.
                    let column = (widths.max() ?? 0) + padding
                    XCTAssertEqual(fitted.width, column, accuracy: 4,
                                   "taller than one line, and not a column of whole words: \(context)")
                    let height = lineHeight * 3 + TouchLayoutEditorToolbar.columnSpacing * 2
                        + TouchLayoutEditorToolbar.verticalPadding * 2
                    XCTAssertEqual(fitted.height, height, accuracy: 6,
                                   "a column of other than three lines: \(context)")
                }
            }
        }
    }

    /// Both arrangements are really used on a closed Duo: a row at the
    /// default size, where nothing was wrong and nothing should move, and
    /// the column at the largest accessibility size, where the row does not
    /// fit. Without this the test above could pass on a toolbar that is
    /// always a column.
    func testADefaultSizeRowAndALargestSizeColumn() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: Self.closedDuoSafeAreas[0])
        let chrome = TouchLayoutEditorToolbar.verticalPadding * 2
        XCTAssertLessThan(fittedSize(.large, offered: band).height,
                          words(.large).lineHeight * 1.5 + chrome)
        XCTAssertGreaterThan(fittedSize(.accessibility5, offered: band).height,
                             words(.accessibility5).lineHeight * 2.5 + chrome)
    }

    /// Where there is room for the row it is used, whatever the text size:
    /// an open Duo held upright (951x669) has a band wider than the three
    /// words at the largest accessibility size.
    func testAWideWindowKeepsTheRowAtTheLargestTextSize() {
        let band = TouchLayoutEditorToolbar.availableWidth(in: CGSize(width: 867, height: 669))
        let fitted = fittedSize(.accessibility5, offered: band)
        XCTAssertLessThan(fitted.height, words(.accessibility5).lineHeight * 1.5
                          + TouchLayoutEditorToolbar.verticalPadding * 2)
        XCTAssertLessThanOrEqual(fitted.width, band + 0.5)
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

    /// The chrome's rect in the safe area's coordinates, as the editor
    /// places it: top centre, under its padding, at the size it takes when
    /// offered the safe area.
    private func chromeRect(_ size: DynamicTypeSize, in safeArea: CGSize, insets: UIEdgeInsets,
                            selection: TouchOverlayControl?) -> CGRect {
        let chrome = TouchLayoutEditorChrome(
            safeAreaSize: safeArea, safeAreaInsets: insets, overrides: .constant(.none),
            selection: .constant(selection), cancel: {}, done: {})
            .environment(\.dynamicTypeSize, size)
        let fitted = UIHostingController(rootView: chrome).sizeThatFits(in: safeArea)
        return CGRect(x: (safeArea.width - fitted.width) / 2, y: TouchLayoutEditorChrome.topPadding,
                      width: fitted.width, height: fitted.height)
    }

    /// The toolbar, the hint and the size control together never cover a
    /// button at its default place: at every text size, in every window,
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
                    for (control, button) in zip(TouchOverlayControl.allCases, buttons) {
                        XCTAssertFalse(chrome.intersects(button),
                                       "\(window.name), \(size), \(String(describing: selection)): "
                                       + "chrome \(chrome) covers \(control.rawValue) at \(button)")
                    }
                    XCTAssertGreaterThanOrEqual(chrome.minX, -0.5, "\(window.name), \(size): \(chrome)")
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
        XCTAssertGreaterThan(height(.large, nil), parts(.large) + 10, "no hint at the default text size")
        XCTAssertEqual(height(.accessibility5, nil), parts(.accessibility5), accuracy: 2,
                       "the hint was kept at the largest text size, where it does not fit")
        XCTAssertLessThanOrEqual(height(.accessibility5, nil),
                                 TouchLayoutEditorChrome.availableHeight(in: phone.safeArea, insets: phone.insets) + 0.5)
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
}
