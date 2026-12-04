import XCTest
@testable import Waddle

final class ImportNoticesTests: XCTestCase {
    func testEmptyOutcomeYieldsNil() {
        XCTAssertNil(ImportNotices.summary(of: ImportOutcome()))
    }

    func testImportOnly() {
        var outcome = ImportOutcome()
        outcome.imported = ["Sunlust"]
        XCTAssertEqual(ImportNotices.summary(of: outcome), "Imported Sunlust")
    }

    func testMixedOutcomeDuringAdoptionMentionsQuarantine() {
        var outcome = ImportOutcome()
        outcome.imported = ["Sunlust", "Scythe"]
        outcome.duplicates = ["Eviternity II"]
        outcome.rejected = ["junk.wad": "Not a WAD file (bad header magic)."]
        XCTAssertEqual(ImportNotices.summary(of: outcome, quarantines: true),
            "Imported Sunlust, Scythe · 1 already in library · 1 failed (moved to Import Failed)")
    }

    func testRejectionOnlyDuringAdoptionMentionsQuarantine() {
        var outcome = ImportOutcome()
        outcome.rejected = ["a.wad": "x", "b.zip": "y"]
        XCTAssertEqual(ImportNotices.summary(of: outcome, quarantines: true),
            "2 failed (moved to Import Failed)")
    }

    // Picker (fileImporter) and onOpenURL paths don't move rejects into
    // Import Failed, so their banner must not claim they were quarantined
    // (quarantines defaults to false — only ImportService.adoptLooseFiles's
    // call site opts in).
    func testRejectionOnlyOutsideAdoptionIsPlain() {
        var outcome = ImportOutcome()
        outcome.rejected = ["a.wad": "x", "b.zip": "y"]
        XCTAssertEqual(ImportNotices.summary(of: outcome), "2 failed")
    }

    // MARK: games an import took off Freedoom (#575)

