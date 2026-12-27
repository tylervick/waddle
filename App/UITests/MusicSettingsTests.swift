import XCTest

/// Issue #611: Settings > Music chooses the synth and SoundFont, through
/// `woof.cfg`, the engine's own file.
///
/// Each test gives the app and the engine one config file of its own
/// (`WADDLE_TEST_ENGINE_CONFIG`, a new name per test, so it starts absent and
/// never reaches `woof.cfg` or another test), writes the engine's saved
/// device into it at launch as the engine would (`WADDLE_TEST_SAVED_MIDI_PLAYER`),
/// and hands the app SoundFonts it generates itself (`SoundFontFixture`).
/// Each state's screen is attached as a screenshot for the pull request.
final class MusicSettingsTests: XCTestCase {

    private let autoquitSeconds = 8.0
    private var soundFonts: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        soundFonts = FileManager.default.temporaryDirectory
            .appendingPathComponent("music-soundfonts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: soundFonts, withIntermediateDirectories: true)
        // The SoundFont folder outlives the class: leave it empty (the reset
        // clears it), or a later class's Files screen would list ours.
        addTeardownBlock {
            // A test that fails inside its session leaves it up, and this
            // launch would then terminate the app mid-session (issue #646).
            EngineSessionControl.endIfRunning()
            let cleanup = XCUIApplication()
            cleanup.launchEnvironment["WADDLE_RESET_STORE"] = "1"
            cleanup.launch()
            cleanup.terminate()
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: soundFonts)
    }

    // MARK: - What the picker shows

