import XCTest
import notify

/// Adjusting the touch controls over the player's own paused game, from
/// Doom's menu (issue #748): ≡, Adjust Controls, the Settings editor's marks
/// over the frozen frame, Done, and play with the controls where they now
/// are, in one session.
///
/// What the engine is doing is read off the debug HUD, which is on the
/// session's overlay under the editor's window and stays in the
/// accessibility tree there: the level time (`lt=`), the menu (`cm=`), what
/// the overlay has sent (`events`, the pointer counters) and the trigger.
/// `controlsAdjusting` is a marker the overlay shows only while the editor
/// is up.
final class AdjustControlsSessionTests: XCTestCase {

    // MARK: Sessions

    /// Launches into the launcher with a held autoquit, the overlay forced
    /// on and the debug HUD up. `warp` starts the session in a level.
    @MainActor
    private func launch(warp: Bool, keepingStore: Bool = false, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom(keepingStore: keepingStore)
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "20"
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_DEBUG_INPUT_COUNTS"] = "1"
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        if warp { app.launchEnvironment["WADDLE_TEST_WARP"] = "1" }
        app.launchArguments += ["-debugHUD", "YES"] + arguments
        app.launch()
        return app
    }

    /// Everything a test here leaves in the app's defaults is wiped after
    /// it, so a moved FIRE cannot outlive a failure.
    private func wipeAfterwards() {
        addTeardownBlock {
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
    }

    /// Starts Freedoom Phase 1 and waits for the overlay and the HUD.
    @MainActor
    private func startSession(_ app: XCUIApplication, file: StaticString = #filePath,
                              line: UInt = #line) throws -> XCUIElement {
        let play = app.buttons["playFreedoom1"]
        XCTAssertTrue(play.waitForExistence(timeout: 90), "the launcher never appeared", file: file, line: line)
        play.tap()
        let hud = app.staticTexts["sessionDebugHUD"]
        XCTAssertTrue(hud.waitForExistence(timeout: 45), "the debug HUD never appeared", file: file, line: line)
        XCTAssertTrue(app.buttons["menuButton"].waitForExistence(timeout: 30), "the overlay never installed",
                      file: file, line: line)
        return hud
    }

    /// Waits for the level to be running, and a moment more for it to settle.
    @MainActor
    private func waitForLevel(_ hud: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let state = waitForHUD(hud, timeout: 45) { $0.game == "level" && $0.levelTime > 35 }
        XCTAssertEqual(state.game, "level", "the session never reached a level: \(lastSeenStrip)",
                       file: file, line: line)
    }

    /// Presses ≡ and waits for Doom's main menu.
    @MainActor
    private func openMenu(_ app: XCUIApplication, _ hud: XCUIElement, file: StaticString = #filePath,
                          line: UInt = #line) {
        app.buttons["menuButton"].tap()
        let state = waitForHUD(hud, timeout: 10) { $0.menu == "main" }
        XCTAssertEqual(state.menu, "main", "≡ did not open Doom's menu: \(lastSeenStrip)", file: file, line: line)
    }

    /// Taps Adjust Controls and waits for the editor.
    @MainActor
    private func beginAdjusting(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["adjustControlsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Adjust Controls is not offered over Doom's menu",
                      file: file, line: line)
        button.tap()
        XCTAssertTrue(app.buttons["layoutEditorDoneButton"].waitForExistence(timeout: 5),
                      "the bar never came up", file: file, line: line)
        XCTAssertTrue(adjustingMarker(app).waitForExistence(timeout: 5), "the overlay is not adjusting",
                      file: file, line: line)
    }

    @MainActor
    private func adjustingMarker(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "controlsAdjusting").firstMatch
    }

    /// Taps Done and waits for the game to be running with no menu up.
    @MainActor
    private func finishAdjusting(_ app: XCUIApplication, _ hud: XCUIElement, file: StaticString = #filePath,
                                 line: UInt = #line) {
        app.buttons["layoutEditorDoneButton"].tap()
        XCTAssertTrue(app.buttons["layoutEditorDoneButton"].waitForNonExistence(timeout: 5),
                      "the bar is still up after Done", file: file, line: line)
        let state = waitForHUD(hud, timeout: 5) { $0.menu == "off" }
        XCTAssertEqual(state.menu, "off", "Done left Doom's menu open: \(lastSeenStrip)", file: file, line: line)
    }

