import SwiftUI
import UIKit
import XCTest
@testable import Waddle

/// Adjusting the controls over the paused game (issue #748), as far as it
/// can be held to account without a session: where the button and the bar
/// stand, what the overlay and the editor's canvas do while the editor is
/// up, and that every way out saves and leaves nothing behind.
/// `AdjustControlsSessionTests` (UI) has the rest.
@MainActor
final class AdjustControlsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "AdjustControlsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The windows the issue names: the iPhone 18 Pro both ways up, a
    /// closed and an open iPhone Duo, and an iPad, each both ways.
    private static let windows = TouchLayoutEditorWindows.all.filter { !$0.name.contains("13 mini") }

    private func geometry(_ window: TouchLayoutEditorWindows.Window, hudReserve: CGFloat = 0,
                          split: HalfOpenSplit? = nil) -> TouchLayoutLiveGeometry {
        let bounds = CGRect(origin: .zero, size: window.size)
        return TouchLayoutLiveGeometry(
            bounds: bounds, safeAreaInsets: window.insets, hudReserve: hudReserve,
            pictureRect: TouchOverlayLayout.predictedPictureRect(in: split?.pictureArea ?? bounds), split: split)
    }

    /// A split across the middle of `window`, as a Duo standing half open
    /// reports it.
    private func split(_ window: TouchLayoutEditorWindows.Window) throws -> HalfOpenSplit {
        let bounds = CGRect(origin: .zero, size: window.size)
        return try XCTUnwrap(HalfOpenSplit(bounds: bounds, hingePartiallyOpen: true, divisions: [
            FoldDivision(frame: CGRect(x: 0, y: bounds.midY - 20, width: bounds.width, height: 40), isActive: true),
        ]))
    }

    /// Where the main menu draws its rows, in the window: New Game at 64 of
    /// the picture's 200 lines and six rows of 16 below it (`MainDef`,
    /// `LINEHEIGHT` in mn_menu.c), across the whole picture, since a row
    /// takes a press along the whole of its width.
    private func mainMenuRows(in picture: CGRect) -> CGRect {
        let line = picture.height / 200
        return CGRect(x: picture.minX, y: picture.minY + 64 * line, width: picture.width, height: 6 * 16 * line)
    }

    // MARK: The button

    func testTheButtonStandsBetweenMapAndMenuAndOffTheMainMenusRows() {
        for window in Self.windows {
            let geometry = geometry(window)
            let layout = geometry.layout()
            let frame = AdjustControlsPlacement.buttonFrame(in: geometry.chromeArea, layout: layout)
            XCTAssertEqual(frame.height, 44, window.name)
            XCTAssertEqual(frame.width, 216, "\(window.name): the band has room for the whole capsule")
            XCTAssertGreaterThanOrEqual(frame.minX - layout.defaultFrame(for: .automap).maxX, 8,
                                        "\(window.name): too near MAP")
            XCTAssertGreaterThanOrEqual(layout.defaultFrame(for: .menu).minX - frame.maxX, 8,
                                        "\(window.name): too near ≡")
            XCTAssertEqual(frame.minY, geometry.chromeArea.minY + TouchLayoutEditorToolbar.topPadding,
                           "\(window.name): not where the Settings editor's pill is")
            XCTAssertTrue(geometry.chromeArea.contains(frame), "\(window.name): outside the safe area")
            XCTAssertFalse(frame.intersects(mainMenuRows(in: geometry.pictureRect)),
                           "\(window.name): the button \(frame) is over a row of the main menu")
            for control in TouchOverlayControl.allCases {
                XCTAssertFalse(frame.intersects(layout.defaultFrame(for: control)),
                               "\(window.name): the button covers \(control.rawValue) at its default place")
            }
        }
    }

    func testTheButtonIsUnderTheDebugStripAndBelowTheFold() throws {
        let phone = Self.windows[0]
        let plain = AdjustControlsPlacement.buttonFrame(in: geometry(phone).chromeArea, layout: geometry(phone).layout())
        let reserved = geometry(phone, hudReserve: 60)
        let under = AdjustControlsPlacement.buttonFrame(in: reserved.chromeArea, layout: reserved.layout())
        XCTAssertEqual(under.minY, plain.minY + 60, "the button is drawn over the debug strip")

        let duo = try XCTUnwrap(Self.windows.first { $0.name == "open Duo, turned" })
        let halves = try split(duo)
        let folded = geometry(duo, split: halves)
        let frame = AdjustControlsPlacement.buttonFrame(in: folded.chromeArea, layout: folded.layout())
        XCTAssertGreaterThanOrEqual(frame.minY, halves.controlsArea.minY, "the button is above the fold")
        XCTAssertFalse(frame.intersects(halves.crease), "the button is on the fold")
        XCTAssertEqual(folded.shape, .tabletop)
    }

    func testTheButtonIsAButtonCalledAdjustControls() {
        let button = AdjustControlsButton()
        XCTAssertEqual(button.accessibilityLabel, "Adjust Controls")
        XCTAssertEqual(button.accessibilityIdentifier, "adjustControlsButton")
        XCTAssertEqual(button.accessibilityTraits, .button)
        XCTAssertEqual(button.frame.size, CGSize(width: 216, height: 44))
        var taps = 0
        button.onTap = { taps += 1 }
        XCTAssertTrue(button.accessibilityActivate())
        XCTAssertEqual(taps, 1)
    }

    // MARK: The bar

    private func bar(in window: TouchLayoutEditorWindows.Window, selection: TouchOverlayControl?,
                     overrides: TouchOverlayLayoutOverrides = .none,
                     size: CGSize = CGSize(width: 150, height: 44)) -> (bar: CGRect, layout: TouchOverlayLayout) {
        let geometry = geometry(window)
        let layout = geometry.layout(overrides)
        let area = geometry.chromeArea
        // In the window's coordinates, as the controls' frames are.
        let frame = TouchLayoutLiveEditorView.barFrame(for: size, selection: selection, area: area, layout: layout)
            .offsetBy(dx: area.minX, dy: area.minY)
        return (frame, layout)
    }

    func testTheBarIsWhereTheButtonWasWithNothingSelected() {
        for window in Self.windows {
            let geometry = geometry(window)
            let button = AdjustControlsPlacement.buttonFrame(in: geometry.chromeArea, layout: geometry.layout())
            let bar = bar(in: window, selection: nil).bar
            XCTAssertEqual(bar.midX, button.midX, accuracy: 1, window.name)
            XCTAssertEqual(bar.minY, button.minY, accuracy: 0.01, window.name)
            XCTAssertTrue(geometry.chromeArea.contains(bar), window.name)
        }
    }

    func testTheBarNeverCoversTheSelectedControlAtItsDefaultPlace() {
        for window in Self.windows {
            for control in TouchOverlayControl.allCases {
                let (bar, layout) = bar(in: window, selection: control)
                let square = TouchLayoutEditorMarks.square(round: layout.frame(for: control))
                XCTAssertFalse(bar.intersects(square), "\(window.name): the bar covers \(control.rawValue)")
            }
        }
    }

    func testTheBarGoesToTheBottomWhileTheSelectedControlIsUnderItsPlace() {
        for window in Self.windows {
            let geometry = geometry(window)
            let top = bar(in: window, selection: nil).bar
            // ≡ dragged to where the bar stands.
            var overrides = TouchOverlayLayoutOverrides.none
            overrides[.menu] = geometry.layout()
                .clampedOverrideOffset(placing: .menu, at: CGPoint(x: top.midX, y: top.midY))
            let (moved, layout) = bar(in: window, selection: .menu, overrides: overrides)
            let square = TouchLayoutEditorMarks.square(round: layout.frame(for: .menu))
            XCTAssertTrue(square.intersects(top), "\(window.name), the premise: ≡ is under the bar's place")
            XCTAssertFalse(moved.intersects(square), "\(window.name): the bar covers the selected ≡")
            XCTAssertEqual(moved.maxY, geometry.chromeArea.maxY - AdjustControlsPlacement.edgePadding,
                           accuracy: 0.01, "\(window.name): the bar is not at the bottom")
            XCTAssertEqual(moved.midX, top.midX, accuracy: 0.01, window.name)
            // Selected or not is what decides: with FIRE selected the bar
            // is back, over ≡ or not.
            XCTAssertEqual(bar(in: window, selection: .fire, overrides: overrides).bar, top, window.name)
        }
    }

    func testTheBarIsUndoRedoAndDoneAndNoWiderThanItsLimit() {
        let size = TouchLayoutEditorWindows.fitted(
            TouchLayoutEditorToolbar(canUndo: true, canRedo: true, close: nil, layouts: nil, done: {})
                .frame(maxWidth: AdjustControlsPlacement.barMaxWidth).fixedSize(),
            TouchLayoutEditorToolbar.largestText, offered: CGSize(width: 402, height: 874))
        XCTAssertEqual(size.height, TouchLayoutEditorToolbar.height)
        XCTAssertLessThanOrEqual(size.width, AdjustControlsPlacement.barMaxWidth)
        let whole = TouchLayoutEditorWindows.fitted(
            TouchLayoutEditorToolbar(close: {}, done: {}), .large, offered: CGSize(width: 402, height: 874))
        let bar = TouchLayoutEditorWindows.fitted(
            TouchLayoutEditorToolbar(close: nil, layouts: nil, done: {}), .large, offered: CGSize(width: 402, height: 874))
        XCTAssertLessThan(bar.width, whole.width - 60, "the bar still has the close button or the layouts menu")
    }

    // MARK: The canvas over the game

    func testTheLiveCanvasDrawsEachControlWherePlayDoes() throws {
        var set = TouchOverlayLayoutSet()
        var moved = TouchOverlayLayoutOverrides.none
        moved[.fire] = CGPoint(x: -60, y: -90)
        moved.setDiameter(120, for: .use)
        set[.upright] = moved
        let bounds = CGRect(x: 0, y: 0, width: 402, height: 874)
        let overlay = overlay(set, bounds: bounds)
        let canvas = TouchLayoutEditorCanvas(layouts: set, isLive: true)
        canvas.geometry = overlay.liveGeometry
        canvas.frame = bounds
        canvas.layoutIfNeeded()

        XCTAssertEqual(canvas.accessibilityIdentifier, "liveLayoutEditor")
        XCTAssertNil(canvas.backdrop.superview, "the canvas draws a still over the player's own frame")
        XCTAssertEqual(canvas.backgroundColor?.cgColor.alpha ?? 0, 0.28, accuracy: 0.001)
        for control in TouchOverlayControl.allCases {
            let played = try XCTUnwrap(overlay.subviews.first { $0.accessibilityIdentifier == control.rawValue })
            let shown = try XCTUnwrap(canvas.subviews.first { $0.accessibilityIdentifier == control.rawValue },
                                      "the live canvas has no \(control.rawValue) under the session's identifier")
            // MAP is put over the minimap by the overlay once the engine
            // draws one; the layout's place for it is what is edited.
            XCTAssertEqual(shown.frame, overlay.liveGeometry.layout(set[.upright]).frame(for: control),
                           control.rawValue)
            if control != .automap { XCTAssertEqual(shown.frame, played.frame, control.rawValue) }
            XCTAssertEqual(shown.layer.borderWidth, played.layer.borderWidth, "\(control.rawValue) is not drawn as play draws it")
            XCTAssertEqual(shown.accessibilityTraits, .button,
                           "\(control.rawValue) is a direct-touch element in the editor")
        }
        // The Settings editor's canvas is as it was.
        let settings = TouchLayoutEditorCanvas(layouts: set)
        XCTAssertEqual(settings.accessibilityIdentifier, "touchLayoutEditor")
        XCTAssertNotNil(settings.backdrop.superview)
        XCTAssertNotNil(settings.subviews.first { $0.accessibilityIdentifier == "layoutEditor.fireButton" })
    }

    func testTheLiveCanvasEditsTheLayoutOfTheShapePlayIsIn() throws {
        let duo = try XCTUnwrap(Self.windows.first { $0.name == "open Duo, turned" })
        let folded = geometry(duo, split: try split(duo))
        var set = TouchOverlayLayoutSet()
        set.keepApart()
        let canvas = TouchLayoutEditorCanvas(layouts: set, isLive: true)
        canvas.geometry = folded
        canvas.frame = folded.bounds
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.shape, .tabletop)
        let fire = canvas.frame(for: .fire)
        XCTAssertGreaterThanOrEqual(fire.minY, try split(duo).controlsArea.minY, "FIRE is drawn above the fold")

        // Dragged up as far as it will go, it stops at the fold.
        canvas.beginDrag(at: CGPoint(x: fire.midX, y: fire.midY))
        canvas.continueDrag(to: CGPoint(x: fire.midX, y: 40))
        canvas.endDrag()
        XCTAssertGreaterThanOrEqual(canvas.frame(for: .fire).minY, try split(duo).controlsArea.minY - 0.01,
                                    "FIRE was dragged above the fold")
        XCTAssertNotNil(canvas.layouts[.tabletop][.fire], "the drag was not written to the half-open layout")
        XCTAssertNil(canvas.layouts[.upright][.fire], "the drag was written to the upright layout")
        XCTAssertNil(canvas.layouts[.sideways][.fire], "the drag was written to the sideways layout")
    }

    // MARK: The overlay and the editor

    private final class Finger: UITouch {
        var at: CGPoint
        init(at: CGPoint) {
            self.at = at
            super.init()
        }
        override func location(in view: UIView?) -> CGPoint { at }
    }

    private final class Calls {
        var undrawn: [Bool] = []
        var closed = 0
        var writes: [TouchGamepad.PressWrite] = []
    }

    private func overlay(_ layouts: TouchOverlayLayoutSet = .none,
                         bounds: CGRect = CGRect(x: 0, y: 0, width: 402, height: 874),
                         gamepad: TouchGamepad = TouchGamepad()) -> TouchOverlayView {
        let view = TouchOverlayView(gamepad: gamepad, scheme: .modern, tuning: .default,
                                    debugHUDEnabled: false, layouts: layouts)
        view.frame = bounds
        view.layoutIfNeeded()
        return view
    }

    /// An overlay with Doom's menu taken to be open over a level, an editor
    /// that writes to this test's defaults, and everything asked of the
    /// engine and the pad.
    private func session() -> (overlay: TouchOverlayView, editor: TouchLayoutLiveEditor, calls: Calls) {
        let calls = Calls()
        let gamepad = TouchGamepad()
        gamepad.onPressWriteForTesting = { calls.writes.append($0) }
        let view = overlay(gamepad: gamepad)
        view.menuIsOpenOverPlayersLevelForTesting = true
        let editor = TouchLayoutLiveEditor(
            engine: .init(setMenuUndrawn: { calls.undrawn.append($0) }, closeMenu: { calls.closed += 1 }),
            defaults: defaults)
        return (view, editor, calls)
    }

    private func button(_ control: TouchOverlayControl, in view: UIView) throws -> OverlayButton {
        try XCTUnwrap(view.subviews.first { $0.accessibilityIdentifier == control.rawValue } as? OverlayButton)
    }

    func testTheButtonIsOfferedOnlyWhileTheMenuIsOpenOverTheLevel() {
        let view = overlay()
        let button = view.adjustControlsButtonForTesting
        view.pollAdjustControlsForTesting()
        XCTAssertTrue(button.isHidden, "offered with no session and no menu")
        XCTAssertFalse(view.beginAdjusting(), "adjusting began with no menu open")
        XCTAssertFalse(view.isAdjusting)

        view.menuIsOpenOverPlayersLevelForTesting = true
        view.pollAdjustControlsForTesting()
        XCTAssertFalse(button.isHidden, "not offered with the menu open over the level")
        XCTAssertEqual(button.frame, AdjustControlsPlacement.buttonFrame(
            in: view.liveGeometry.chromeArea, layout: view.liveGeometry.layout()))

        // Hidden for a controller: there are no touch controls to adjust.
        view.isHidden = true
        view.pollAdjustControlsForTesting()
        XCTAssertTrue(button.isHidden)
        XCTAssertFalse(view.beginAdjusting())
    }

    func testATouchOnMenuUnderTheButtonIsStillMenus() throws {
        let view = overlay()
        view.menuIsOpenOverPlayersLevelForTesting = true
        view.pollAdjustControlsForTesting()
        let adjust = view.adjustControlsButtonForTesting
        let inside = CGPoint(x: adjust.frame.midX, y: adjust.frame.midY)
        XCTAssertTrue(view.hitTest(inside, with: nil) === adjust, "a touch on the button is not the button's")
        XCTAssertFalse(view.hitTest(CGPoint(x: adjust.frame.maxX + 12, y: adjust.frame.midY), with: nil) === adjust,
                       "a touch beside the button is the button's")

        // ≡ put under the capsule: its circle is still the way out.
        var set = TouchOverlayLayoutSet()
        set[.upright][.menu] = view.liveGeometry.layout().clampedOverrideOffset(placing: .menu, at: inside)
        view.layouts = set
        view.layoutIfNeeded()
        let menu = try button(.menu, in: view)
        XCTAssertTrue(view.hitTest(CGPoint(x: menu.frame.midX, y: menu.frame.midY), with: nil) === menu,
                      "≡ under Adjust Controls cannot be pressed")
    }

    func testEnteringLetsGoOfEverythingHeldAndNothingReachesTheGameAfter() throws {
        let (view, editor, calls) = session()
        let fire = try button(.fire, in: view)
        fire.touchesBegan([Finger(at: .zero)], with: nil)
        XCTAssertEqual(calls.writes, [.fireTrigger(down: true)])

        XCTAssertTrue(editor.begin(over: view))
        XCTAssertTrue(view.isAdjusting)
        // The trigger is zeroed and the button let go, as when the weapon
        // selector opens over a held FIRE: releases only, and no new press.
        XCTAssertEqual(calls.writes.first, .fireTrigger(down: true))
        XCTAssertEqual(Set(calls.writes.dropFirst().map { $0 == .fireTrigger(down: false) }), [true],
                       "FIRE held on entering was not let go: \(calls.writes)")
        let afterEntering = calls.writes.count
        XCTAssertEqual(calls.undrawn, [true], "the menu is still drawn")
        XCTAssertTrue(view.adjustControlsButtonForTesting.isHidden)
        for control in TouchOverlayControl.allCases {
            XCTAssertTrue(try button(control, in: view).isHidden, "\(control.rawValue) is still the overlay's to press")
        }

        // The finger that was on FIRE lifts, and one comes down on the
        // overlay: neither is anything to the pad.
        fire.touchesEnded([Finger(at: .zero)], with: nil)
        let stray = Finger(at: CGPoint(x: 80, y: 600))
        view.touchesBegan([stray], with: nil)
        view.touchesMoved([stray], with: nil)
        view.touchesEnded([stray], with: nil)
        XCTAssertEqual(calls.writes.count, afterEntering, "a touch reached the pad while adjusting: \(calls.writes)")
        XCTAssertNil(view.hitTest(CGPoint(x: fire.frame.midX, y: fire.frame.midY), with: nil) as? OverlayButton,
                     "FIRE can be hit while adjusting")
        XCTAssertFalse(editor.begin(over: view), "the editor came up twice")
        editor.leave()
    }

    func testDoneSavesGivesTheOverlayTheLayoutAndClosesTheMenu() throws {
        let (view, editor, calls) = session()
        XCTAssertTrue(editor.begin(over: view))
        editor.draft.shape = view.layoutShape
        editor.draft.overrides[.fire] = CGPoint(x: -70, y: -110)
        editor.draft.endStep()
        let left = editor.draft.layouts

        editor.done()
        XCTAssertFalse(editor.isAdjusting)
        XCTAssertFalse(view.isAdjusting)
        XCTAssertEqual(view.layouts, left, "play is not drawing what Done left")
        XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), left, "Done did not save what was on screen")
        XCTAssertEqual(calls.undrawn, [true, false])
        XCTAssertEqual(calls.closed, 1, "Done left Doom's menu open")
        view.layoutIfNeeded()
        let fire = try button(.fire, in: view)
        XCTAssertFalse(fire.isHidden)
        XCTAssertEqual(fire.frame, view.liveGeometry.layout(left[view.layoutShape]).frame(for: .fire))
    }

    /// Rule 7: the app going to the background, the session ending, the
    /// menu closing under the editor and the overlay hidden for a
    /// controller all save what is on screen, put the buttons back, let the
    /// menu be drawn again and close nothing: no pause of the editor's
    /// making is left, and none of the game's own is taken away.
    func testEveryOtherWayOutSavesAndLeavesNothingBehind() throws {
        let ways: [(String, (TouchOverlayView, TouchLayoutLiveEditor) -> Void)] = [
            ("the app went to the background", { _, _ in
                NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            }),
            ("the session ended", { _, editor in editor.leave() }),
            ("the menu closed under the editor", { view, _ in
                view.menuIsOpenOverPlayersLevelForTesting = false
                view.pollAdjustControlsForTesting()
            }),
            ("a controller hid the overlay", { view, _ in
                view.isHidden = true
                view.pollAdjustControlsForTesting()
            }),
        ]
        for (name, leave) in ways {
            defaults.removePersistentDomain(forName: suite)
            let (view, editor, calls) = session()
            XCTAssertTrue(editor.begin(over: view), name)
            editor.draft.shape = view.layoutShape
            // A drag still under way: written, and its step not ended.
            editor.draft.overrides[.use] = CGPoint(x: -40, y: -60)
            let left = editor.draft.layouts

            leave(view, editor)
            XCTAssertFalse(editor.isAdjusting, name)
            XCTAssertFalse(view.isAdjusting, name)
            XCTAssertNil(editor.window, name)
            XCTAssertEqual(view.layouts, left, "\(name): the overlay does not have what was on screen")
            XCTAssertEqual(TouchOverlayLayoutSet.current(defaults: defaults), left,
                           "\(name): what was on screen was not saved")
            XCTAssertEqual(calls.undrawn, [true, false], "\(name): the menu is left undrawn")
            XCTAssertEqual(calls.closed, 0, "\(name): the menu was closed, and the game let run")
            XCTAssertEqual(calls.writes.filter { $0 == .fireTrigger(down: true) }.count, 0, name)
            XCTAssertFalse(try button(.fire, in: view).isHidden, "\(name): FIRE is still put away")

            // Nothing of the editor is listening any more.
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            view.pollAdjustControlsForTesting()
            XCTAssertEqual(calls.undrawn, [true, false], "\(name): the editor acted after it was gone")
        }
    }

    func testEveryChangeIsInForceAsItIsMade() throws {
        let (view, editor, _) = session()
        XCTAssertTrue(editor.begin(over: view))
        var set = view.layouts
        set[view.layoutShape][.fire] = CGPoint(x: -30, y: -200)
        editor.apply(set)
        XCTAssertEqual(view.layouts, set)
        editor.leave()
    }
}
