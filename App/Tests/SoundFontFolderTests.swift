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
        XCTAssertEqual(SoundFontFolder.fallbackNotice(soundFont: "TimGM6mb.sf2"),
                       "TimGM6mb.sf2 couldn't be loaded, so music played with SONiVOX.")
    }
}