    @MainActor
    private func endSession(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        releaseAutoquit()
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForExistence(timeout: 90),
                      "the session never ended", file: file, line: line)
    }

    // MARK: Touches

    @MainActor
    private func point(_ app: XCUIApplication, _ p: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    @MainActor
    private func drag(_ app: XCUIApplication, from: CGPoint, to: CGPoint) {
        point(app, from).press(forDuration: 0.3, thenDragTo: point(app, to))
    }

    private func centre(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    /// A drag held at its end long enough for a screenshot of it, taken
    /// from another thread while this one is in the gesture: the line a
    /// dragged control is level with is drawn only while a finger holds it.
    @MainActor
    private func dragAndHold(_ app: XCUIApplication, from: CGPoint, to: CGPoint, screenshotNamed name: String) {
        let taken = expectation(description: "screenshot of the held drag")
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.6) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            self.add(attachment)
            taken.fulfill()
        }
        point(app, from).press(forDuration: 0.3, thenDragTo: point(app, to), withVelocity: .slow,
                               thenHoldForDuration: 3)
        wait(for: [taken], timeout: 10)
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: The HUD

    private struct HUD {
        var strip = ""
        /// `gs=`: "level", "demo", "title" and so on.
        var game: String { field("gs") ?? "" }
        var levelTime: Int { Int(field("lt") ?? "") ?? -1 }
        /// `cm=`: the menu on screen, "off" with none.
        var menu: String { field("cm") ?? "" }
        var prompt: Bool { field("msg") == "1" }
        var pointerWrites: Int { Int(field("mp") ?? "") ?? -1 }
        var tapWrites: Int { Int(field("mt") ?? "") ?? -1 }
        var menuMoves: Int { Int(field("mv") ?? "") ?? -1 }
        /// Everything the overlay has written to the engine's virtual pad.
        var events: Int { Int(after("events ") ?? "") ?? -1 }
        var trigger: Double { Double(after("trigger ") ?? "") ?? -1 }
        var targets: [CGPoint] {
            (field("tgt") ?? "").split(separator: "|").compactMap { pair in
                let xy = pair.split(separator: ",")
                guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]) else { return nil }
                return CGPoint(x: x, y: y)
            }
        }

        private func field(_ key: String) -> String? { after("\(key)=") }

        /// The word after `prefix`, where `prefix` begins a word.
        private func after(_ prefix: String) -> String? {
            var search = strip.startIndex..<strip.endIndex
            while let range = strip.range(of: prefix, range: search) {
                let startsWord = range.lowerBound == strip.startIndex
                    || " \n·".contains(strip[strip.index(before: range.lowerBound)])
                if startsWord {
                    let rest = strip[range.upperBound...]
                    return String(rest.prefix { !" \n".contains($0) })
                }
                search = range.upperBound..<strip.endIndex
            }
            return nil
        }
    }

    private var lastSeenStrip = ""

    @MainActor
    private func read(_ hud: XCUIElement) -> HUD {
        if let strip = labelIfPresent(hud) { lastSeenStrip = strip }
        return HUD(strip: lastSeenStrip)
    }

    @MainActor
    private func waitForHUD(_ hud: XCUIElement, timeout: TimeInterval, until condition: (HUD) -> Bool) -> HUD {
        let deadline = Date().addingTimeInterval(timeout)
        var state = read(hud)
        while !condition(state), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            state = read(hud)
        }
        return state
    }

    /// The HUD after `seconds`, read fresh: the strip is redrawn twice a
    /// second.
    @MainActor
    private func settled(_ hud: XCUIElement, after seconds: TimeInterval = 0.8) -> HUD {
        Thread.sleep(forTimeInterval: seconds)
        return read(hud)
    }

    // MARK: 1. Where it is offered

    /// Offered over Doom's menu in the player's own level, and nowhere
    /// else: not on the title screen, not in a demo, and not while a prompt
    /// is up.
    @MainActor
    func testAdjustControlsIsOfferedOnlyOverThePlayersOwnLevel() throws {
        let button = XCUIApplication().buttons["adjustControlsButton"]

        // No warp: the session starts at the title, and goes on to a demo.
        var app = launch(warp: false)
        var hud = try startSession(app)
        let title = waitForHUD(hud, timeout: 30) { $0.game != "" && $0.game != "level" }
        XCTAssertNotEqual(title.game, "level", "a session with no warp began in a level: \(lastSeenStrip)")
        XCTAssertFalse(button.exists, "Adjust Controls is offered with no menu up")
        app.buttons["menuButton"].tap()
        var menu = waitForHUD(hud, timeout: 10) { $0.menu == "main" }
        XCTAssertEqual(menu.menu, "main", "≡ did not open the menu on the title screen: \(lastSeenStrip)")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(button.exists, "Adjust Controls is offered on the title screen (\(menu.game))")
        app.buttons["menuButton"].tap()
        _ = waitForHUD(hud, timeout: 10) { $0.menu == "off" }

        let demo = waitForHUD(hud, timeout: 60) { $0.game == "demo" }
        XCTAssertEqual(demo.game, "demo", "the title never gave way to a demo: \(lastSeenStrip)")
        app.buttons["menuButton"].tap()
        menu = waitForHUD(hud, timeout: 10) { $0.menu == "main" }
        XCTAssertEqual(menu.menu, "main", "≡ did not open the menu over the demo: \(lastSeenStrip)")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(button.exists, "Adjust Controls is offered over a demo")
        endSession(app)
        app.terminate()

        // The player's own level.
        app = launch(warp: true)
        hud = try startSession(app)
        waitForLevel(hud)
        XCTAssertFalse(button.exists, "Adjust Controls is offered during play")
        openMenu(app, hud)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Adjust Controls is not offered over Doom's menu")
        XCTAssertEqual(button.label, "Adjust Controls")
        attachScreenshot(named: "adjust-controls-over-the-menu")

        // Quit asks first, and the button is gone while it does.
        let targets = read(hud).targets
        let quit = try XCTUnwrap(targets.last, "the main menu reported no items: \(lastSeenStrip)")
        point(app, quit).tap()
        let prompt = waitForHUD(hud, timeout: 5) { $0.prompt }
        XCTAssertTrue(prompt.prompt, "Quit showed no prompt: \(lastSeenStrip)")
        XCTAssertTrue(button.waitForNonExistence(timeout: 3), "Adjust Controls is offered while a prompt is up")
        app.buttons["promptNoButton"].tap()
        _ = waitForHUD(hud, timeout: 5) { !$0.prompt }
        endSession(app)
    }

    // MARK: 2. The button and the menu's rows

    /// A tap on a menu row with the button up still chooses the row, a tap
    /// beside the button is still the menu's, and a tap on the button is
    /// nothing to the menu: no pointer, no press, no cursor move, no row.
    @MainActor
    func testTheButtonAndTheMenuRowsKeepTheirOwnTaps() throws {
        let app = launch(warp: true)
        let hud = try startSession(app)
        waitForLevel(hud)
        openMenu(app, hud)
        let button = app.buttons["adjustControlsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Adjust Controls is not offered over Doom's menu")

        // Beside the button, level with it: the menu's, as it was.
        var before = read(hud)
        let frame = button.frame
        point(app, CGPoint(x: frame.maxX + 12, y: frame.midY)).tap()
        var after = waitForHUD(hud, timeout: 3) { $0.pointerWrites > before.pointerWrites }
        XCTAssertGreaterThan(after.pointerWrites, before.pointerWrites,
                             "a tap beside the button did not reach the menu: \(lastSeenStrip)")

        // A row: Options, the second.
        let targets = after.targets
        XCTAssertGreaterThanOrEqual(targets.count, 5, "the main menu reported no items: \(lastSeenStrip)")
        guard targets.count >= 5 else { return }
        point(app, targets[1]).tap()
        let options = waitForHUD(hud, timeout: 5) { $0.menu == "options" }
        XCTAssertEqual(options.menu, "options", "a tap on Options did not open it: \(lastSeenStrip)")
        // ≡ leaves the menus from Options; once more opens the main menu.
        app.buttons["menuButton"].tap()
        before = waitForHUD(hud, timeout: 5) { $0.menu == "main" || $0.menu == "off" }
        if before.menu == "off" { app.buttons["menuButton"].tap() }
        before = waitForHUD(hud, timeout: 5) { $0.menu == "main" }
        XCTAssertEqual(before.menu, "main", "≡ did not bring the main menu back: \(lastSeenStrip)")
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Adjust Controls is not offered again")
        before = settled(hud)

        // The button: the editor comes up, and the menu heard nothing.
        beginAdjusting(app)
        after = settled(hud)
        XCTAssertEqual(after.menu, "main", "a tap on the button chose a row: \(lastSeenStrip)")
        XCTAssertEqual(after.pointerWrites, before.pointerWrites, "a tap on the button moved the menu's pointer")
        XCTAssertEqual(after.tapWrites, before.tapWrites, "a tap on the button pressed in the menu")
        XCTAssertEqual(after.menuMoves, before.menuMoves, "a tap on the button moved the menu's cursor")
        finishAdjusting(app, hud)
        endSession(app)
    }

    /// Done from a settings screen under Options leaves all of the menu, the
    /// settings screen included: the next ≡ opens the main menu, and its
    /// rows are the main menu's to tap. (Closing only the menu left the
    /// engine steering the settings screen behind a drawn main menu.)
    @MainActor
    func testDoneFromASettingsScreenLeavesAMenuThatWorks() throws {
        let app = launch(warp: true)
        let hud = try startSession(app)
        waitForLevel(hud)
        openMenu(app, hud)
        var state = settled(hud)
        XCTAssertGreaterThanOrEqual(state.targets.count, 5, "the main menu reported no items: \(lastSeenStrip)")
        guard state.targets.count >= 5 else { return }
        let optionsRow = state.targets[1]
        point(app, optionsRow).tap()
        state = waitForHUD(hud, timeout: 5) { $0.menu == "options" && !$0.targets.isEmpty }
        XCTAssertEqual(state.menu, "options", "a tap on Options did not open it: \(lastSeenStrip)")
        guard let first = state.targets.first else { return XCTFail("Options reported no rows: \(lastSeenStrip)") }
        point(app, first).tap()
        state = waitForHUD(hud, timeout: 5) { $0.menu == "setup" }
        XCTAssertEqual(state.menu, "setup", "Options' first row opened no settings screen: \(lastSeenStrip)")

        beginAdjusting(app)
        finishAdjusting(app, hud)

        app.buttons["menuButton"].tap()
        state = waitForHUD(hud, timeout: 5) { $0.menu == "main" }
        XCTAssertEqual(state.menu, "main",
                       "after Done from a settings screen ≡ opened something else: \(lastSeenStrip)")
        point(app, optionsRow).tap()
        state = waitForHUD(hud, timeout: 5) { $0.menu == "options" }
        XCTAssertEqual(state.menu, "options",
                       "a tap on Options in the reopened menu did not open it: \(lastSeenStrip)")
        endSession(app)
    }

    /// Done while a setting is being changed with the buttons is Escape for
    /// that setting too: Helper Dogs (Options, Enemies, the first row), taken
    /// up with USE and moved with the next-weapon button, is a change that
    /// stands only once it is confirmed, and Done must put it back as Escape
    /// does. (Only a slider held by a touch was put back; one changed by
    /// the buttons kept its unconfirmed value, and the value kept for the
    /// cancel was left behind for the next setting cancelled.)
    @MainActor
    func testDoneWhileASettingIsBeingChangedPutsItBack() throws {
        let app = launch(warp: true)
        let hud = try startSession(app)
        waitForLevel(hud)
        openMenu(app, hud)

        /// Options, then Enemies (its seventh row), and the screen once drawn.
        func openEnemies() throws -> SetupProbeState {
            var state = settled(hud)
            XCTAssertGreaterThanOrEqual(state.targets.count, 5, "the main menu reported no items: \(lastSeenStrip)")
            point(app, state.targets[1]).tap()
            state = waitForHUD(hud, timeout: 5) { $0.menu == "options" && $0.targets.count >= 7 }
            XCTAssertEqual(state.menu, "options", "a tap on Options did not open it: \(lastSeenStrip)")
            guard state.targets.count >= 7 else { throw XCTSkip("Options reported fewer than seven rows") }
            point(app, state.targets[6]).tap()
            _ = waitForHUD(hud, timeout: 5) { $0.menu == "setup" }
            Thread.sleep(forTimeInterval: 1.2) // a frame for the rows, a refresh for the probe
            return try XCTUnwrap(app.setupProbeState(), "Enemies did not open: \(lastSeenStrip)")
        }
        func probe(_ timeout: TimeInterval, until condition: (SetupProbeState) -> Bool) -> SetupProbeState? {
            let deadline = Date().addingTimeInterval(timeout)
            while true {
                let now = app.setupProbeState()
                if let now, condition(now) { return now }
                if Date() >= deadline { return now }
                Thread.sleep(forTimeInterval: 0.25)
            }
        }

        let before = try openEnemies()
        let row = try XCTUnwrap(before.items.first, "Enemies reported no rows")
        XCTAssertEqual(row.kind, "T", "the first row of Enemies is not the Helper Dogs slider")
        XCTAssertEqual(before.cursor, 0, "the cursor did not start on Helper Dogs")
        let original = row.value

        app.buttons["useButton"].tap()
        var now = probe(5) { $0.selecting }
        XCTAssertEqual(now?.selecting, true, "USE did not take up Helper Dogs")
        app.buttons["weaponNextButton"].tap()
        now = probe(5) { $0.items.first?.value != original }
        XCTAssertNotEqual(now?.items.first?.value, original, "the next-weapon button did not move Helper Dogs")
        XCTAssertEqual(now?.selecting, true, "Helper Dogs is no longer being changed")

        beginAdjusting(app)
        finishAdjusting(app, hud)

        app.buttons["menuButton"].tap()
        let reopened = waitForHUD(hud, timeout: 5) { $0.menu == "main" }
        XCTAssertEqual(reopened.menu, "main", "≡ did not open Doom's menu after Done: \(lastSeenStrip)")
        let after = try openEnemies()
        XCTAssertEqual(after.items.first?.value, original,
                       "Done kept a change to Helper Dogs that was never confirmed")
        XCTAssertFalse(after.selecting, "Helper Dogs is still being changed after Done")

        // Whatever happened, leave the setting as it was found.
        if let value = after.items.first?.value, value != original {
            app.buttons["useButton"].tap()
            _ = probe(5) { $0.selecting }
            for _ in 0..<abs(value - original) {
                app.buttons[value > original ? "weaponPrevButton" : "weaponNextButton"].tap()
                Thread.sleep(forTimeInterval: 0.4)
            }
            app.buttons["useButton"].tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
        endSession(app)
    }

    // MARK: 3 to 6 and 9 to 11. Adjusting, and play after it

    /// The whole of one visit: while adjusting the game stands still and a
    /// press on FIRE is no press; a drag, a pull of the handle and a pinch
    /// are a step each, which Undo takes back and Redo puts back; the bar
    /// is never over the selected control; and after Done the menu is
    /// closed, the level runs, nothing is held, and FIRE is pressed where
    /// it now is and not where it was.
    @MainActor
    func testAdjustingMovesFireInTheSessionItIsMadeIn() throws {
        wipeAfterwards()
        let app = launch(warp: true)
        let hud = try startSession(app)
        waitForLevel(hud)
        let fire = app.buttons["fireButton"]
        let old = fire.frame
        attachScreenshot(named: "play-before")

        openMenu(app, hud)
        attachScreenshot(named: "adjust-controls-over-the-menu")
        beginAdjusting(app)
        XCTAssertEqual(adjustingMarker(app).value as? String, "menu=undrawn released=0")
        XCTAssertTrue(app.buttons["automapButton"].exists, "MAP is not shown while adjusting")
        XCTAssertEqual(fire.frame.midX, old.midX, accuracy: 1, "FIRE is not drawn where play draws it")
        XCTAssertEqual(fire.frame.midY, old.midY, accuracy: 1, "FIRE is not drawn where play draws it")
        XCTAssertEqual(fire.frame.width, old.width, accuracy: 1, "FIRE is not drawn the size play draws it")
        let undo = app.buttons["layoutEditorUndoButton"], redo = app.buttons["layoutEditorRedoButton"]
        let done = app.buttons["layoutEditorDoneButton"]
        XCTAssertFalse(undo.isEnabled, "there is a step to undo before anything was done")
        attachScreenshot(named: "adjusting-nothing-selected")

        // 3 and 4. A press on FIRE is the editor's: it selects, and the
        // engine hears nothing. The level time does not move.
        let standing = settled(hud)
        fire.press(forDuration: 0.4)
        XCTAssertTrue(app.staticTexts["layoutEditorChipSize"].waitForExistence(timeout: 5),
                      "a touch on FIRE did not select it")
        attachScreenshot(named: "adjusting-fire-selected")
        let stillStanding = settled(hud, after: 2)
        XCTAssertEqual(stillStanding.events, standing.events,
                       "a press on FIRE reached the engine while adjusting: \(lastSeenStrip)")
        XCTAssertEqual(stillStanding.levelTime, standing.levelTime,
                       "the game advanced while adjusting: \(lastSeenStrip)")
        XCTAssertEqual(stillStanding.menu, "main", "the menu that pauses the game is gone: \(lastSeenStrip)")
        XCTAssertFalse(undo.isEnabled, "selecting FIRE is a step to undo")

        // 5 and 6. A drag is one step.
        let window = app.windows.firstMatch.frame
        let move = CGVector(dx: -1.3 * old.width, dy: -1.9 * old.width)
        drag(app, from: centre(old), to: CGPoint(x: old.midX + move.dx, y: old.midY + move.dy))
        let moved = fire.frame
        XCTAssertEqual(moved.midX, old.midX + move.dx, accuracy: 24, "FIRE did not follow the drag")
        XCTAssertEqual(moved.midY, old.midY + move.dy, accuracy: 24, "FIRE did not follow the drag")
        XCTAssertTrue(undo.isEnabled, "a drag left nothing to undo")
        undo.tap()
        XCTAssertEqual(fire.frame.midX, old.midX, accuracy: 1, "Undo did not put FIRE back")
        XCTAssertEqual(fire.frame.midY, old.midY, accuracy: 1, "Undo did not put FIRE back")
        XCTAssertFalse(undo.isEnabled, "one drag was more than one step")
        XCTAssertTrue(redo.isEnabled, "there is nothing to redo after Undo")
        redo.tap()
        XCTAssertEqual(fire.frame.midX, moved.midX, accuracy: 1, "Redo did not move FIRE again")
        XCTAssertEqual(fire.frame.midY, moved.midY, accuracy: 1, "Redo did not move FIRE again")

        // A pull of the handle is one step.
        let handle = app.descendants(matching: .any).matching(identifier: "layoutEditorSizeHandle").firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "the selected control has no handle")
        let grab = centre(handle.frame)
        drag(app, from: grab, to: CGPoint(x: moved.midX + (grab.x - moved.midX) * 1.5,
                                          y: moved.midY + (grab.y - moved.midY) * 1.5))
        let pulled = fire.frame
        XCTAssertGreaterThan(pulled.width, moved.width + 8, "the handle did not make FIRE bigger")
        attachScreenshot(named: "adjusting-fire-resized")
        undo.tap()
        XCTAssertEqual(fire.frame.width, moved.width, accuracy: 1, "one pull of the handle was more than one step")
        XCTAssertEqual(fire.frame.midX, moved.midX, accuracy: 1, "undoing the pull moved FIRE")
        redo.tap()
        XCTAssertEqual(fire.frame.width, pulled.width, accuracy: 1, "Redo did not resize FIRE again")

        // A pinch is one step.
        app.otherElements["liveLayoutEditor"].pinch(withScale: 0.6, velocity: -1)
        let pinched = fire.frame
        XCTAssertLessThan(pinched.width, pulled.width - 4, "a pinch did not make FIRE smaller")
        undo.tap()
        XCTAssertEqual(fire.frame.width, pulled.width, accuracy: 1, "one pinch was more than one step")
        redo.tap()
        XCTAssertEqual(fire.frame.width, pinched.width, accuracy: 1, "Redo did not pinch FIRE again")

        // A drag that ends level with USE, held: the one thin line. One step.
        let use = app.buttons["useButton"].frame
        let level = fire.frame
        dragAndHold(app, from: centre(level), to: CGPoint(x: level.midX, y: use.midY + 3),
                    screenshotNamed: "adjusting-fire-dragged-onto-a-line")
        XCTAssertEqual(fire.frame.midY, use.midY, accuracy: 1, "FIRE was not pulled level with USE")
        undo.tap()
        XCTAssertEqual(fire.frame.midY, level.midY, accuracy: 1, "one held drag was more than one step")
        redo.tap()

        // 10. The bar is not over the selected control: ≡ is beside it, and
        // dragged under where it stands sends it to the bottom.
        let menuControl = app.buttons["menuButton"]
        let menuFrame = menuControl.frame
        point(app, centre(menuFrame)).tap()
        XCTAssertFalse(done.frame.intersects(menuControl.frame), "the bar covers the selected ≡")
        let top = done.frame
        drag(app, from: centre(menuFrame), to: CGPoint(x: top.midX, y: top.midY))
        XCTAssertFalse(done.frame.intersects(menuControl.frame),
                       "the bar covers ≡ after it was dragged under it: \(done.frame) \(menuControl.frame)")
        XCTAssertGreaterThan(done.frame.midY, window.midY, "the bar did not go to the bottom")
        attachScreenshot(named: "adjusting-bar-at-the-bottom")
        undo.tap()
        XCTAssertEqual(menuControl.frame.midX, menuFrame.midX, accuracy: 1, "Undo did not put ≡ back")
        point(app, centre(fire.frame)).tap()
        XCTAssertLessThan(done.frame.midY, window.midY, "the bar did not come back to the top")

        // 11. Done: no menu, and the level runs.
        let left = fire.frame
        let paused = settled(hud)
        XCTAssertEqual(paused.levelTime, standing.levelTime, "the game advanced while adjusting: \(lastSeenStrip)")
        finishAdjusting(app, hud)
        XCTAssertFalse(adjustingMarker(app).exists, "the overlay is still adjusting after Done")
        let running = waitForHUD(hud, timeout: 5) { $0.levelTime > paused.levelTime + 17 }
        XCTAssertGreaterThan(running.levelTime, paused.levelTime, "the level did not run after Done: \(lastSeenStrip)")
        XCTAssertFalse(app.buttons["adjustControlsButton"].exists)
        XCTAssertEqual(fire.frame.midX, left.midX, accuracy: 1, "play does not draw FIRE where Done left it")
        XCTAssertEqual(fire.frame.midY, left.midY, accuracy: 1, "play does not draw FIRE where Done left it")
        XCTAssertEqual(fire.frame.width, left.width, accuracy: 1, "play does not draw FIRE the size Done left it")
        attachScreenshot(named: "play-after")

        // 9. Nothing is held.
        var quiet = settled(hud, after: 1.5)
        XCTAssertEqual(quiet.trigger, 0, accuracy: 0.05, "the trigger is held after Done: \(lastSeenStrip)")
        let quietAgain = settled(hud, after: 1.5)
        XCTAssertEqual(quietAgain.events, quiet.events, "something is still writing to the pad: \(lastSeenStrip)")

        // 5. Where FIRE was is no button now, and where it is, is.
        XCTAssertFalse(left.insetBy(dx: -30, dy: -30).contains(centre(old)),
                       "the drag left FIRE on its old place; the test proves nothing")
        point(app, centre(old)).tap()
        quiet = settled(hud, after: 1.2)
        XCTAssertEqual(quiet.events, quietAgain.events, "a press where FIRE was still fired: \(lastSeenStrip)")
        point(app, centre(left)).press(forDuration: 0.3)
        let fired = waitForHUD(hud, timeout: 3) { $0.events > quiet.events }
        XCTAssertGreaterThan(fired.events, quiet.events, "a press where FIRE now is did nothing: \(lastSeenStrip)")

        // The count the launcher shows after the session: ≡, and the one
        // press of FIRE after Done. The press made while adjusting is not in it.
        endSession(app)
        let presses = app.staticTexts["buttonPressCountLabel"]
        XCTAssertTrue(presses.waitForExistence(timeout: 10), "no press count after the session")
        XCTAssertEqual(presses.label, "buttonPresses: 2",
                       "≡ and one FIRE were pressed; a press made while adjusting must not be counted")
    }

    // MARK: 3 and 9. What was held on entering

    /// A stick held when the editor comes up is let go, with the finger
    /// still down, and nothing is held after Done. The one finger a UI test
    /// has is on the stick, so Adjust Controls is tapped by the test seam.
    @MainActor
    func testAStickHeldOnEnteringIsLetGo() throws {
        let app = launch(warp: true)
        let hud = try startSession(app)
        waitForLevel(hud)
        openMenu(app, hud)
        XCTAssertTrue(app.buttons["adjustControlsButton"].waitForExistence(timeout: 5),
                      "Adjust Controls is not offered over Doom's menu")

        // With the menu up a drag in the stick column is the stick, and
        // steers the menu's cursor for as long as it is held.
        // The seam fires in the middle of a long hold: a slow runner took
        // 1.6 s from this line to the finger going down, and a post made
        // before that finds nothing held.
        let poster = DispatchQueue(label: "adjust-controls-seam")
        poster.asyncAfter(deadline: .now() + 5) {
            notify_post("com.tylervick.waddle.test.adjust-controls")
        }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.62))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.80))
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 9)

        let marker = adjustingMarker(app)
        XCTAssertTrue(marker.waitForExistence(timeout: 5), "the seam did not bring the editor up")
        XCTAssertEqual(marker.value as? String, "menu=undrawn released=1",
                       "the stick held on entering was not let go")
        let before = settled(hud)
        let after = settled(hud, after: 1.5)
        XCTAssertEqual(after.menuMoves, before.menuMoves, "the menu's cursor is still being steered")
        XCTAssertEqual(after.events, before.events, "something is still writing to the pad: \(lastSeenStrip)")

        finishAdjusting(app, hud)
        let quiet = settled(hud, after: 1.5)
        let quietAgain = settled(hud, after: 1.5)
        XCTAssertEqual(quiet.trigger, 0, accuracy: 0.05, "the trigger is held after Done: \(lastSeenStrip)")
        XCTAssertEqual(quietAgain.events, quiet.events, "an axis is still held after Done: \(lastSeenStrip)")
        endSession(app)
    }

    // MARK: 7. What the next launch reads

    /// What Done leaves is what the Settings editor shows after a relaunch.
    @MainActor
    func testWhatDoneLeavesIsWhatTheSettingsEditorShowsAfterARelaunch() throws {
        XCUIDevice.shared.orientation = .portrait
        wipeAfterwards()
        var app = launch(warp: true)
        let hud = try startSession(app)
        waitForLevel(hud)
        let fire = app.buttons["fireButton"]
        let old = fire.frame
        openMenu(app, hud)
        beginAdjusting(app)
        let move = CGVector(dx: -1.2 * old.width, dy: -2.2 * old.width)
        drag(app, from: centre(old), to: CGPoint(x: old.midX + move.dx, y: old.midY + move.dy))
        let left = fire.frame
        XCTAssertEqual(left.midX, old.midX + move.dx, accuracy: 24, "FIRE did not follow the drag")
        finishAdjusting(app, hud)
        endSession(app)
        app.terminate()

        app = launch(warp: true, keepingStore: true)
        try openSettingsEditor(app)
        let editorFire = app.buttons["layoutEditor.fireButton"]
        let shown = editorFire.frame
        attachScreenshot(named: "settings-editor-after-relaunch")
        // By how far FIRE is from its default place, which the two agree on
        // where their safe areas differ. The chip's reset shows the default.
        point(app, centre(shown)).tap()
        let reset = app.buttons["layoutEditorChipReset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "a touch on FIRE did not select it")
        XCTAssertTrue(reset.isEnabled, "the Settings editor shows FIRE as never moved")
        reset.tap()
        let editorDefault = editorFire.frame
        XCTAssertEqual(shown.midX - editorDefault.midX, left.midX - old.midX, accuracy: 2,
                       "the Settings editor does not show FIRE where Done left it")
        XCTAssertEqual(shown.midY - editorDefault.midY, left.midY - old.midY, accuracy: 2,
                       "the Settings editor does not show FIRE where Done left it")
    }

    @MainActor
    private func openSettingsEditor(_ app: XCUIApplication) throws {
        let gear = app.buttons["touchSchemeMenu"]
        XCTAssertTrue(gear.waitForExistence(timeout: 90), "gear missing from the shelf")
        gear.tap()
        let controlFeel = app.buttons["controlFeelButton"]
        scrollTo(controlFeel, in: app)
        controlFeel.tap()
        let edit = app.buttons["editLayoutButton"]
        scrollTo(edit, in: app)
        edit.tap()
        XCTAssertTrue(app.buttons["layoutEditor.fireButton"].waitForExistence(timeout: 10),
                      "the Settings editor never opened")
    }

    // MARK: 8. Turning while adjusting

    /// With the shapes kept apart, turning while adjusting redraws the
    /// controls in the other shape's layout, and a change made sideways is
    /// not in the upright one.
    @MainActor
    func testTurningWhileAdjustingEditsTheOtherShapesLayout() throws {
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        wipeAfterwards()
        // Kept apart, with nothing moved, for this launch only.
        let json = try JSONSerialization.data(withJSONObject: ["separate": true])
        let hex = json.map { String(format: "%02x", $0) }.joined()
        let app = launch(warp: true, arguments: ["-touchOverlayLayouts", "<\(hex)>"])
        let hud = try startSession(app)
        waitForLevel(hud)
        let fire = app.buttons["fireButton"]
        openMenu(app, hud)
        beginAdjusting(app)
        let uprightDefault = fire.frame

        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        XCTAssertTrue(app.buttons["layoutEditorDoneButton"].waitForExistence(timeout: 5),
                      "the editor did not survive the turn")
        XCTAssertTrue(adjustingMarker(app).exists, "the overlay stopped adjusting on the turn")
        let sidewaysDefault = fire.frame
        attachScreenshot(named: "adjusting-sideways")

        // Moved sideways.
        let move = CGVector(dx: -1.6 * sidewaysDefault.width, dy: -1.2 * sidewaysDefault.width)
        drag(app, from: centre(sidewaysDefault),
             to: CGPoint(x: sidewaysDefault.midX + move.dx, y: sidewaysDefault.midY + move.dy))
        let sidewaysMoved = fire.frame
        XCTAssertEqual(sidewaysMoved.midX, sidewaysDefault.midX + move.dx, accuracy: 24,
                       "FIRE did not follow the drag sideways")
        attachScreenshot(named: "adjusting-sideways-fire-selected")
        let handle = app.descendants(matching: .any).matching(identifier: "layoutEditorSizeHandle").firstMatch
        if handle.waitForExistence(timeout: 5) {
            let grab = centre(handle.frame)
            drag(app, from: grab, to: CGPoint(x: sidewaysMoved.midX + (grab.x - sidewaysMoved.midX) * 1.4,
                                              y: sidewaysMoved.midY + (grab.y - sidewaysMoved.midY) * 1.4))
            attachScreenshot(named: "adjusting-sideways-fire-resized")
            app.buttons["layoutEditorUndoButton"].tap()
        }
        let use = app.buttons["useButton"].frame
        dragAndHold(app, from: centre(sidewaysMoved), to: CGPoint(x: sidewaysMoved.midX, y: use.midY + 3),
                    screenshotNamed: "adjusting-sideways-fire-dragged-onto-a-line")
        app.buttons["layoutEditorUndoButton"].tap()
        XCTAssertEqual(fire.frame.midY, sidewaysMoved.midY, accuracy: 1, "Undo did not take the held drag back")

        // Upright again: FIRE is where the upright layout has it, untouched.
        XCUIDevice.shared.orientation = .portrait
        try requireTurn(toLandscape: false, in: app)
        XCTAssertEqual(fire.frame.midX, uprightDefault.midX, accuracy: 1,
                       "a change made sideways is in the upright layout")
        XCTAssertEqual(fire.frame.midY, uprightDefault.midY, accuracy: 1,
                       "a change made sideways is in the upright layout")
        XCTAssertTrue(app.buttons["layoutEditorUndoButton"].isEnabled, "the turn emptied Undo")

        // And sideways it is still where it was left, in play after Done.
        XCUIDevice.shared.orientation = .landscapeLeft
        try requireTurn(toLandscape: true, in: app)
        XCTAssertEqual(fire.frame.midX, sidewaysMoved.midX, accuracy: 1, "the sideways layout lost its change")
        finishAdjusting(app, hud)
        XCTAssertEqual(fire.frame.midX, sidewaysMoved.midX, accuracy: 1,
                       "play does not draw FIRE where Done left it sideways")
        XCTAssertEqual(fire.frame.midY, sidewaysMoved.midY, accuracy: 1,
                       "play does not draw FIRE where Done left it sideways")
        openMenu(app, hud)
        XCTAssertTrue(app.buttons["adjustControlsButton"].waitForExistence(timeout: 5),
                      "Adjust Controls is not offered sideways")
        attachScreenshot(named: "adjust-controls-over-the-menu-sideways")
        endSession(app)
    }

    @MainActor
    private func requireTurn(toLandscape landscape: Bool, in app: XCUIApplication) throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let window = app.windows.firstMatch.frame
            if landscape == (window.width > window.height) {
                Thread.sleep(forTimeInterval: 2)
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw XCTSkip("the interface never turned; this simulator cannot test a turn")
    }
}