    func testAGameMovedToTheImportedBaseIsNamedWithBothBases() {
        var outcome = ImportOutcome()
        outcome.imported = ["DOOM"]
        outcome.games = ["DOOM"]
        outcome.switched = [BaseSwitch(game: "SIGIL", from: "Freedoom Phase 1", to: "The Ultimate DOOM")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added DOOM · SIGIL now uses The Ultimate DOOM instead of Freedoom Phase 1. You can change it on its page.")
    }

    func testSeveralMovedGamesShareASentence() {
        var outcome = ImportOutcome()
        outcome.imported = ["DOOM"]
        outcome.games = ["DOOM"]
        outcome.switched = [BaseSwitch(game: "SIGIL", from: "Freedoom Phase 1", to: "The Ultimate DOOM"),
                            BaseSwitch(game: "SIGIL II", from: "Freedoom Phase 1", to: "The Ultimate DOOM")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added DOOM · SIGIL, SIGIL II now use The Ultimate DOOM instead of Freedoom Phase 1. "
            + "You can change them on their pages.")
    }

    /// Two IWADs in one batch, each taking its own family's games.
    func testGamesMovedToDifferentBasesGetASentenceEach() {
        var outcome = ImportOutcome()
        outcome.imported = ["DOOM", "DOOM2"]
        outcome.games = ["DOOM", "DOOM2"]
        outcome.switched = [BaseSwitch(game: "SIGIL", from: "Freedoom Phase 1", to: "The Ultimate DOOM"),
                            BaseSwitch(game: "Sunlust", from: "Freedoom Phase 2", to: "DOOM II")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added DOOM, DOOM2 · SIGIL now uses The Ultimate DOOM instead of Freedoom Phase 1. "
            + "You can change it on its page. · Sunlust now uses DOOM II instead of Freedoom Phase 2. "
            + "You can change it on its page.")
    }

    func testAGameKeptOnFreedoomForItsSavesIsNamedWithWhereToChangeIt() {
        var outcome = ImportOutcome()
        outcome.imported = ["DOOM"]
        outcome.games = ["DOOM"]
        outcome.keptForSaves = [BaseSwitch(game: "SIGIL", from: "Freedoom Phase 1", to: "The Ultimate DOOM")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added DOOM · SIGIL has saves, so it still uses Freedoom Phase 1. You can change its base on its page.")
    }

    func testMovedAndKeptGamesAreSaidApart() {
        var outcome = ImportOutcome()
        outcome.imported = ["DOOM"]
        outcome.games = ["DOOM"]
        outcome.switched = [BaseSwitch(game: "SIGIL II", from: "Freedoom Phase 1", to: "The Ultimate DOOM")]
        outcome.keptForSaves = [BaseSwitch(game: "SIGIL", from: "Freedoom Phase 1", to: "The Ultimate DOOM"),
                                BaseSwitch(game: "NEIS", from: "Freedoom Phase 1", to: "The Ultimate DOOM")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added DOOM · SIGIL, NEIS have saves, so they still use Freedoom Phase 1. "
            + "You can change their bases on their pages. · SIGIL II now uses The Ultimate DOOM "
            + "instead of Freedoom Phase 1. You can change it on its page.")
    }

    /// A sentence names three games and counts the rest (issue #587): 100
    /// moved games named one by one ran to 2,077 characters.
    func testASentenceNamesThreeGamesAndCountsTheRest() {
        func change(_ name: String) -> BaseSwitch {
            BaseSwitch(game: name, from: "Freedoom Phase 2", to: "DOOM II")
        }
        var outcome = ImportOutcome()
        outcome.switched = ["A", "B", "C"].map(change)
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "A, B, C now use DOOM II instead of Freedoom Phase 2. You can change them on their pages.")
        outcome.switched = ["A", "B", "C", "D"].map(change)
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "A, B, C and 1 more now use DOOM II instead of Freedoom Phase 2. You can change them on their pages.")
        outcome.switched = (1...100).map { change("Map \($0)") }
        outcome.keptForSaves = (1...15).map { change("Saved \($0)") }
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Saved 1, Saved 2, Saved 3 and 12 more have saves, so they still use Freedoom Phase 2. "
            + "You can change their bases on their pages. · Map 1, Map 2, Map 3 and 97 more now use DOOM II "
            + "instead of Freedoom Phase 2. You can change them on their pages.")
    }

    /// However many games move, the notice stays one that its time on screen
    /// lets a player read, and the sentence that asks something of them (a
    /// game kept for its saves) comes before the ones that only report.
    func testANoticeOfHundredsOfGamesIsStillShortAndSaysTheKeptOnesFirst() throws {
        var outcome = ImportOutcome()
        outcome.switched = (1...300).map {
            BaseSwitch(game: "Fifteen Chars \($0)", from: "Freedoom Phase 2", to: "DOOM II")
        }
        outcome.keptForSaves = [BaseSwitch(game: "Kept For Saves", from: "Freedoom Phase 2", to: "DOOM II")]
        let text = try XCTUnwrap(ImportNotices.summary(of: outcome))
        XCTAssertLessThan(text.count, 300)
        XCTAssertLessThan(ImportNotices.displayTime(for: text), .seconds(20), "read before it goes")
        XCTAssertTrue(text.hasPrefix("Kept For Saves has saves"))
    }

    func testTheGameThatWasBeingPlayedIsNamedWithWhereToChangeIt() {
        var outcome = ImportOutcome()
        outcome.imported = ["DOOM"]
        outcome.games = ["DOOM"]
        outcome.keptForSession = [BaseSwitch(game: "SIGIL", from: "Freedoom Phase 1", to: "The Ultimate DOOM")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added DOOM · SIGIL was being played, so it still uses Freedoom Phase 1. "
            + "You can change its base on its page.")
    }

    /// Two IWADs of one family in one import each report the games they
    /// would have moved; the notice names each game once.
    func testAGameKeptByTwoIWADsInOneImportIsNamedOnce() {
        var outcome = ImportOutcome()
        outcome.imported = ["doom2", "tnt"]
        outcome.games = ["doom2", "tnt"]
        outcome.keptForSaves = [BaseSwitch(game: "Sunlust", from: "Freedoom Phase 2", to: "doom2"),
                                BaseSwitch(game: "Sunlust", from: "Freedoom Phase 2", to: "doom2")]
        outcome.keptForSession = [BaseSwitch(game: "Valiant", from: "Freedoom Phase 2", to: "doom2"),
                                  BaseSwitch(game: "Valiant", from: "Freedoom Phase 2", to: "doom2")]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Added doom2, tnt · Valiant was being played, so it still uses Freedoom Phase 2. "
            + "You can change its base on its page. · Sunlust has saves, so it still uses Freedoom Phase 2. "
            + "You can change its base on its page.")
    }

    /// A notice stays up 6 s, and longer when it takes longer to read: the
    /// notice of a changed base is the only place the change is announced.
    func testALongNoticeStaysUpLonger() {
        XCTAssertEqual(ImportNotices.displayTime(for: "Added Sunlust"), .seconds(6))
        XCTAssertEqual(ImportNotices.displayTime(for: String(repeating: "x", count: 102)), .seconds(6))
        XCTAssertEqual(ImportNotices.displayTime(for: String(repeating: "x", count: 170)), .seconds(10))
        XCTAssertEqual(ImportNotices.displayTime(for: String(repeating: "x", count: 900)), .seconds(20))
    }

    // MARK: rejections that say why (#516)

    /// A zip refused by an import limit says why, as a failed link download
    /// does, and any other rejection is counted after it.
    func testAnExplainedRejectionSaysWhyAndIsNotCountedAgain() {
        var outcome = ImportOutcome()
        outcome.imported = ["Sunlust"]
        outcome.rejected = ["junk.wad": "Not a WAD file (bad header magic)."]
        outcome.reject("big.zip", reason: "This zip unpacks to more than 1 GB, the import limit.", explained: true)
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Imported Sunlust · "
            + "Import failed for big.zip: This zip unpacks to more than 1 GB, the import limit. · 1 more failed")
    }

    func testAnExplainedRejectionDuringAdoptionSaysWhereTheFileWent() {
        var outcome = ImportOutcome()
        outcome.reject("big.zip", reason: "This zip unpacks to more than 1 GB, the import limit.", explained: true)
        XCTAssertEqual(ImportNotices.summary(of: outcome, quarantines: true),
            "Import failed for big.zip: This zip unpacks to more than 1 GB, the import limit. "
            + "Moved to Import Failed.")
    }

    func testMergeKeepsExplainedRejections() {
        var aggregate = ImportOutcome()
        aggregate.reject("a.zip", reason: "x", explained: true)
        var candidate = ImportOutcome()
        candidate.reject("b.zip", reason: "y", explained: true)
        aggregate.merge(candidate)
        XCTAssertEqual(aggregate.explained, ["Import failed for a.zip: x", "Import failed for b.zip: y"])
        XCTAssertEqual(ImportNotices.summary(of: aggregate), "Import failed for a.zip: x · 1 more failed")
    }

    /// One line per refused file would let a folder of refused zips cover
    /// the screen (the #521 review dropped 20 into Documents): the banner
    /// says why for the first and counts the rest, however many there are.
    func testOnlyTheFirstExplainedRejectionIsShown() {
        var outcome = ImportOutcome()
        for index in 0..<20 {
            outcome.reject("big\(index).zip", reason: "This zip unpacks to more than 1 GB, the import limit.",
                           explained: true)
        }
        outcome.rejected["junk.wad"] = "Not a WAD file (bad header magic)."
        XCTAssertEqual(ImportNotices.summary(of: outcome, quarantines: true),
            "Import failed for big0.zip: This zip unpacks to more than 1 GB, the import limit. "
            + "Moved to Import Failed. · 20 more failed (moved to Import Failed)")
        XCTAssertEqual(ImportNotices.summary(of: outcome),
            "Import failed for big0.zip: This zip unpacks to more than 1 GB, the import limit. · 20 more failed")
    }

    // MARK: merge

    func testMergeAppendsImportedAndDuplicates() {
        var aggregate = ImportOutcome()
        aggregate.imported = ["Sunlust"]
        var candidate = ImportOutcome()
        candidate.imported = ["Scythe"]
        candidate.duplicates = ["Eviternity II"]

        aggregate.merge(candidate)

        XCTAssertEqual(aggregate.imported, ["Sunlust", "Scythe"])
        XCTAssertEqual(aggregate.duplicates, ["Eviternity II"])
    }

    // Two independent candidates (e.g. two different zips) can each reject
    // an entry under the identical basename. Silently overwriting on
    // collision would drop one of them from `rejected`; merge uniquifies
    // instead (same suffixing convention as ImportService.moveToImportFailed
    // uses for on-disk name clashes) so both survive and the "N failed"
    // count ImportNotices.summary(of:quarantines:) reports stays accurate.
    func testMergeUniquifiesCollidingRejectedKeys() {
        var aggregate = ImportOutcome()
        aggregate.rejected = ["big.wad": "Entry exceeds the 5 MB import limit."]
        var candidate = ImportOutcome()
        candidate.rejected = ["big.wad": "Entry exceeds the 5 MB import limit."]

        aggregate.merge(candidate)

        XCTAssertEqual(aggregate.rejected.count, 2)
        XCTAssertEqual(aggregate.rejected["big.wad"], "Entry exceeds the 5 MB import limit.")
        XCTAssertEqual(aggregate.rejected["big (2).wad"], "Entry exceeds the 5 MB import limit.")
    }

    func testGamesAddOnsAndUnpairedEachGetTheirSentence() {
        var outcome = ImportOutcome()
        outcome.imported = ["Sunlust", "smoothdoom", "weird"]
        outcome.games = ["Sunlust"]
        outcome.addOns = ["smoothdoom"]
        outcome.unpaired = ["weird"]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
                       "Added Sunlust · Imported smoothdoom as an add-on. Attach it from any game's page. · No base game found for weird. Choose one on its page.")
    }

    func testPluralAddOnsAndUnpaired() {
        var outcome = ImportOutcome()
        outcome.imported = ["a", "b", "c", "d"]
        outcome.addOns = ["a", "b"]
        outcome.unpaired = ["c", "d"]
        XCTAssertEqual(ImportNotices.summary(of: outcome),
                       "Imported a, b as add-ons. Attach them from any game's page. · No base game found for c, d. Choose one on their pages.")
    }

    func testRestoredFileKeepsTheGenericImportedLine() {
        var outcome = ImportOutcome()
        outcome.imported = ["Sunlust", "restored"]
        outcome.games = ["Sunlust"]
        XCTAssertEqual(ImportNotices.summary(of: outcome), "Added Sunlust · Imported restored")
    }

    func testMergeAppendsTheNewCategories() {
        var a = ImportOutcome(); a.games = ["x"]; a.addOns = ["y"]
        var b = ImportOutcome(); b.unpaired = ["z"]; b.addOns = ["w"]
        a.merge(b)
        XCTAssertEqual(a.games, ["x"]); XCTAssertEqual(a.addOns, ["y", "w"]); XCTAssertEqual(a.unpaired, ["z"])
    }
}

