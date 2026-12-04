import XCTest
@testable import Waddle

/// Spec §4.1: which installed IWAD a new map set pairs with.
final class PairingTests: XCTestCase {
    private func iwad(_ name: String, family: GameFamily, bundled: Bool = false) -> WADFile {
        WADFile(filename: name, displayName: (name as NSString).deletingPathExtension,
                kindRaw: WADKind.iwad.rawValue, sha1: name, gameFamilyRaw: family.rawValue,
                isBundled: bundled, hasMaps: true)
    }

    func testPrefersAnImportedIWADOverBundledFreedoom() {
        let freedoom = iwad("freedoom2.wad", family: .doom2, bundled: true)
        let doom2 = iwad("doom2.wad", family: .doom2)
        let chosen = Pairing.chooseBase(forFamily: .doom2, among: [
            .init(file: freedoom, lastPlayed: Date()), .init(file: doom2, lastPlayed: nil),
        ])
        XCTAssertEqual(chosen?.id, doom2.id, "imported wins even when never played")
    }

    func testAmongImportedTheMostRecentlyPlayedWins() {
        let a = iwad("a.wad", family: .doom2), b = iwad("b.wad", family: .doom2), c = iwad("c.wad", family: .doom2)
        let chosen = Pairing.chooseBase(forFamily: .doom2, among: [
            .init(file: a, lastPlayed: Date(timeIntervalSince1970: 100)),
            .init(file: b, lastPlayed: Date(timeIntervalSince1970: 300)),
            .init(file: c, lastPlayed: nil),
        ])
        XCTAssertEqual(chosen?.id, b.id)
    }

    func testNeverPlayedImportedTieBreaksByName() {
        let z = iwad("zeta.wad", family: .doom1), a = iwad("alpha.wad", family: .doom1)
        let chosen = Pairing.chooseBase(forFamily: .doom1, among: [.init(file: z, lastPlayed: nil), .init(file: a, lastPlayed: nil)])
        XCTAssertEqual(chosen?.id, a.id)
    }

    /// A Freedoom the app no longer bundles is an imported row with no file
    /// (issue #503). However recently it was played, it cannot launch, so a
    /// present base wins.
    func testAPresentBaseBeatsAMissingOneHoweverRecentlyPlayed() {
        let released = iwad("freedoom1.wad", family: .doom1)
        let doom = iwad("doom.wad", family: .doom1)
        let chosen = Pairing.chooseBase(forFamily: .doom1, among: [
            .init(file: released, lastPlayed: Date(), fileIsPresent: false),
            .init(file: doom, lastPlayed: nil),
        ])
        XCTAssertEqual(chosen?.id, doom.id)
    }

    func testAPresentBundledBaseBeatsAMissingImportedOne() {
        let freedoom = iwad("freedoom2.wad", family: .doom2, bundled: true)
        let gone = iwad("doom2.wad", family: .doom2)
        let chosen = Pairing.chooseBase(forFamily: .doom2, among: [
            .init(file: freedoom, lastPlayed: nil),
            .init(file: gone, lastPlayed: Date(), fileIsPresent: false),
        ])
        XCTAssertEqual(chosen?.id, freedoom.id, "presence comes before the imported-over-bundled rule")
    }

    func testAMissingBaseStillPairsWhenItIsTheFamilysOnlyOne() {
        let released = iwad("freedoom1.wad", family: .doom1)
        let chosen = Pairing.chooseBase(forFamily: .doom1, among: [
            .init(file: released, lastPlayed: nil, fileIsPresent: false),
        ])
        XCTAssertEqual(chosen?.id, released.id, "the row survives to be restored")
    }

    func testFamilyMustMatch() {
        let doom1 = iwad("doom.wad", family: .doom1)
        XCTAssertNil(Pairing.chooseBase(forFamily: .doom2, among: [.init(file: doom1, lastPlayed: Date())]))
    }

