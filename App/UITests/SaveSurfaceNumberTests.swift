import XCTest

/// Issue #594: a save names every floor, ceiling and wall picture by its
/// number in the flat and texture tables of the WADs it was made with, and the
/// engine read those numbers back unchecked. After a base change to an IWAD
/// with smaller tables a number can lie past the end of them; a wall's then
/// crashed the app in `R_GetColumn`, and a flat's crashed it in
/// `V_CacheFlatNum` or ended the session in an engine error
/// (`<n> >= numlumps`), by how far past the end it was.
///
/// No second IWAD is needed to make such a save: each case takes a good one,
/// writes `outOfRange` over every wall texture or every flat number in it, and
/// hands it to the app through `WADDLE_TEST_SUSPEND_SAVE`, the seam
/// `LegacySaveLoadTests` uses, so Continue resumes it with `-loadgame 254`.
/// The engine must keep the level's own picture for each (`R_SavedFlatNum`,
/// `R_SavedTextureNum`), load the save and go on drawing.
///
/// Walls and flats are separate cases because they are separate guards, and
/// each format is its own loader: `kf_file.c` for a save written today,
/// `kf_legacy.c` for one written by Waddle 1.0-1.3.
final class SaveSurfaceNumberTests: XCTestCase {

    /// Past the end of any table: Freedoom Phase 1 has 963 textures and 246
    /// flat lumps. It fits the 16 bits both formats give a number, so nothing
    /// narrows it back into range.
    private let outOfRange: Int16 = 30000

    // MARK: A save written today (JSON, kf_file.c)

    @MainActor
    func testACurrentSaveNamingWallTexturesPastTheTablesLoads() throws {
        let save = try CurrentSave(fixture: currentFixtureBytes())
        let patched = try save.replacingNumbers(named: ["toptexture", "bottomtexture", "midtexture"],
                                                with: Int(outOfRange))
        try resume(patched.packed(), savedLevelTime: save.levelTime())
    }

    @MainActor
    func testACurrentSaveNamingFlatsPastTheTablesLoads() throws {
        let save = try CurrentSave(fixture: currentFixtureBytes())
        let patched = try save.replacingNumbers(named: ["floorpic", "ceilingpic"], with: Int(outOfRange))
        try resume(patched.packed(), savedLevelTime: save.levelTime())
    }

    // MARK: A save written by Waddle 1.3 (binary, kf_legacy.c)

    @MainActor
    func testAWaddle13SaveNamingWallTexturesPastTheTablesLoads() throws {
        var bytes = try legacyFixtureBytes()
        let world = try LegacyWorld(save: bytes, wad: freedoom1())
        XCTAssertGreaterThan(world.textureOffsets.count, 1000, "E1M1 has well over a thousand wall parts")
        for offset in world.textureOffsets { bytes.writeInt16(outOfRange, at: offset) }
        try resume(bytes, savedLevelTime: legacyFixtureLevelTime)
    }

    @MainActor
    func testAWaddle13SaveNamingFlatsPastTheTablesLoads() throws {
        var bytes = try legacyFixtureBytes()
        let world = try LegacyWorld(save: bytes, wad: freedoom1())
        XCTAssertGreaterThan(world.flatOffsets.count, 300, "E1M1 has 182 sectors, two flats each")
        for offset in world.flatOffsets { bytes.writeInt16(outOfRange, at: offset) }
        try resume(bytes, savedLevelTime: legacyFixtureLevelTime)
    }

    // MARK: Flat numbers in range that name a marker, not a picture

    /// `numflats` counts the namespace's inner markers (`F1_START`, `F2_END`,
    /// ...), zero-length lumps with no picture: drawing one crashed in
    /// `R_DrawSpan` on a NULL flat. A save from another IWAD lands on them as
    /// easily as past the end.
    @MainActor
    func testACurrentSaveNamingMarkerFlatsLoads() throws {
        let markers = try FlatMarkers(wad: freedoom1())
        let save = try CurrentSave(fixture: currentFixtureBytes())
        let patched = try save.replacingNumbers(named: ["floorpic"], with: markers.first)
            .replacingNumbers(named: ["ceilingpic"], with: markers.last)
        try resume(patched.packed(), savedLevelTime: save.levelTime())
    }

    @MainActor
    func testAWaddle13SaveNamingMarkerFlatsLoads() throws {
        let markers = try FlatMarkers(wad: freedoom1())
        var bytes = try legacyFixtureBytes()
        let world = try LegacyWorld(save: bytes, wad: freedoom1())
        for (i, offset) in world.flatOffsets.enumerated() {
            bytes.writeInt16(Int16(i.isMultiple(of: 2) ? markers.first : markers.last), at: offset)
        }
        try resume(bytes, savedLevelTime: legacyFixtureLevelTime)
    }