    /// The Settings row and the picker show what woof.cfg says, here a
    /// SoundFont saved as the engine would after a choice in its own menu.
    @MainActor
    func testThePickerShowsTheSavedSoundFont() throws {
        try addSoundFonts(["Alpha.sf2", "Beta.sf3"])
        let app = launch(saving: "FluidSynth: Beta.sf3")
        openSettings(app)
        let row = app.buttons["musicButton"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no Music row in Settings")
        XCTAssertTrue(row.label.contains("Beta.sf3"), "the row does not say what plays: '\(row.label)'")
        attachScreenshot(app, "1-settings-row")
        openMusic(app)
        XCTAssertTrue(option(app, "FluidSynth: Beta.sf3").isSelected, "the saved SoundFont is not the selection")
        XCTAssertFalse(option(app, "SONiVOX EAS Wavetable").isSelected)
        XCTAssertTrue(option(app, "FluidSynth: Alpha.sf2").exists)
        XCTAssertEqual(hint(app).label, "SoundFonts play through FluidSynth.")
        XCTAssertFalse(note(app).exists, "a note under a choice that plays")
        attachScreenshot(app, "4-picker-several-soundfonts")
    }

    /// No SoundFonts: the built-in synths, SONiVOX marked as the default and
    /// chosen, and a one-line hint about importing one through Add.
    @MainActor
    func testWithNoSoundFontsThePickerHintsAtAdd() throws {
        let app = launch(saving: nil)
        openSettings(app)
        XCTAssertTrue(app.buttons["musicButton"].label.contains("SONiVOX"), app.buttons["musicButton"].label)
        openMusic(app)
        let sonivox = option(app, "SONiVOX EAS Wavetable")
        XCTAssertTrue(sonivox.isSelected)
        XCTAssertEqual(sonivox.label, "SONiVOX, Default")
        // Named for how they sound; woof.cfg keeps the engine's names.
        XCTAssertEqual(option(app, "OPL3 Emulation: GENMIDI").label, "OPL3 (Doom's original)")
        XCTAssertEqual(option(app, "OPL3 Emulation: DMXOPL").label, "OPL3 (DMXOPL patches)")
        XCTAssertEqual(hint(app).label, "Import a .sf2 or .sf3 SoundFont with Add to play music through it.")
        attachScreenshot(app, "2-picker-no-soundfonts")
    }

    @MainActor
    func testWithOneSoundFontItIsListed() throws {
        try addSoundFonts(["Alpha.sf2"])
        let app = launch(saving: "SONiVOX EAS Wavetable")
        openSettings(app)
        openMusic(app)
        XCTAssertTrue(option(app, "FluidSynth: Alpha.sf2").exists, "the SoundFont is not offered")
        XCTAssertTrue(option(app, "SONiVOX EAS Wavetable").isSelected)
        attachScreenshot(app, "3-picker-one-soundfont")
    }

    /// A chosen SoundFont that is gone (deleted outside Files, lost to a
    /// restore) shows as SONiVOX with a present-tense note, not as no selection.
    @MainActor
    func testAMissingChoiceShowsAsSONiVOXWithTheNotice() throws {
        try addSoundFonts(["Alpha.sf2"])
        let app = launch(saving: "FluidSynth: Gone.sf2")
        openSettings(app)
        XCTAssertTrue(app.buttons["musicButton"].label.contains("SONiVOX"), app.buttons["musicButton"].label)
        openMusic(app)
        XCTAssertTrue(option(app, "SONiVOX EAS Wavetable").isSelected, "a missing choice left no selection")
        XCTAssertEqual(note(app).label, "Gone.sf2 is missing, so music plays with SONiVOX.")
        attachScreenshot(app, "5-picker-chosen-missing")
    }

    /// After the chosen SoundFont is deleted in Files (#610) games with their
    /// own SoundFont keep it: shown as SONiVOX, with a note saying so.
    @MainActor
    func testGamesOwnSoundFontsShowAsSONiVOXWithANote() throws {
        try addSoundFonts(["Alpha.sf2"])
        let app = launch(saving: "FluidSynth: SNDFONT")
        openSettings(app)
        openMusic(app)
        XCTAssertTrue(option(app, "SONiVOX EAS Wavetable").isSelected)
        XCTAssertEqual(note(app).label, "Games that bring their own SoundFont still play it.")
        attachScreenshot(app, "6-picker-games-own-soundfont")
    }

    /// The largest accessibility text size: every row's name stays whole.
    @MainActor
    func testThePickerAtTheLargestTextSize() throws {
        try addSoundFonts(["Alpha.sf2", "Beta.sf3"])
        let app = launch(saving: "FluidSynth: Alpha.sf2", extraArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.buttons["touchSchemeMenu"].tap()
        let row = app.buttons["musicButton"]
        // A lazy form leaves rows out until they are scrolled to
        // (docs/learnings/lazy-form-hides-rows-from-uitests.md).
        // The list itself is dragged, not the app: on an iPad Settings is a
        // column at the window's right, and a swipe from the window's centre
        // scrolls the shelf beside it (run 52039523248). By slow drags, so
        // the row is not thrown under the navigation bar (run 52067405440).
        dragIntoView(row, in: app, dragging: app.collectionViews["settingsList"])
        attachScreenshot(app, "7-settings-row-largest-text")
        row.tap()
        XCTAssertTrue(screen(app).waitForExistence(timeout: 5), "Music never appeared")
        attachScreenshot(app, "8-picker-largest-text-top")
        let alpha = option(app, "FluidSynth: Alpha.sf2")
        scrollTo(alpha, in: app, swiping: screen(app), maxSwipes: 10)
        XCTAssertTrue(alpha.isSelected)
        XCTAssertEqual(alpha.label, "Alpha.sf2", "the name does not read as the file's")
        attachScreenshot(app, "9-picker-largest-text-soundfonts")
    }

    // MARK: - What the next session plays

    /// Choosing a SoundFont in Settings is what the next session plays.
    @MainActor
    func testChoosingASoundFontPlaysItInTheNextSession() throws {
        try addSoundFonts(["Alpha.sf2"])
        let app = launch(saving: nil)
        openSettings(app)
        openMusic(app)
        option(app, "FluidSynth: Alpha.sf2").tap()
        XCTAssertTrue(option(app, "FluidSynth: Alpha.sf2").isSelected, "the tap did not choose it")
        closeMusicAndSettings(app)
        let state = play(app, name: "chose-alpha")
        XCTAssertEqual(state["dev"], "FluidSynth: Alpha.sf2", "\(state)")
        XCTAssertEqual(state["fmt"], "MIDI (FluidSynth)", "\(state)")
        XCTAssertEqual(state["fallback"], "", "\(state)")
    }

    /// Choosing SONiVOX over a saved SoundFont plays EAS.
    @MainActor
    func testChoosingSONiVOXPlaysEAS() throws {
        try addSoundFonts(["Alpha.sf2"])
        let app = launch(saving: "FluidSynth: Alpha.sf2")
        openSettings(app)
        openMusic(app)
        option(app, "SONiVOX EAS Wavetable").tap()
        XCTAssertTrue(option(app, "SONiVOX EAS Wavetable").isSelected, "the tap did not choose it")
        closeMusicAndSettings(app)
        let state = play(app, name: "chose-sonivox")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
        XCTAssertEqual(state["fmt"], "MIDI (EAS)", "\(state)")
    }

    /// OPL3 chosen on a config that has never been through the engine's #116
    /// migration stays OPL3: the migration would otherwise move it onto
    /// SONiVOX at the session start.
    @MainActor
    func testChoosingOPL3OnAFreshConfigKeepsIt() throws {
        let app = launch(saving: nil)
        openSettings(app)
        openMusic(app)
        option(app, "OPL3 Emulation: DMXOPL").tap()
        closeMusicAndSettings(app)
        let state = play(app, name: "chose-opl3")
        XCTAssertEqual(state["dev"], "OPL3 Emulation: DMXOPL", "\(state)")
    }

    /// Review of PR #636: an OPL3 saved before the engine's #116 migration
    /// ran is moved onto SONiVOX at the next session start, so Settings
    /// shows SONiVOX, and SONiVOX is what that session plays.
    @MainActor
    func testAnUnmigratedOPL3ShowsAndPlaysAsSONiVOX() throws {
        let app = launch(saving: "OPL3 Emulation: GENMIDI")
        openSettings(app)
        XCTAssertTrue(app.buttons["musicButton"].label.contains("SONiVOX"), app.buttons["musicButton"].label)
        openMusic(app)
        XCTAssertTrue(option(app, "SONiVOX EAS Wavetable").isSelected, "Settings showed an OPL3 the engine will replace")
        XCTAssertFalse(option(app, "OPL3 Emulation: GENMIDI").isSelected)
        closeMusicAndSettings(app)
        let state = play(app, name: "unmigrated-opl3")
        XCTAssertEqual(state["dev"], "SONiVOX EAS Wavetable", "\(state)")
    }

    // MARK: - Helpers

    private func addSoundFonts(_ names: [String]) throws {
        for name in names { try SoundFontFixture.write(to: soundFonts.appendingPathComponent(name)) }
    }

    /// Launches with Freedoom, this test's SoundFonts, a config of this
    /// test's own holding `device` if one is given.
    @MainActor
    private func launch(saving device: String?, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "\(Int(autoquitSeconds))"
        app.launchEnvironment["WADDLE_DEBUG_MUSIC"] = "1"
        app.launchEnvironment["WADDLE_TEST_SOUNDFONT_DIR"] = soundFonts.path
        app.launchEnvironment["WADDLE_TEST_ENGINE_CONFIG"] = "music-settings-\(UUID().uuidString).cfg"
        if let device { app.launchEnvironment["WADDLE_TEST_SAVED_MIDI_PLAYER"] = device }
        app.launchArguments += extraArguments
        app.launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 90), "the shelf never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 2) { ok.tap() }
        return app
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let gear = app.buttons["touchSchemeMenu"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "gear missing")
        gear.tap()
        XCTAssertTrue(app.buttons["musicButton"].waitForExistence(timeout: 5), "no Music row in Settings")
    }

    @MainActor
    private func openMusic(_ app: XCUIApplication) {
        app.buttons["musicButton"].tap()
        XCTAssertTrue(screen(app).waitForExistence(timeout: 5), "Music never appeared")
    }

    @MainActor
    private func closeMusicAndSettings(_ app: XCUIApplication) {
        let back = app.navigationBars["Music"].buttons["Settings"]
        let unlabelledBack = app.buttons.matching(identifier: "BackButton").firstMatch
        if back.waitForExistence(timeout: 2) { back.tap() } else if unlabelledBack.exists { unlabelledBack.tap() }
        let row = app.buttons["musicButton"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings never came back")
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Settings Done missing")
        done.tap()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func screen(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "musicScreen").firstMatch
    }

    @MainActor
    private func option(_ app: XCUIApplication, _ engineName: String) -> XCUIElement {
        let element = app.buttons["musicOption-\(engineName)"]
        _ = element.waitForExistence(timeout: 5)
        return element
    }

    @MainActor
    private func note(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["musicNote"]
    }

    @MainActor
    private func hint(_ app: XCUIApplication) -> XCUIElement {
        let hint = app.staticTexts["soundFontsHint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5), "no hint under the SoundFonts")
        return hint
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Plays Freedoom Phase 2 for one autoquit window and returns the
    /// session's music state as fields (`SoundFontSessionTests.fields`).
    @MainActor
    private func play(_ app: XCUIApplication, name: String) -> [String: String] {
        let tile = app.buttons.matching(NSPredicate(format:
            "identifier BEGINSWITH 'game-' AND identifier CONTAINS 'Freedoom Phase 2'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing")
        let exitLabel = app.staticTexts["engineExitLabel"]
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15), "\(name): previous exit label never cleared")
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90), "\(name): engine never returned to the launcher")
        XCTAssertEqual(exitLabel.label, "Engine exited: 0", "\(name): engine exit code was not 0")
        let label = app.staticTexts["musicStateLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "\(name): no music state")
        let attachment = XCTAttachment(string: label.label)
        attachment.name = "\(name) music state"
        attachment.lifetime = .keepAlways
        add(attachment)
        return SoundFontSessionTests.fields(label.label)
    }
}