    func testUnknownFamilyNeverPairs() {
        let any = iwad("doom2.wad", family: .doom2)
        XCTAssertNil(Pairing.chooseBase(forFamily: .unknown, among: [.init(file: any, lastPlayed: nil)]))
    }

    func testBundledIsTheFallback() {
        let freedoom = iwad("freedoom1.wad", family: .doom1, bundled: true)
        XCTAssertEqual(Pairing.chooseBase(forFamily: .doom1, among: [.init(file: freedoom, lastPlayed: nil)])?.id, freedoom.id)
    }

    // MARK: the shareware episode (#581)

    /// The engine ends a session that loads any other file with the
    /// shareware IWAD, so however the player's own it is, it is no base for
    /// a map set.
    func testAnIWADThatRefusesMapSetsLosesToFreedoom() {
        let freedoom = iwad("freedoom1.wad", family: .doom1, bundled: true)
        let shareware = iwad("doom1.wad", family: .doom1)
        let chosen = Pairing.chooseBase(forFamily: .doom1, among: [
            .init(file: shareware, lastPlayed: Date(), refusesMapSets: true),
            .init(file: freedoom, lastPlayed: nil),
        ])
        XCTAssertEqual(chosen?.id, freedoom.id)
    }

    func testAnIWADThatRefusesMapSetsIsNoBaseEvenAsTheFamilysOnlyOne() {
        let shareware = iwad("doom1.wad", family: .doom1)
        XCTAssertNil(Pairing.chooseBase(forFamily: .doom1, among: [
            .init(file: shareware, lastPlayed: Date(), refusesMapSets: true),
        ]))
    }

    /// A missing Freedoom is still chosen over it: that one can be restored
    /// and then plays the map set, and the shareware episode never will.
    func testAnIWADThatRefusesMapSetsLosesEvenToAMissingBase() {
        let released = iwad("freedoom1.wad", family: .doom1)
        let shareware = iwad("doom1.wad", family: .doom1)
        let chosen = Pairing.chooseBase(forFamily: .doom1, among: [
            .init(file: shareware, lastPlayed: nil, refusesMapSets: true),
            .init(file: released, lastPlayed: nil, fileIsPresent: false),
        ])
        XCTAssertEqual(chosen?.id, released.id)
    }

    func testARegisteredDoomIsStillPreferredOverFreedoomBesideTheSharewareEpisode() {
        let freedoom = iwad("freedoom1.wad", family: .doom1, bundled: true)
        let shareware = iwad("doom1.wad", family: .doom1)
        let doom = iwad("doom.wad", family: .doom1)
        let chosen = Pairing.chooseBase(forFamily: .doom1, among: [
            .init(file: freedoom, lastPlayed: Date()),
            .init(file: shareware, lastPlayed: Date(), refusesMapSets: true),
            .init(file: doom, lastPlayed: nil),
        ])
        XCTAssertEqual(chosen?.id, doom.id)
    }

    // MARK: a real IWAD arriving later (#575)

    func testOnlyABaseTheAppChoseOrCouldNotHaveBeenChosenMoves() {
        XCTAssertTrue(Pairing.switchesOffFreedoom(pairing: .app, playerHadOwnBaseOfFamily: false))
        XCTAssertTrue(Pairing.switchesOffFreedoom(pairing: .app, playerHadOwnBaseOfFamily: true))
        XCTAssertFalse(Pairing.switchesOffFreedoom(pairing: .player, playerHadOwnBaseOfFamily: false))
        XCTAssertFalse(Pairing.switchesOffFreedoom(pairing: .player, playerHadOwnBaseOfFamily: true))
        // Not recorded (a game from an older build): only when Freedoom was
        // the family's only base, so it was no choice over a real one.
        XCTAssertTrue(Pairing.switchesOffFreedoom(pairing: nil, playerHadOwnBaseOfFamily: false))
        XCTAssertFalse(Pairing.switchesOffFreedoom(pairing: nil, playerHadOwnBaseOfFamily: true))
    }
}
