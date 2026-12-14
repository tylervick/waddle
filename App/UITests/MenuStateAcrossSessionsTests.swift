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

    // MARK: - Issue #576: the episode menu lists the map set's episodes first

    /// A map set that adds an episode through `UMAPINFO` (SIGIL is the one
    /// players meet) had its entry appended after the base game's four, so
    /// the first row of "Which Episode?" started the base game's E1M1, with
    /// nothing of the game the player opened. Moving the cursor is not
    /// enough: on touch a tap chooses the row it lands on. `M_Init`
    /// (`MN_OrderEpisodesForMapSet` in `Engine/woof/src/mn_menu.c`,
    /// `WOOF_IOS`) now lists the rows the game's map set supplies first and
    /// the rest below, in upstream's order.
    ///
    /// The debug HUD's menu segment (`WoofIOS_DebugMenuState`) says what each
    /// row starts (`ep=`), where the rows are (`tgt=`) and which level is
    /// being played (`map=`); the cursor is `menu=` in the input segment.
    ///
    /// Session 1 is "SIGIL with SIGIL II attached, and an add-on that
    /// replaces E2M1": the stand-in map set adds E5M1 as an episode and is
    /// the game; a second file, loaded after it, adds E6M1 as an episode and
    /// carries an E2M1 marker. Only the game's own episode moves up. The
    /// test then taps the first row and the second by touch and reads which
    /// level each starts. Session 2, in the same launch, is Freedoom Phase 1
    /// alone and must be upstream's menu: the order is made per session.
    @MainActor
    func testEpisodeMenuListsTheMapSetsOwnEpisodeFirst() throws {
        // The stand-in is imported as a game of its own; do not leave it on
        // the shelf for the classes that run after this one.
        addTeardownBlock {
            // A test that fails inside its session leaves it up, and this
            // launch would then terminate the app mid-session (issue #646).
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
        let playable = try Self.freedoomMapLumps()
        let mapSet = Self.pwad([("E5M1", playable)], umapinfo: """
            MAP E5M1
            {
                levelname = "Stand-in"
                episode = "M_EPI5", "Stand-in Episode", "s"
            }
            """)
        // No map of this file is entered: its markers are all it needs.
        let attached = Self.pwad([("E6M1", []), ("E2M1", [])], umapinfo: """
            MAP E6M1
            {
                levelname = "Attached"
                episode = "M_EPI6", "Attached Episode", "a"
            }
            """)
        let app = launchOnACleanShelf([
            "WADDLE_FORCE_TOUCH_OVERLAY": "1",
            "WADDLE_TEST_LOOSE_FILE_NAME": "\(Self.episodeFiveName).wad",
            "WADDLE_TEST_LOOSE_FILE": mapSet.base64EncodedString(),
            "WADDLE_TEST_ZIP_1": Self.zip("attached.wad", attached),
        ], arguments: ["-debugHUD", "YES"])
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        // The loose file is adopted after the first frame, so the tile takes
        // a moment; it is paired with Freedoom Phase 1, the only doom1 base.
        let tile = app.buttons["game-\(Self.episodeFiveName)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 60),
                      "the stand-in map set never became a game on the shelf")

        let hud = try startSession(app, tile: tile, name: "e1-map-set")
        var menu = try openNewGame(app, hud, name: "e1-map-set")
        XCTAssertEqual(Self.field("ep", in: menu), "E5M1|E1M1|E2M1|E3M1|E4M1|E6M1",
                       "the map set's own episode goes first; the base game's four and the attached file's stay in upstream's order: \(menu)")
        XCTAssertEqual(Self.field("menu", in: menu), "0", "the cursor stays on the first row: \(menu)")
        XCTAssertEqual(try chooseEpisode(app, hud, row: 0, expecting: "E5M1", from: menu), "E5M1",
                       "a touch on the first row must start the map set's episode")
        menu = try openNewGame(app, hud, name: "e1-map-set-again")
        XCTAssertEqual(try chooseEpisode(app, hud, row: 1, expecting: "E1M1", from: menu), "E1M1",
                       "a touch on the second row must start the base game's first episode")
        endSession(app, name: "e1-map-set")

        _ = try startSession(app, tile: app.buttons["playFreedoom1"], name: "e2-base-game-after")
        menu = try openNewGame(app, hud, name: "e2-base-game-after")
        XCTAssertEqual(Self.field("ep", in: menu), "E1M1|E2M1|E3M1|E4M1",
                       "a base game played after the map set has its own four episodes in order: \(menu)")
        XCTAssertEqual(Self.field("menu", in: menu), "0", "and opens on the first: \(menu)")
        endSession(app, name: "e2-base-game-after")
    }

    /// The other shapes a map set comes in, each loaded over Freedoom through
    /// the `WADDLE_TEST_ZIP_<n>` seam, where it is the session's first file
    /// with a map and so its map set:
    ///
    /// 1. No `UMAPINFO`, episode 3 replaced in place (SIGIL's "compat" WAD):
    ///    Inferno's row goes first and still starts E3M1; the next row starts
    ///    E1M1. This is the path where the engine takes the row for the
    ///    episode, so both are started by touch.
    /// 2. A megawad replacing every episode: nothing to move.
    /// 3. A `UMAPINFO` that clears the list and then names a base-game map
    ///    before one of its own: its own goes first.
    /// 4. The Doom II family: New Game goes straight to the skill menu.
    @MainActor
    func testEpisodeOrderForOtherKindsOfMapSet() throws {
        let playable = try Self.freedoomMapLumps()
        let compat = Self.pwad([("E3M1", playable)], umapinfo: nil)
        let megawad = Self.pwad([("E1M1", []), ("E2M1", []), ("E3M1", []), ("E4M1", [])], umapinfo: nil)
        let cleared = Self.pwad([("E2M1", [])], umapinfo: """
            MAP E1M1
            {
                episode = clear
                episode = "M_EPIA", "Base Game Map", "b"
            }
            MAP E2M1
            {
                episode = "M_EPIB", "Map Set Map", "m"
            }
            """)
        let doom2 = Self.pwad([("MAP01", [])], umapinfo: nil)
        let app = launchOnACleanShelf([
            "WADDLE_FORCE_TOUCH_OVERLAY": "1",
            "WADDLE_TEST_ZIP_1": Self.zip("compat.wad", compat),
            "WADDLE_TEST_ZIP_2": Self.zip("megawad.wad", megawad),
            "WADDLE_TEST_ZIP_3": Self.zip("cleared.wad", cleared),
            "WADDLE_TEST_ZIP_4": Self.zip("doom2.wad", doom2),
        ], arguments: ["-debugHUD", "YES"])
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }
        let phase1 = app.buttons["playFreedoom1"]
        let phase2 = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'"))
            .firstMatch

        let hud = try startSession(app, tile: phase1, name: "o1-compat")
        var menu = try openNewGame(app, hud, name: "o1-compat")
        XCTAssertEqual(Self.field("ep", in: menu), "E3M1|E1M1|E2M1|E4M1",
                       "an episode replaced in place goes first: \(menu)")
        XCTAssertEqual(Self.field("menu", in: menu), "0", "the cursor stays on the first row: \(menu)")
        XCTAssertEqual(try chooseEpisode(app, hud, row: 0, expecting: "E3M1", from: menu), "E3M1",
                       "a touch on the first row must start the replaced episode")
        menu = try openNewGame(app, hud, name: "o1-compat-again")
        XCTAssertEqual(try chooseEpisode(app, hud, row: 1, expecting: "E1M1", from: menu), "E1M1",
                       "a touch on the second row must start the base game's first episode")
        endSession(app, name: "o1-compat")

        _ = try startSession(app, tile: phase1, name: "o2-megawad")
        menu = try openNewGame(app, hud, name: "o2-megawad")
        XCTAssertEqual(Self.field("ep", in: menu), "E1M1|E2M1|E3M1|E4M1",
                       "a map set that replaces every episode leaves the order alone: \(menu)")
        endSession(app, name: "o2-megawad")

        _ = try startSession(app, tile: phase1, name: "o3-cleared")
        menu = try openNewGame(app, hud, name: "o3-cleared")
        XCTAssertEqual(Self.field("ep", in: menu), "E2M1|E1M1",
                       "after `episode = clear` the map set's own entry still goes before a base-game one: \(menu)")
        endSession(app, name: "o3-cleared")

        _ = try startSession(app, tile: phase2, name: "o4-doom2")
        menu = try openNewGame(app, hud, name: "o4-doom2", expecting: "skill")
        XCTAssertEqual(Self.field("ep", in: menu), "-", "the Doom II family has no episode menu: \(menu)")
        endSession(app, name: "o4-doom2")
    }

    private static let episodeFiveName = "episode5"

    // MARK: Stand-in map sets

    /// One lump of a WAD.
    typealias Lump = (name: String, data: Data)

    /// A PWAD holding `maps`, each a marker followed by its lumps, and then
    /// `UMAPINFO` if given. A map with no lumps is the marker alone: enough
    /// for the app to call the file a map set and for the engine to say which
    /// file a map comes from, and never entered by these tests (Freedoom's
    /// demos play E1M6, E2M4, E3M9 and E4M6, and MAP03, 10, 22 and 23).
    static func pwad(_ maps: [(marker: String, lumps: [Lump])], umapinfo: String?) -> Data {
        var lumps: [Lump] = []
        for map in maps {
            lumps.append((map.marker, Data()))
            lumps += map.lumps
        }
        if let umapinfo { lumps.append(("UMAPINFO", Data((umapinfo + "\n").utf8))) }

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

    /// The ten lumps of a real map, for a stand-in map a test enters: those
    /// of Freedoom Phase 1's E2M8, its smallest (38 KB), read from the copy
    /// the test bundle carries.
    static func freedoomMapLumps(of marker: String = "E2M8") throws -> [Lump] {
        let url = try XCTUnwrap(Bundle(for: MenuStateAcrossSessionsTests.self)
            .url(forResource: "freedoom1", withExtension: "wad"),
            "the UI test bundle carries no freedoom1.wad (run `mise run bootstrap`)")
        let wad = try Data(contentsOf: url, options: .mappedIfSafe)
        func le32(_ at: Int) -> Int {
            Int(wad[wad.startIndex + at..<wad.startIndex + at + 4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        }
        let count = le32(4), table = le32(8)
        var entries: [(name: String, position: Int, size: Int)] = []
        for i in 0..<count {
            let base = table + i * 16
            let name = String(decoding: wad[base + 8..<base + 16].prefix { $0 != 0 }, as: UTF8.self)
            entries.append((name, le32(base), le32(base + 4)))
        }
        let start = try XCTUnwrap(entries.firstIndex { $0.name == marker }, "\(marker) is not in freedoom1.wad")
        let lumps = entries[(start + 1)...].prefix(10).map { entry -> Lump in
            (entry.name, Data(wad[entry.position..<entry.position + entry.size]))
        }
        XCTAssertEqual(lumps.map(\.name), ["THINGS", "LINEDEFS", "SIDEDEFS", "VERTEXES", "SEGS",
                                           "SSECTORS", "NODES", "SECTORS", "REJECT", "BLOCKMAP"],
                       "\(marker) in freedoom1.wad is not the ten map lumps this stand-in copies")
        return lumps
    }

    private static func zip(_ name: String, _ wad: Data) -> String {
        SessionStartStateTests.storedZip(name: name, data: wad).base64EncodedString()
    }

    // MARK: Driving the menu by touch

    private struct MenuStepFailed: Error { let what: String }

    /// Plays `tile` and waits for the session to reach its title with the
    /// overlay's pad in the engine's hands; the menu button does nothing
    /// before that.
    @MainActor
    private func startSession(_ app: XCUIApplication, tile: XCUIElement, name: String,
                              file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing", file: file, line: line)
        tile.tap()
        XCTAssertTrue(app.staticTexts["engineExitLabel"].waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", file: file, line: line)
        let hud = app.staticTexts["sessionDebugHUD"]
        XCTAssertTrue(hud.waitForExistence(timeout: 30), "\(name): debug HUD never appeared", file: file, line: line)
        let strip = waitForStrip(hud, timeout: 30) { $0.contains(" virtual ") && Self.field("cm", in: $0) == "off" }
        guard Self.field("cm", in: strip) == "off", strip.contains(" virtual ") else {
            throw MenuStepFailed(what: "\(name): the session never reached its title: \(strip)")
        }
        return hud
    }

    /// ≡, then a touch on New Game, the main menu's first row. Returns the
    /// HUD once `menu` (the episode menu unless told otherwise) is up with
    /// its rows placed, and attaches a picture of it.
    @MainActor
    private func openNewGame(_ app: XCUIApplication, _ hud: XCUIElement, name: String,
                             expecting menu: String = "epi") throws -> String {
        app.buttons["menuButton"].tap()
        var strip = waitForStrip(hud, timeout: 10) { Self.field("cm", in: $0) == "main" && !Self.rows(in: $0).isEmpty }
        guard Self.field("cm", in: strip) == "main", let newGame = Self.rows(in: strip).first else {
            throw MenuStepFailed(what: "\(name): the main menu never opened: \(strip)")
        }
        tap(app, newGame)
        strip = waitForStrip(hud, timeout: 10) { Self.field("cm", in: $0) == menu && !Self.rows(in: $0).isEmpty }
        attach(name: "\(name)-new-game")
        let stripAttachment = XCTAttachment(string: strip)
        stripAttachment.name = "\(name)-hud"
        stripAttachment.lifetime = .keepAlways
        add(stripAttachment)
        // Stop here rather than report rows from some other menu.
        guard Self.field("cm", in: strip) == menu else {
            throw MenuStepFailed(what: "\(name): New Game did not open the \(menu) menu: \(strip)")
        }
        return strip
    }

    /// Touches row `row` of the episode menu in `menu`, then the first skill,
    /// and returns the level the HUD then reports. It waits for `expected`,
    /// not for any level: a level is already up on the second call, and the
    /// title's demos pass through other maps.
    @MainActor
    private func chooseEpisode(_ app: XCUIApplication, _ hud: XCUIElement, row: Int,
                               expecting expected: String, from menu: String) throws -> String? {
        let rows = Self.rows(in: menu)
        guard row < rows.count else { throw MenuStepFailed(what: "no row \(row) in the episode menu: \(menu)") }
        tap(app, rows[row])
        var strip = waitForStrip(hud, timeout: 10) { Self.field("cm", in: $0) == "skill" && !Self.rows(in: $0).isEmpty }
        guard Self.field("cm", in: strip) == "skill", let skill = Self.rows(in: strip).first else {
            throw MenuStepFailed(what: "row \(row) did not open the skill menu: \(strip)")
        }
        tap(app, skill)
        strip = waitForStrip(hud, timeout: 45) { Self.field("map", in: $0) == expected }
        attach(name: "row-\(row)-started")
        return Self.field("map", in: strip)
    }

    /// Lets the held autoquit end the session and requires a clean exit.
    @MainActor
    private func endSession(_ app: XCUIApplication, name: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        releaseAutoquit()
        let exitLabel = app.staticTexts["engineExitLabel"]
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", file: file, line: line)
        XCTAssertEqual(exitLabel.label, "Engine exited: 0",
                       "\(name): engine exit code was not 0", file: file, line: line)
    }

    @MainActor
    private func tap(_ app: XCUIApplication, _ point: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    /// One `key=value` field of the debug HUD, whichever segment it is in.
    /// Good for values without spaces, which is all these tests read.
    static func field(_ key: String, in strip: String) -> String? {
        for token in strip.split(whereSeparator: { $0 == " " || $0 == "\n" }) where token.hasPrefix("\(key)=") {
            return String(token.dropFirst(key.count + 1))
        }
        return nil
    }

    /// The current menu's row centres (`tgt=`), top to bottom, as window
    /// points. The HUD wraps its text, so the field can be broken by a line
    /// end; it is the last field and runs to the end of the strip.
    static func rows(in strip: String) -> [CGPoint] {
        guard let start = strip.range(of: "tgt=") else { return [] }
        let value = strip[start.upperBound...].filter { !$0.isWhitespace }
        return value.split(separator: "|").compactMap { pair in
            let xy = pair.split(separator: ",")
            guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]) else { return nil }
            return CGPoint(x: x, y: y)
        }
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