@MainActor
final class ImportNoticesMessageTests: XCTestCase {
    func testPostMessageShowsBanner() {
        let notices = ImportNotices()
        notices.post(message: "Created loadout Sunlust — find it in Play")
        XCTAssertEqual(notices.current, "Created loadout Sunlust — find it in Play")
        notices.dismiss()
        XCTAssertNil(notices.current)
    }

    // MARK: A notice that must not be lost (issue #587)

    func testAHeldNoticeIsNotReplacedAndTheOtherComesAfterIt() {
        let notices = ImportNotices()
        var seen = 0
        notices.postHeld(message: "SIGIL now uses DOOM") { seen += 1 }
        notices.post(message: "Added Sunlust")
        notices.post(message: "Added Valiant")
        XCTAssertEqual(notices.current, "SIGIL now uses DOOM")
        XCTAssertEqual(seen, 0)
        // Tapped away: it has been seen, and the latest of the others is up.
        notices.dismiss()
        XCTAssertEqual(seen, 1)
        XCTAssertEqual(notices.current, "Added Valiant")
        XCTAssertFalse(notices.isHolding)
        notices.dismiss()
        XCTAssertNil(notices.current)
        XCTAssertEqual(seen, 1)
    }

    func testAHeldNoticeTakesTheBannerAndGivesItBack() {
        let notices = ImportNotices()
        notices.post(message: "Added Sunlust")
        notices.postHeld(message: "SIGIL now uses DOOM") {}
        XCTAssertEqual(notices.current, "SIGIL now uses DOOM")
        notices.dismiss()
        XCTAssertEqual(notices.current, "Added Sunlust")
    }

    func testAWithdrawnHeldNoticeHasNotBeenSeen() {
        let notices = ImportNotices()
        var seen = 0
        notices.postHeld(message: "SIGIL now uses DOOM") { seen += 1 }
        notices.post(message: "Added Sunlust")
        notices.withdrawHeld()
        XCTAssertEqual(seen, 0)
        XCTAssertEqual(notices.current, "Added Sunlust")
        // Withdrawing with nothing held leaves an ordinary notice alone.
        notices.withdrawHeld()
        XCTAssertEqual(notices.current, "Added Sunlust")
    }

    func testAHeldNoticeLeftUpForItsTimeHasBeenSeen() async throws {
        let notices = ImportNotices()
        notices.displayTime = { _ in .milliseconds(30) }
        let seen = expectation(description: "seen")
        notices.postHeld(message: "SIGIL now uses DOOM") { seen.fulfill() }
        await fulfillment(of: [seen], timeout: 5)
        XCTAssertNil(notices.current)
    }
}
