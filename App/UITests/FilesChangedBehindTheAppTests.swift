import XCTest

/// Files changed in the app's `Documents` by something other than Waddle
/// while Waddle runs (the Files app, behind it or beside it): issue #622.
///
/// A Freedoom file removed from `Documents/WADs/` has to show on the shelf
/// with no relaunch. What the shelf shows is what it shows for any Freedoom
/// row without its file (#505): the game keeps its tile, saves and all,
/// marked "Needs download"; the Get Freedoom tile is offered beside it; and
/// a tap offers the download, not a session that ends in the engine's
/// "IWAD file '…' not found!". And a return from the background re-reads
/// the files by itself, for what no folder watch reports.
///
/// The files are removed and written by this runner, straight in the app's
/// data container, which is what `rm` in the issue's reproduction did. That
/// works on the simulator only, where a runner can read and write its
/// neighbours' containers, as the app reads the runner's Freedoom
/// (`provideFreedoom()`).
final class FilesChangedBehindTheAppTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The issue's own steps: Waddle goes to the background, the file goes,
    /// Waddle comes back as the same process.
    @MainActor
    func testAFileDeletedBehindTheAppShowsOnTheShelfWhenItReturns() throws {
        let app = launchWithBothPhases()

        background(app)
        try removeFromTheAppsStore("freedoom2.wad")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        assertTheShelfSaysTheFileIsGone(app, tile: "game-Freedoom Phase 2", other: "playFreedoom1")
    }

    /// The same with Waddle on screen throughout, as when the Files app is
    /// beside it on an iPad: no change of scene phase tells it anything.
    @MainActor
    func testAFileDeletedWhileTheShelfIsUpShowsAtOnce() throws {
        let app = launchWithBothPhases()

        try removeFromTheAppsStore("freedoom1.wad")

        assertTheShelfSaysTheFileIsGone(app, tile: "playFreedoom1", other: "game-Freedoom Phase 2")
    }

    /// What a return from the background does on its own account, with no
    /// event from a watched folder to lean on: the two tests above pass on
    /// the store's watch alone. The SoundFont folder is not watched, and
    /// the Files screen reads it only when told the files may have changed.
    /// A SoundFont removed behind the app, with Files up, leaves the list
    /// when the app comes back. Before #622's fix the return was never
    /// seen, because the scene passes through `.inactive` on the way
    /// (`ForegroundReturn`), and the row stayed until Files was reopened.
    @MainActor
    func testASoundFontDeletedBehindTheAppLeavesFilesWhenItReturns() throws {
        let name = "Behind.sf2"
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("behind-soundfonts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try SoundFontFixture.write(to: source.appendingPathComponent(name))
        addTeardownBlock {
            try? FileManager.default.removeItem(at: source)
            // The SoundFont folder outlives the class; the reset clears it.
            let cleanup = XCUIApplication()
            cleanup.provideFreedoom()
            cleanup.launch()
            cleanup.terminate()
        }
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_TEST_SOUNDFONT_DIR"] = source.path
        app.launch()
        XCTAssertTrue(app.buttons["playFreedoom1"].waitForExistence(timeout: 10), "no shelf")
        openFiles(app)
        let row = app.descendants(matching: .any).matching(identifier: "fileRow-\(name)").firstMatch
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "precondition: Files does not list the SoundFont")

        background(app)
        let stored = try XCTUnwrap(Self.fileInTheAppsContainer(named: name),
                                   "found no \(name) in the app's container")
        try FileManager.default.removeItem(at: stored)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        XCTAssertTrue(row.waitForNonExistence(timeout: 15),
                      "the SoundFont is gone and Files still lists it after the return")
    }

    // MARK: Steps

    /// Home, and wait until the app is no longer in the foreground.
    @MainActor
    private func background(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10)
                      || app.wait(for: .runningBackgroundSuspended, timeout: 10),
                      "the app did not leave the foreground; state = \(app.state.rawValue)")
    }

    private var badges: XCUIElementQuery {
        XCUIApplication().descendants(matching: .any).matching(identifier: "needsDownloadBadge")
    }

    /// A shelf with both phases, their files in the store, and nothing
    /// offered. Offline, so nothing here can start a real download.
    @MainActor
    private func launchWithBothPhases() -> XCUIApplication {
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_TEST_NETWORK"] = "offline"
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "3"
        app.launch()

        XCTAssertTrue(app.buttons["playFreedoom1"].waitForExistence(timeout: 10), "no Freedoom Phase 1 on the shelf")
        XCTAssertTrue(app.buttons["game-Freedoom Phase 2"].waitForExistence(timeout: 10),
                      "no Freedoom Phase 2 on the shelf")
        XCTAssertFalse(app.buttons["getFreedoomButton"].exists,
                       "precondition: the Get Freedoom tile is offered although both files are here")
        XCTAssertEqual(badges.count, 0, "precondition: a tile already says it needs the download")
        return app
    }

    /// The tile whose file went is still there and drawn as needing the
    /// download, the other is untouched, the Get Freedoom tile is offered,
    /// and a tap on the tile offers the download and starts no session.
    @MainActor
    private func assertTheShelfSaysTheFileIsGone(_ app: XCUIApplication, tile tileID: String, other otherID: String,
                                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["getFreedoomButton"].waitForExistence(timeout: 15),
                      "the file is gone and the shelf does not offer Freedoom back", file: file, line: line)
        let tile = app.buttons[tileID]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "the game left the shelf with its file", file: file, line: line)
        // The badge, not only the label: the label is computed in the
        // shelf's body, and was right while the tile drew the wrong thing
        // (docs/learnings/swiftui-does-not-see-the-file-system.md).
        XCTAssertTrue(badges.firstMatch.waitForExistence(timeout: 5),
                      "the tile whose file is gone is drawn as playable", file: file, line: line)
        XCTAssertEqual(badges.count, 1, "the wrong number of tiles say they need the download", file: file, line: line)
        XCTAssertTrue(tile.label.contains("needs a download"),
                      "the tile reads as playable; label = '\(tile.label)'", file: file, line: line)
        let other = app.buttons[otherID]
        XCTAssertTrue(other.exists, "the phase whose file is still here left the shelf", file: file, line: line)
        XCTAssertFalse(other.label.contains("needs a download"),
                       "the phase whose file is still here reads as needing it; label = '\(other.label)'",
                       file: file, line: line)

        tile.tap()
        let offer = app.alerts["Get Freedoom?"]
        XCTAssertTrue(offer.waitForExistence(timeout: 5), "tapping the game did not offer the download",
                      file: file, line: line)
        XCTAssertFalse(app.staticTexts["engineExitLabel"].exists, "a session ran for a game with no file",
                       file: file, line: line)
        offer.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5), file: file, line: line)
    }

    // MARK: The app's container

    /// Removes `name` from the app's `Documents/WADs/`, from outside the app.
    private func removeFromTheAppsStore(_ name: String) throws {
        let file = try XCTUnwrap(Self.appDocuments(), "found no data container of com.tylervick.waddle beside the runner's")
            .appendingPathComponent("WADs").appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path),
                      "precondition: \(name) is not in the app's store at \(file.path)")
        try FileManager.default.removeItem(at: file)
    }

    /// The app's data container: on the simulator every app's is a folder
    /// beside the runner's own, each named for its bundle id in the
    /// container manager's metadata.
    private static func appDocuments() -> URL? {
        appContainer()?.appendingPathComponent("Documents")
    }

    /// The file called `name` wherever the app keeps it.
    private static func fileInTheAppsContainer(named name: String) -> URL? {
        guard let container = appContainer(),
              let files = FileManager.default.enumerator(at: container, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in files where url.lastPathComponent == name { return url }
        return nil
    }

    private static func appContainer() -> URL? {
        let containers = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        let all = (try? FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil)) ?? []
        return all.first { container in
            let metadata = container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let plist = NSDictionary(contentsOf: metadata) else { return false }
            return plist["MCMMetadataIdentifier"] as? String == "com.tylervick.waddle"
        }
    }
}