    // MARK: A flat the WADs lack round-trips

    /// `NO_TEXTURE` (-1) is a floor or ceiling a level names and its WADs do
    /// not have; the renderer draws the missing-flat pattern. A save keeps
    /// it, and loading must not turn it into the level's flat. Ceilings, not
    /// floors: a floor's number also indexes `flatterrain[]` when something
    /// lands on it, and upstream reads index -1 there.
    @MainActor
    func testACurrentSaveKeepsFlatsTheWADsLack() throws {
        let save = try CurrentSave(fixture: currentFixtureBytes())
        let patched = try save.replacingNumbers(named: ["ceilingpic"], with: -1)
        try resume(patched.packed(), savedLevelTime: save.levelTime(),
                   missingFlats: save.count(of: "ceilingpic"))
    }

    // MARK: The run every case makes

    /// Installs `save`, taps Continue, and requires the session to load it
    /// into its level, play on for a second with the substituted surfaces on
    /// screen, and end cleanly. Without the guards the app is usually gone
    /// within the first frames (`R_GetColumn` for a wall, `R_DrawSpan` or
    /// `V_CacheFlatNum` for a flat), but not always: a read past a table can
    /// land on something survivable. So the level's surfaces are also read
    /// straight from the engine (`surfaceProbe`): no floor, ceiling or wall
    /// may be left on a number the renderer cannot draw, and exactly
    /// `missingFlats` of them are `NO_TEXTURE`.
    @MainActor
    private func resume(_ save: Data, savedLevelTime: Int, missingFlats: Int = 0) throws {
        // Autoquit after the HUD waits below, so a session that never reaches
        // the level is still on screen to report its state.
        let app = try launch(withSuspendSave: save, autoquitSeconds: 40)

        let hud = app.staticTexts["sessionDebugHUD"]
        XCTAssertTrue(hud.waitForExistence(timeout: 30), "debug HUD never appeared for Continue")
        // The first sample that settles the load: `gs=level` below the saved
        // leveltime is the level being set up, before the save is read back
        // (docs/learnings/hud-gs-level-is-not-yet-the-players-level.md).
        let resumed = waitForHUD(hud, timeout: 30) {
            ["title", "demo"].contains($0["gs"] ?? "")
                || ($0["gs"] == "level" && (Int($0["lt"] ?? "") ?? -1) >= savedLevelTime)
        }
        XCTAssertEqual(resumed["load"], "254", "Continue should launch with -loadgame 254: \(lastSeenStrip)")
        XCTAssertEqual(resumed["gs"], "level",
                       "the save should load into its level, not be refused: \(lastSeenStrip)")
        XCTAssertGreaterThanOrEqual(Int(resumed["lt"] ?? "") ?? -1, savedLevelTime,
                                    "the level should continue from the saved leveltime: \(lastSeenStrip)")

        let surfaces = surfaceCounts(app)
        XCTAssertEqual(surfaces["badpic"], 0, "a floor or ceiling the renderer cannot draw: \(surfaces)")
        XCTAssertEqual(surfaces["badtex"], 0, "a wall texture past the table: \(surfaces)")
        XCTAssertEqual(surfaces["nopic"], missingFlats, "floors and ceilings left NO_TEXTURE: \(surfaces)")

        // The crash was in the renderer, a moment after the load: the session
        // has to go on drawing the level, not merely reach it.
        let later = waitForHUD(hud, timeout: 20) {
            $0["gs"] == "level" && (Int($0["lt"] ?? "") ?? -1) >= savedLevelTime + 35
        }
        XCTAssertEqual(later["gs"], "level", "the session should stay in its level: \(lastSeenStrip)")
        XCTAssertGreaterThanOrEqual(Int(later["lt"] ?? "") ?? -1, savedLevelTime + 35,
                                    "the level should play on for a second after the load: \(lastSeenStrip)")
        XCTAssertEqual(app.state, .runningForeground, "the app should still be running")

        releaseAutoquit()
        let exitLabel = app.staticTexts["engineExitLabel"]
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "the session never returned to the launcher: the app crashed, or an engine error holds it")
        XCTAssertEqual(exitLabel.label, "Engine exited: 0")
        XCTAssertEqual(app.alerts.matching(NSPredicate(format: "label BEGINSWITH 'Woof'")).count, 0,
                       "no engine-error alert expected")
    }

    // MARK: Fixtures

    /// `Fixtures/suspend-current.dsg`: see the README beside it.
    private func currentFixtureBytes() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "suspend-current", withExtension: "dsg"),
                                "suspend-current.dsg is missing from the test bundle")
        return try Data(contentsOf: url)
    }

    /// The 1.3 save `LegacySaveLoadTests` loads, and the leveltime its header
    /// carries (derived there).
    private func legacyFixtureBytes() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "suspend-waddle-1.3", withExtension: "dsg"),
                                "suspend-waddle-1.3.dsg is missing from the test bundle")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.count, 171481, "fixture size changed; regenerate per Fixtures/README.md")
        return data
    }

    private let legacyFixtureLevelTime = 129

    /// The runner's own Freedoom Phase 1, the one `provideFreedoom()` hands
    /// the app: the map the 1.3 save was made on.
    private func freedoom1() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "freedoom1", withExtension: "wad"),
                                "freedoom1.wad is missing from the test bundle; run `mise run bootstrap`")
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    // MARK: Plumbing (as LegacySaveLoadTests)

    @MainActor
    private func launch(withSuspendSave bytes: Data, autoquitSeconds: Int) throws -> XCUIApplication {
        let compressed = try (bytes as NSData).compressed(using: .zlib) as Data
        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_RESET_STORE"] = "1"
        app.launchEnvironment["WADDLE_TEST_SUSPEND_SAVE"] = compressed.base64EncodedString()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = String(autoquitSeconds)
        app.holdAutoquit()
        app.launchEnvironment["WADDLE_FORCE_TOUCH_OVERLAY"] = "1"
        app.launchArguments += ["-debugHUD", "YES"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90), "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        let hero = app.descendants(matching: .any)["continueHero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 15),
                      "the seeded suspend save should put a Continue hero on the shelf")
        hero.tap()
        return app
    }

    /// `WoofIOS_DebugSurfaceState`: "nopic=<n> badpic=<n> badtex=<n>".
    @MainActor
    private func surfaceCounts(_ app: XCUIApplication) -> [String: Int] {
        let probe = app.descendants(matching: .any)["surfaceProbe"]
        guard probe.waitForExistence(timeout: 5), let label = labelIfPresent(probe) else { return [:] }
        var counts: [String: Int] = [:]
        for pair in label.split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, let value = Int(parts[1]) { counts[String(parts[0])] = value }
        }
        return counts
    }

    private var lastSeenStrip = ""

    @MainActor
    private func waitForHUD(_ hud: XCUIElement, timeout: TimeInterval,
                            until condition: ([String: String]) -> Bool) -> [String: String] {
        let deadline = Date().addingTimeInterval(timeout)
        var parsed = fields(of: lastStrip(hud))
        while !condition(parsed) && Date() < deadline && hud.exists {
            Thread.sleep(forTimeInterval: 0.25)
            parsed = fields(of: lastStrip(hud))
        }
        return parsed
    }

    @MainActor
    private func lastStrip(_ hud: XCUIElement) -> String {
        if let strip = labelIfPresent(hud) { lastSeenStrip = strip }
        return lastSeenStrip
    }

    /// The `gs=` segment's fields; a value runs until the next known key.
    private func fields(of label: String) -> [String: String] {
        let keys = ["gs", "load", "lt"]
        var result: [String: String] = [:]
        for segment in label.components(separatedBy: "\n").flatMap({ $0.components(separatedBy: " · ") })
        where segment.hasPrefix("gs=") {
            var rest = segment
            for (i, key) in keys.enumerated() {
                guard let range = rest.range(of: "\(key)=") else { continue }
                let after = rest[range.upperBound...]
                let end = keys.dropFirst(i + 1).compactMap { after.range(of: " \($0)=")?.lowerBound }.min()
                    ?? after.endIndex
                result[key] = String(after[..<end])
                rest = String(after[end...])
            }
        }
        return result
    }
}

