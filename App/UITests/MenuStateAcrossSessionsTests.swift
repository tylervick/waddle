import XCTest

/// Investigation harness for cross-session menu state.
///
/// `WoofIOS_Run` runs `D_DoomMain` more than once per process, but the menu
/// tables in `Engine/woof/src/mn_menu.c` are static C globals that `M_Init`
/// mutates in place per session (`MainDef.numitems--`, `MainDef.y += 8`,
/// `MainMenu[readthis] = MainMenu[quitdoom]`, `EpiDef.numitems--`) and never
/// restores. Every commercial session (Freedoom Phase 2) therefore shortens
/// and shifts the main menu for every later session, of any game.
///
/// This test captures the main menu (and, for Phase 1, the episode menu) as
/// screenshot attachments across four in-process sessions so the drift can be
/// seen: Phase 1 fresh, Phase 2 twice, Phase 1 again.
final class MenuStateAcrossSessionsTests: XCTestCase {

    private let autoquitSeconds = 16.0

    /// Every case here addresses the Freedoom tiles on the shelf, so each
    /// starts from a wiped store (issue #355). Without that, a game an
    /// earlier class left with a resumable save is the shelf's Continue hero
    /// and has no tile: `LegacySaveLoadTests` runs immediately before this
    /// class and installs exactly such a save for Freedoom Phase 1, which
    /// made `playFreedoom1` vanish for the two cases that tap it.
    private func launchOnACleanShelf(_ environment: [String: String] = [:],
                                     arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "\(Int(autoquitSeconds))"
        app.holdAutoquit()
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        return app
    }

    @MainActor
    func testMenuScreensAcrossPhase1Phase2Phase2Phase1() throws {
        let app = launchOnACleanShelf(["WADDLE_FORCE_TOUCH_OVERLAY": "1"])
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        let phase1 = app.buttons["playFreedoom1"]
        let phase2 = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'"))
            .firstMatch

        capture(app, tile: phase1, name: "1-phase1-fresh", openEpisodes: true)
        capture(app, tile: phase2, name: "2-phase2-first", openEpisodes: false)
        capture(app, tile: phase2, name: "3-phase2-second", openEpisodes: false)
        capture(app, tile: phase1, name: "4-phase1-after-two-phase2", openEpisodes: true)
    }

