import XCTest
@testable import Waddle

/// Issue #608: the one folder the engine lists SoundFonts from, and what the
/// player is told when the chosen one could not be used.
final class SoundFontFolderTests: XCTestCase {
    func testFolderIsApplicationSupportSoundFontsNotDocuments() {
        let url = SoundFontFolder.url
        XCTAssertEqual(url.lastPathComponent, "SoundFonts")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL,
                       URL.applicationSupportDirectory.standardizedFileURL)
        XCTAssertFalse(url.path.hasPrefix(URL.documentsDirectory.path),
                       "the WAD adoption scan reads Documents; SoundFonts must not live there")
    }

    func testFallbackNoticeNamesTheSoundFontAndWhatPlayed() {
        XCTAssertEqual(SoundFontFolder.Fallback.soundFont("TimGM6mb.sf2").notice,
                       "TimGM6mb.sf2 couldn't be loaded, so music played with SONiVOX.")
    }

    /// Review of PR #620: a WAD's broken SNDFONT lump was announced as
    /// "SNDFONT couldn't be loaded", a file the player does not have.
    func testAGamesOwnSoundFontIsNotAnnouncedAsAFile() {
        let notice = SoundFontFolder.Fallback.wadSoundFont.notice
        XCTAssertEqual(notice, "This game's own SoundFont couldn't be loaded, so music played with SONiVOX.")
        XCTAssertFalse(notice.contains("SNDFONT"))
    }
}