// MARK: - A current-format save

/// A save as the engine writes it today (`DoSaveGame`, g_game.c):
///
///     [24-byte description][uint32 JSON length][zlib stream of the JSON][anything after it]
///
/// Unpacked so the JSON can be edited as text, and packed again in the same
/// layout, so the engine reads the edited save through the path it reads its
/// own.
private struct CurrentSave {
    private let description: Data
    private let json: String
    private let trailer: Data

    private init(description: Data, json: String, trailer: Data) {
        self.description = description
        self.json = json
        self.trailer = trailer
    }

    init(fixture: Data) throws {
        let bytes = [UInt8](fixture)
        XCTAssertGreaterThan(bytes.count, 34, "too short to be a save")
        description = Data(bytes[0..<24])
        let length = Int(bytes[24]) | Int(bytes[25]) << 8 | Int(bytes[26]) << 16 | Int(bytes[27]) << 24
        XCTAssertEqual(bytes[28], 0x78, "a zlib stream should follow the JSON length")
        // The stream is a 2-byte header, raw deflate, and a 4-byte Adler-32;
        // NSData's `.zlib` is the raw deflate alone and stops at its end.
        let inflated = try (Data(bytes[30...]) as NSData).decompressed(using: .zlib) as Data
        XCTAssertEqual(inflated.count, length, "the stored JSON length should match what inflates")
        json = try XCTUnwrap(String(data: inflated, encoding: .utf8), "the save's JSON is not UTF-8")
        // Whatever follows the stream (the menu snapshot) is carried over
        // untouched, found by its marker.
        if let marker = fixture.range(of: Data("WOOF_SNAPSHOT".utf8), options: .backwards) {
            trailer = fixture[marker.lowerBound...]
        } else {
            trailer = Data()
        }
    }