    /// Companion probe for what the Revyl device run showed: with the touch
    /// overlay NOT forced (the shipping state when a keyboard or gamepad is
    /// reported), the only way into the in-game menu is SDL's own
    /// touch-to-mouse path, and any mouse button on the title/demo screen
    /// opens the menu. On the device run that worked in session 1 and did
    /// nothing in session 2. This does the same two sessions in the
    /// simulator and attaches what the tap produced each time.
    @MainActor
    func testSdlTouchOpensMenuOnSecondSession() throws {
        let app = launchOnACleanShelf()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        let phase2 = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'"))
            .firstMatch
        let exitLabel = app.staticTexts["engineExitLabel"]

        for session in 1...2 {
            let name = "sdl-touch-session\(session)"
            XCTAssertTrue(phase2.waitForExistence(timeout: 30), "\(name): tile missing")
            let start = Date()
            phase2.tap()
            XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                          "\(name): previous exit label never cleared")
            Thread.sleep(forTimeInterval: 7)
            attach(name: "\(name)-before-tap")
            // Middle of the screen: inside the engine's viewport in portrait,
            // away from every overlay control position.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1.5)
            attach(name: "\(name)-after-tap")
            releaseAutoquit()
            XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                          "\(name): engine never returned to the launcher")
            XCTAssertEqual(exitLabel.label, "Engine exited: 0", "\(name): exit code")
            let elapsed = Date().timeIntervalSince(start)
            XCTAssertGreaterThanOrEqual(elapsed, autoquitSeconds - 1.0,
                "\(name): session died before its autoquit window (\(elapsed)s)")
        }
    }

    /// Plays a tile for one autoquit window, opens the in-game menu via the
    /// overlay's menu button, and attaches what the engine drew.
    @discardableResult
    private func capture(_ app: XCUIApplication, tile: XCUIElement, name: String,
                         openEpisodes: Bool,
                         file: StaticString = #filePath, line: UInt = #line) -> String? {
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing",
                      file: file, line: line)
        let exitLabel = app.staticTexts["engineExitLabel"]
        let start = Date()
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", file: file, line: line)

        let menuButton = app.buttons["menuButton"]
        XCTAssertTrue(menuButton.waitForExistence(timeout: 30),
                      "\(name): overlay menu button missing", file: file, line: line)
        // Let the engine reach the title screen before opening the menu.
        Thread.sleep(forTimeInterval: 6)
        menuButton.tap()
        Thread.sleep(forTimeInterval: 1.5)
        attach(name: "\(name)-main-menu")

        if openEpisodes {
            // The cursor rests on New Game; USE is the menu confirm button.
            app.buttons["useButton"].tap()
            Thread.sleep(forTimeInterval: 1.5)
            attach(name: "\(name)-episodes")
        }

        releaseAutoquit()
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", file: file, line: line)
        XCTAssertEqual(exitLabel.label, "Engine exited: 0",
                       "\(name): engine exit code was not 0", file: file, line: line)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, autoquitSeconds - 1.0,
            "\(name): session died before its autoquit window (\(elapsed)s)",
            file: file, line: line)

        // Debug-only telemetry: the menu tables as the *next* session will
        // inherit them (WADDLE_DEBUG_MENU_GEOMETRY, see ContentView).
        let geometry = app.staticTexts["menuGeometryLabel"]
        return geometry.waitForExistence(timeout: 5) ? geometry.label : nil
    }

    /// The regression test for issue #253: every session must start from the
    /// pristine menu tables, whatever ran before it in the same process.
    ///
    /// Reads the tables through the debug label after each session; the
    /// statics outlive the session, so what the label shows is exactly what
    /// the next session inherits. Before the fix, each Phase 2 session takes
    /// one entry off the main menu and one episode off Phase 1, so the label
    /// after session 4 reads main=4 / epi=2 instead of main=6 / epi=4.
    @MainActor
    func testMenuTablesAreRestoredForEachSession() throws {
        let app = launchOnACleanShelf(["WADDLE_FORCE_TOUCH_OVERLAY": "1",
                                       "WADDLE_DEBUG_MENU_GEOMETRY": "1"])
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        let phase1 = app.buttons["playFreedoom1"]
        let phase2 = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'"))
            .firstMatch

        let afterPhase1Fresh = capture(app, tile: phase1, name: "g1-phase1-fresh", openEpisodes: false)
        let afterPhase2First = capture(app, tile: phase2, name: "g2-phase2-first", openEpisodes: false)
        let afterPhase2Second = capture(app, tile: phase2, name: "g3-phase2-second", openEpisodes: false)
        let afterPhase1Again = capture(app, tile: phase1, name: "g4-phase1-after-two-phase2", openEpisodes: false)

        // Every session must report, or an equality below could pass on
        // nil == nil without testing anything.
        XCTAssertNotNil(afterPhase1Fresh, "menuGeometryLabel never appeared after session 1")
        XCTAssertNotNil(afterPhase2First, "menuGeometryLabel never appeared after session 2")
        XCTAssertNotNil(afterPhase2Second, "menuGeometryLabel never appeared after session 3")
        XCTAssertNotNil(afterPhase1Again, "menuGeometryLabel never appeared after session 4")

        // Absolute values for a retail IWAD on a fresh process: six main-menu
        // entries at y=64, four episodes (mn_menu.c MainDef / EpiDef). The
        // label ends with the big-font lump priority, whose value is whatever
        // the WAD list gives it; the equalities below are what pin it.
        XCTAssertTrue((afterPhase1Fresh ?? "").hasPrefix("main=6@64 epi=4@63"),
                      "fresh Phase 1 tables are not the pristine ones: \(afterPhase1Fresh ?? "nil")")
        // A commercial session edits the tables for itself: five entries,
        // eight pixels lower, one episode fewer.
        XCTAssertTrue((afterPhase2First ?? "").hasPrefix("main=5@72 epi=3@63"),
                      "first Phase 2 tables are not the commercial edit of pristine ones: \(afterPhase2First ?? "nil")")
        // The second commercial session must see exactly the same edits, not
        // the edits applied twice, and the same big-font priority: the lump
        // priority counter in w_wad.c restarts with the WAD list.
        XCTAssertEqual(afterPhase2Second, afterPhase2First,
                       "second Phase 2 session inherited the first one's menu edits")
        // And a retail session after any number of commercial ones must get
        // the pristine tables back.
        XCTAssertEqual(afterPhase1Again, afterPhase1Fresh,
                       "Phase 1 after two Phase 2 sessions inherited their menu edits")
    }

    // MARK: - Issue #576: where the episode menu opens

    /// A map set that adds an episode through `UMAPINFO` (SIGIL is the one
    /// players meet) gets its entry appended after the base game's four, and
    /// upstream opens "Which Episode?" on the first of those: the entry under
    /// the cursor starts the base game's E1M1, with nothing of the game the
    /// player opened. `M_Init` (`Engine/woof/src/mn_menu.c`, `WOOF_IOS`) now
    /// rests the cursor on the first entry whose first map does not come
    /// from the IWAD.
    ///
    /// Session 1 plays a stand-in built here over Freedoom Phase 1 and must
    /// open the menu on entry 5 of 5. Session 2, in the same launch, plays
    /// Freedoom Phase 1 alone and must open it on entry 1 of 4: the choice is
    /// made per session and must not carry over (`MN_ResetMenuTables`).
    ///
    /// The cursor is the `menu=` field of the debug HUD's input segment
    /// (`WoofIOS_DebugInputState`: `itemOn` while a menu is up); `cm=` and
    /// the item centres in `tgt=` come from `WoofIOS_DebugMenuState`.
    @MainActor
    func testEpisodeMenuOpensOnTheMapSetsOwnEpisode() throws {
        // The stand-in is imported as a game of its own; do not leave it on
        // the shelf for the classes that run after this one.
        addTeardownBlock {
            let cleanup = XCUIApplication()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
        let app = launchOnACleanShelf([
            "WADDLE_FORCE_TOUCH_OVERLAY": "1",
            "WADDLE_TEST_LOOSE_FILE_NAME": "\(Self.episodeFiveName).wad",
            "WADDLE_TEST_LOOSE_FILE": Self.episodeFivePWAD().base64EncodedString(),
        ], arguments: ["-debugHUD", "YES"])
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        // The loose file is adopted after the first frame, so the tile takes
        // a moment; it is paired with Freedoom Phase 1, the only doom1 base.
        let mapSet = app.buttons["game-\(Self.episodeFiveName)"]
        XCTAssertTrue(mapSet.waitForExistence(timeout: 60),
                      "the stand-in map set never became a game on the shelf")

        let added = try episodeMenu(app, tile: mapSet, name: "e1-map-set")
        XCTAssertEqual(added.entries, 5,
                       "the map set's episode should be a fifth entry after Freedoom's four: \(added.strip)")
        XCTAssertEqual(added.cursor, 4,
                       "the episode menu should open on the map set's own episode, the fifth entry: \(added.strip)")

        let base = try episodeMenu(app, tile: app.buttons["playFreedoom1"], name: "e2-base-game-after")
        XCTAssertEqual(base.entries, 4,
                       "Freedoom Phase 1 alone has four episodes: \(base.strip)")
        XCTAssertEqual(base.cursor, 0,
                       "a base game played after the map set must open on its own first episode: \(base.strip)")
    }

    private static let episodeFiveName = "episode5"

    /// A PWAD that adds a fifth episode the way SIGIL does: an `E5M1` map
    /// marker and a `UMAPINFO` whose `E5M1` entry carries one `episode` line.
    /// The map is the marker alone. Nothing here enters it: the test stops at
    /// the episode menu, and the menu asks only which file the marker lump
    /// comes from. Freedoom has no `M_EPI5` patch, so the entry is drawn from
    /// its text.
    static func episodeFivePWAD() -> Data {
        let umapinfo = Data("""
            MAP E5M1
            {
                levelname = "Stand-in"
                episode = "M_EPI5", "Stand-in Episode", "s"
            }

            """.utf8)
        let lumps: [(name: String, data: Data)] = [("E5M1", Data()), ("UMAPINFO", umapinfo)]

        func le32(_ value: Int) -> Data {
            withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) }
        }
        var body = Data()
        var directory = Data()
        for lump in lumps {
            directory += le32(12 + body.count) + le32(lump.data.count)
            directory += Data(lump.name.utf8) + Data(count: 8 - lump.name.utf8.count)
            body += lump.data
        }
        return Data("PWAD".utf8) + le32(lumps.count) + le32(12 + body.count) + body + directory
    }

    /// Plays `tile`, opens New Game, and reads how many entries the episode
    /// menu has and which one the cursor is on, then lets the session end and
    /// requires a clean exit.
    @MainActor
    private func episodeMenu(_ app: XCUIApplication, tile: XCUIElement, name: String,
                             file: StaticString = #filePath, line: UInt = #line) throws
        -> (entries: Int, cursor: Int?, strip: String) {
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing", file: file, line: line)
        let exitLabel = app.staticTexts["engineExitLabel"]
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", file: file, line: line)

        let hud = app.staticTexts["sessionDebugHUD"]
        XCTAssertTrue(hud.waitForExistence(timeout: 30), "\(name): debug HUD never appeared", file: file, line: line)
        // The engine holds the overlay's pad once it is up; the menu button
        // does nothing before that.
        var strip = waitForStrip(hud, timeout: 30) { $0.contains(" virtual ") && Self.field("cm", in: $0) == "off" }
        XCTAssertEqual(Self.field("cm", in: strip), "off", "\(name): the session never reached its title: \(strip)",
                       file: file, line: line)

        app.buttons["menuButton"].tap()
        strip = waitForStrip(hud, timeout: 10) { Self.field("cm", in: $0) == "main" }
        XCTAssertEqual(Self.field("cm", in: strip), "main", "\(name): the main menu never opened: \(strip)",
                       file: file, line: line)
        // The cursor rests on New Game; USE is the menu confirm button.
        app.buttons["useButton"].tap()
        // Item centres are set as the menu draws, so wait for them too.
        strip = waitForStrip(hud, timeout: 10) {
            Self.field("cm", in: $0) == "epi" && !(Self.field("tgt", in: $0) ?? "").isEmpty
        }
        attach(name: "\(name)-episodes")
        let stripAttachment = XCTAttachment(string: strip)
        stripAttachment.name = "\(name)-hud"
        stripAttachment.lifetime = .keepAlways
        add(stripAttachment)
        // Stop here rather than report a cursor from some other menu.
        guard Self.field("cm", in: strip) == "epi" else {
            releaseAutoquit()
            throw EpisodeMenuNeverOpened(strip: "\(name): \(strip)")
        }
        let entries = (Self.field("tgt", in: strip) ?? "").split(separator: "|").count
        let cursor = Self.field("menu", in: strip).flatMap { Int($0) }

        releaseAutoquit()
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", file: file, line: line)
        XCTAssertEqual(exitLabel.label, "Engine exited: 0",
                       "\(name): engine exit code was not 0", file: file, line: line)
        return (entries, cursor, strip)
    }

    private struct EpisodeMenuNeverOpened: Error { let strip: String }

    /// One `key=value` field of the debug HUD, whichever segment it is in.
    /// Good for values without spaces, which is all this test reads.
    static func field(_ key: String, in strip: String) -> String? {
        for token in strip.split(whereSeparator: { $0 == " " || $0 == "\n" }) where token.hasPrefix("\(key)=") {
            return String(token.dropFirst(key.count + 1))
        }
        return nil
    }

    @MainActor
    private func waitForStrip(_ hud: XCUIElement, timeout: TimeInterval,
                              until condition: (String) -> Bool) -> String {
        let deadline = Date().addingTimeInterval(timeout)
        var strip = labelIfPresent(hud) ?? ""
        while !condition(strip) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            if let now = labelIfPresent(hud) { strip = now }
        }
        return strip
    }

    private func attach(name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
