import Foundation

/// Stand-ins for the two Freedoom IWADs, for unit tests that seed "bundled"
/// rows (issue #504). `LibraryService.seedBundledContentIfNeeded()` reads
/// `bundledContentDirectory`, which defaults to the host app's GameData/, a
/// folder no build has carried since #505; a suite points it here to stand in
/// for a build that still bundled Freedoom.
///
/// Each file is a valid IWAD with one map marker of its family (E1M1 for
/// Phase 1, MAP01 for Phase 2), built by `makeWAD`, plus a lump named for
/// the fixture, so no test's own synthetic IWAD (an `E1M1` + `THINGS` one is
/// common) can share its SHA-1 and dedupe against it by accident. The two
/// differ in content, so each has its own SHA-1, as the real ones do. Phase 1
/// also carries `E3M1`, as the real one does: without it the engine, and so
/// import's pairing, would take it for the shareware episode, which loads no
/// map set (issue #581). Nothing
/// here is Freedoom's art or Freedoom's hash; a test that needs either does
/// not belong on this fixture.
enum FreedoomFixture {
    /// A directory holding `freedoom1.wad` and `freedoom2.wad`, written once
    /// per test process under the temporary directory.
    static func directory() throws -> URL {
        if let cached { return cached }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FreedoomFixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try makeWAD(magic: "IWAD", lumps: ["E1M1", "THINGS", "E3M1", "FDFIXT1"])
            .write(to: dir.appendingPathComponent("freedoom1.wad"))
        try makeWAD(magic: "IWAD", lumps: ["MAP01", "THINGS", "FDFIXT2"])
            .write(to: dir.appendingPathComponent("freedoom2.wad"))
        cached = dir
        return dir
    }

    /// The real Freedoom 0.13.0 files, where `Scripts/fetch-freedoom.sh`
    /// stages them in the checkout (`App/Resources/GameData/`). Only for the
    /// few tests whose subject is those exact bytes:
    /// `LibraryService.shippedFreedoomSHA1` is a table of their hashes, which
    /// no stand-in can match. Read by path from the source tree, as
    /// `ThemeContrastTests` reads its file: the simulator's test process can
    /// see the host's files, and the files must not go in this test bundle,
    /// which is embedded in the app (`BundleInfoTests`). The app itself has
    /// carried none since #505.
    static var shippedRelease: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // App/Tests
            .deletingLastPathComponent()   // App
            .appendingPathComponent("Resources/GameData", isDirectory: true)
    }

    nonisolated(unsafe) private static var cached: URL?
}