    /// `"leveltime"` at the top of the document.
    func levelTime() throws -> Int {
        let match = try XCTUnwrap(json.range(of: #""leveltime":\d+"#, options: .regularExpression),
                                  "the save carries no leveltime")
        return try XCTUnwrap(Int(json[match].dropFirst(#""leveltime":"#.count)))
    }

    /// The save with every `"<key>":<integer>` for the given keys set to
    /// `value`. The engine writes compact JSON, so the pattern needs no
    /// whitespace; a key that matched nothing fails the test rather than
    /// handing over an unedited save.
    func replacingNumbers(named keys: [String], with value: Int) throws -> CurrentSave {
        var text = json
        for key in keys {
            let regex = try NSRegularExpression(pattern: "\"\(key)\":-?[0-9]+")
            let whole = NSRange(text.startIndex..., in: text)
            XCTAssertGreaterThan(regex.numberOfMatches(in: text, range: whole), 100,
                                 "expected a level's worth of \(key) in the save")
            text = regex.stringByReplacingMatches(in: text, range: whole, withTemplate: "\"\(key)\":\(value)")
        }
        return CurrentSave(description: description, json: text, trailer: trailer)
    }

    /// How many `"<key>":<integer>` the document holds.
    func count(of key: String) throws -> Int {
        let regex = try NSRegularExpression(pattern: "\"\(key)\":-?[0-9]+")
        return regex.numberOfMatches(in: json, range: NSRange(json.startIndex..., in: json))
    }

    /// The save in the engine's layout again.
    func packed() throws -> Data { try packed(Data(json.utf8)) }

    private func packed(_ json: Data) throws -> Data {
        var out = description
        out.appendUInt32(UInt32(json.count), bigEndian: false)
        out.append(contentsOf: [0x78, 0x01])
        out.append(try (json as NSData).compressed(using: .zlib) as Data)
        out.appendUInt32(Self.adler32(json), bigEndian: true)
        out.append(trailer)
        return out
    }

    private static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                a = (a + UInt32(byte)) % 65521
                b = (b + a) % 65521
            }
        }
        return b << 16 | a
    }
}

// MARK: - The markers inside the flat namespace

/// The flat numbers in a WAD that name an inner marker (`F1_START`, `F2_END`,
/// ...) rather than a picture: zero-length lumps between `F_START` and
/// `F_END`, numbered as the engine numbers flats, from the lump after
/// `F_START`. Freedoom Phase 1 has six, 0 and 241 to 245.
private struct FlatMarkers {
    let first: Int
    let last: Int

    init(wad: Data) throws {
        let count = Int(wad.int32(at: 4)), directory = Int(wad.int32(at: 8))
        func name(_ i: Int) -> String {
            let raw = wad[(directory + 16 * i + 8)..<(directory + 16 * i + 16)]
            return String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        func size(_ i: Int) -> Int { Int(wad.int32(at: directory + 16 * i + 4)) }
        let start = try XCTUnwrap((0..<count).first { name($0) == "F_START" }, "no F_START")
        let end = try XCTUnwrap((start..<count).first { name($0) == "F_END" }, "no F_END")
        let markers = ((start + 1)..<end).filter { size($0) == 0 }.map { $0 - start - 1 }
        XCTAssertTrue(markers.contains(0), "F1_START should be flat 0: \(markers)")
        first = try XCTUnwrap(markers.first)
        last = try XCTUnwrap(markers.last)
        XCTAssertNotEqual(first, last, "expected markers at both ends of the flats: \(markers)")
    }
}

// MARK: - The world section of a Waddle 1.3 save

/// Where a Waddle 1.3 save (`Fixtures/suspend-waddle-1.3.dsg`) keeps its flat
/// and wall texture numbers, found by walking the records `UnArchiveWorld`
/// (kf_legacy.c) reads, with the map's own lumps saying how many there are and
/// which lines have a second side:
///
///     per sector: 9 x int32, floorpic, ceilingpic, 3 x int16, 3 x int32,
///                 a thing list (int32 count, then count x int32), int32
///     per line:   flags, special (int16 each), then for each side it has:
///                 textureoffset, rowoffset (int32 each),
///                 toptexture, bottomtexture, midtexture (int16 each)
///
/// The section starts at `start` in this fixture. That is a measured offset,
/// so the walk is checked against two things it cannot get right by accident:
/// every number it finds must be one Freedoom Phase 1 has, and sector 0's
/// floor and ceiling heights must be the map's.
private struct LegacyWorld {
    static let start = 496

    private(set) var flatOffsets: [Int] = []
    private(set) var textureOffsets: [Int] = []

    init(save: Data, wad: Data) throws {
        let sectors = try Self.lump("SECTORS", ofMap: "E1M1", in: wad)
        let linedefs = try Self.lump("LINEDEFS", ofMap: "E1M1", in: wad)
        var at = Self.start

        XCTAssertEqual(save.int32(at: at), Int32(sectors.int16(at: 0)) << 16, "sector 0's floor height")
        XCTAssertEqual(save.int32(at: at + 4), Int32(sectors.int16(at: 2)) << 16, "sector 0's ceiling height")
        for _ in 0..<(sectors.count / 26) {
            flatOffsets += [at + 36, at + 38]
            let things = Int(save.int32(at: at + 58))
            XCTAssertTrue((0..<1000).contains(things), "implausible thing count \(things) at \(at + 58)")
            at += 36 + 10 + 12 + 4 + 4 * things + 4
        }
        for line in 0..<(linedefs.count / 14) {
            at += 4
            for side in 0..<2 where linedefs.uint16(at: line * 14 + 10 + 2 * side) != 0xFFFF {
                textureOffsets += [at + 8, at + 10, at + 12]
                at += 14
            }
        }
        XCTAssertLessThanOrEqual(at, save.count, "the walk ran off the end of the save")
        for offset in flatOffsets {
            XCTAssertTrue((0..<246).contains(Int(save.int16(at: offset))), "not a flat number at \(offset)")
        }
        for offset in textureOffsets {
            XCTAssertTrue((0..<963).contains(Int(save.int16(at: offset))), "not a texture number at \(offset)")
        }
    }

    /// A map's lump: the first of that name after the map's marker.
    private static func lump(_ name: String, ofMap map: String, in wad: Data) throws -> Data {
        let count = Int(wad.int32(at: 4)), directory = Int(wad.int32(at: 8))
        func entryName(_ i: Int) -> String {
            let raw = wad[(directory + 16 * i + 8)..<(directory + 16 * i + 16)]
            return String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let marker = try XCTUnwrap((0..<count).first { entryName($0) == map }, "\(map) is not in the WAD")
        let index = try XCTUnwrap(((marker + 1)..<min(marker + 12, count)).first { entryName($0) == name },
                                  "\(map) has no \(name)")
        let position = Int(wad.int32(at: directory + 16 * index))
        let size = Int(wad.int32(at: directory + 16 * index + 4))
        return Data(wad[position..<(position + size)])
    }
}

// MARK: - Little-endian reads and writes

private extension Data {
    func uint16(at offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func int16(at offset: Int) -> Int16 { Int16(bitPattern: uint16(at: offset)) }

    func int32(at offset: Int) -> Int32 {
        Int32(bitPattern: UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16)
    }

    mutating func writeInt16(_ value: Int16, at offset: Int) {
        let bits = UInt16(bitPattern: value)
        self[startIndex + offset] = UInt8(bits & 0xFF)
        self[startIndex + offset + 1] = UInt8(bits >> 8)
    }

    mutating func appendUInt32(_ value: UInt32, bigEndian: Bool) {
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) }
        append(contentsOf: bigEndian ? bytes.reversed() : bytes)
    }
}
