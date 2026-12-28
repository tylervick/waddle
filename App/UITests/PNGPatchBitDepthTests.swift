import XCTest

/// Issue #704: `DecodePNG` (`Engine/woof/src/v_patch.c`) trusted a PNG lump's
/// layout. A paletted PNG with fewer than 8 bits per pixel was decoded
/// bit-packed, into `width * height * depth / 8` bytes, and then read as one
/// byte per pixel, past the end of that buffer; and a pixel naming a colour
/// past the PNG's own palette indexed a table only as long as the palette.
/// Any imported PWAD can hold PNG graphics. Upstream fixed these as a crash in
/// `28e36f51` (fabiangreffrath/woof#3089), which Waddle carries as a backport
/// until the Woof pin contains it (`Engine/WOOF_UPSTREAM.md`).
///
/// The fixture is built here: a PWAD with two PNG lumps, loaded over Freedoom
/// Phase 1 through the `WADDLE_TEST_ZIP_<n>` seam. `WADDLE_TEST_PATCH_PROBE`
/// names them (and `TNT1A0`, the blank sprite the engine ships in woof.pk3), and at the
/// start of the session the engine reports the patch it made of each (`WoofIOS_DebugPatchProbe`): size, offsets and every pixel.
/// The test works out what a correct decode gives and compares exactly, so it
/// does not rest on heap layout. An out-of-bounds read of a few bytes crashes
/// nothing (docs/learnings/an-engine-heap-overflow-surfaces-at-a-later-free.md);
/// it shows as pixels that are not the picture's.
final class PNGPatchBitDepthTests: XCTestCase {

    private let autoquitSeconds = 8.0

    @MainActor
    func testALowBitDepthPNGAndAnOutOfPalettePixelDecodeToTheirOwnPixels() throws {
        let playpal = try Self.freedoomPlaypal()
        let lowBits = try LowBitPicture(playpal: playpal)
        let bigIndex = try BigIndexPicture(playpal: playpal)
        let pwad = Self.pwad([("LOWBITS", lowBits.png), ("BIGIDX", bigIndex.png)])
        let patches = try probe(pwad, names: "LOWBITS,BIGIDX,TNT1A0")
        XCTAssertEqual(patches["LOWBITS"], lowBits.expected,
                       "the 4-bit paletted PNG did not decode to its own pixels")
        XCTAssertEqual(patches["BIGIDX"], bigIndex.expected,
                       "the PNG with pixels past its palette did not decode to its own pixels")
        // The engine's own blank sprite in woof.pk3, one transparent pixel:
        // the new checks must not refuse what the engine ships.
        XCTAssertEqual(patches["TNT1A0"], "1x1@0,0:--", "woof.pk3's TNT1A0 no longer decodes")
    }

    /// Two things Waddle does not take from upstream `28e36f51` as it stands
    /// (`Engine/WOOF_UPSTREAM.md`). Its rewrite of the tall-patch conversion
    /// starts the post of an opaque pixel at row 254 with the byte that ends
    /// a column, so a PNG 255 or more pixels tall lost every row from 254
    /// down, and a later post landed a row early; Waddle keeps the pinned
    /// conversion. And its low-bit-depth decode dropped the `tRNS` chunk,
    /// so such a picture came out opaque; Waddle asks libspng to apply it.
    @MainActor
    func testATallPNGKeepsEveryRowAndALowBitDepthPNGItsTransparency() throws {
        let playpal = try Self.freedoomPlaypal()
        let tall = try TallPicture(playpal: playpal)
        let lowTransparent = try LowBitTransparentPicture(playpal: playpal)
        let blank = try BlankPicture(playpal: playpal)
        let pwad = Self.pwad([("TALL", tall.png), ("LOWTRNS", lowTransparent.png), ("BLANK1", blank.png)])

        let patches = try probe(pwad, names: "TALL,LOWTRNS,BLANK1")
        XCTAssertEqual(patches["TALL"], tall.expected,
                       "the 300-pixel-tall PNG did not keep every row where it belongs")
        XCTAssertEqual(patches["LOWTRNS"], lowTransparent.expected,
                       "the 2-bit paletted PNG did not keep its transparent pixels")
        XCTAssertEqual(patches["BLANK1"], "1x1@0,0:--",
                       "a blank 1x1 1-bit PNG is no longer transparent")
    }

    /// A PNG the engine refuses is replaced by a copy of the blank sprite
    /// `TNT1A0` (`DummyPatch`). The copy was as long as the `TNT1A0` lump,
    /// which is the length of a PNG file when that lump is a PNG, and not
    /// of the 13-byte patch made of it: it read past the patch. Here the
    /// PWAD brings a `TNT1A0` of its own, a PNG of a hundred bytes or so,
    /// and two PNGs to refuse. The probe ends a patch with `+<n>` when its
    /// block of memory is longer than the patch in it.
    @MainActor
    func testARefusedPNGBecomesTheBlankSpriteAndNoLongerThanIt() throws {
        let playpal = try Self.freedoomPlaypal()
        let blank = try BlankPicture(playpal: playpal, depth: 8)
        let cut = try LowBitPicture(playpal: playpal).png.dropLast(20)
        let noWidth = try Self.png(width: 0, height: 1, depth: 8,
                                   chunks: [("PLTE", Data([1, 2, 3]))], rows: Data([0]))
        XCTAssertGreaterThan(blank.png.count, 13, "the PNG must be longer than the patch made of it")
        let pwad = Self.pwad([("SS_START", Data()), ("TNT1A0", blank.png), ("SS_END", Data()),
                              ("CUTPNG", Data(cut)), ("NOWIDTH", noWidth)])

        let patches = try probe(pwad, names: "TNT1A0,CUTPNG,NOWIDTH")
        XCTAssertEqual(patches["TNT1A0"], "1x1@0,0:--", "the PWAD's blank PNG sprite did not decode")
        XCTAssertEqual(patches["CUTPNG"], "1x1@0,0:--",
                       "a PNG cut short is not the blank sprite, or is longer than it")
        XCTAssertEqual(patches["NOWIDTH"], "1x1@0,0:--",
                       "a PNG of no width is not the blank sprite, or is longer than it")
    }

    /// The blank sprite may itself be a PNG the engine refuses, if a WAD
    /// brings one. Replacing it by a copy of itself asked for it again,
    /// without end, and the session died of it.
    @MainActor
    func testARefusedBlankSpriteDoesNotAskForItselfForever() throws {
        let playpal = try Self.freedoomPlaypal()
        let cut = try LowBitPicture(playpal: playpal).png.dropLast(20)
        let pwad = Self.pwad([("SS_START", Data()), ("TNT1A0", Data(cut)), ("SS_END", Data()),
                              ("CUTPNG", Data(cut))])

        let patches = try probe(pwad, names: "TNT1A0,CUTPNG")
        XCTAssertEqual(patches["TNT1A0"], "1x1@0,0:--", "a refused TNT1A0 is not a blank patch")
        XCTAssertEqual(patches["CUTPNG"], "1x1@0,0:--", "a refused PNG is not the blank sprite")
    }

    /// Launches with `pwad` over Freedoom Phase 1, plays one session and
    /// returns what the engine reported of the lumps `names` lists.
    @MainActor
    private func probe(_ pwad: Data, names: String) throws -> [String: String] {
        let zip = SessionStartStateTests.storedZip(name: "png-patches.wad", data: pwad).base64EncodedString()

        let app = XCUIApplication()
        app.provideFreedoom()
        app.launchEnvironment["WADDLE_AUTOQUIT_SECONDS"] = "\(Int(autoquitSeconds))"
        app.launchEnvironment["WADDLE_DEBUG_SESSION_START"] = "1"
        app.launchEnvironment["WADDLE_TEST_NOGUI"] = "1"
        app.launchEnvironment["WADDLE_TEST_PATCH_PROBE"] = names
        app.launchEnvironment["WADDLE_TEST_ZIP_1"] = zip
        app.launch()
        XCTAssertTrue(app.navigationBars["Waddle"].waitForExistence(timeout: 90),
                      "launcher UI never appeared")
        let ok = app.alerts.buttons["OK"]
        if ok.waitForExistence(timeout: 3) { ok.tap() }

        play(app, name: "png-patches")
        let probe = try XCTUnwrap(label(app, "patchProbeLabel", name: "png-patches"),
                                  "the session reported no patch probe")
        return SessionStartStateTests.fields(probe)
    }

    // MARK: - Fixtures

    /// A 2x300 paletted PNG at 8 bits per pixel whose palette is the game's
    /// own, with colour 0 transparent. The left column is opaque from top to
    /// bottom, so a post is open when the conversion reaches row 254. The
    /// right one has ten pixels near the top and forty from row 260, so a
    /// post starts after the tall-patch boundary. Each pixel's colour
    /// follows its row, so a row that moved shows in the column's sum.
    private struct TallPicture {
        static let height = 300
        let png: Data
        let expected: String

        init(playpal: [RGB]) throws {
            let left = { (y: Int) in 1 + y % 200 }
            let right = { (y: Int) in (10..<20).contains(y) || y >= 260 ? 201 + y % 50 : 0 }
            var rows = Data()
            for y in 0..<Self.height {
                rows.append(contentsOf: [0, UInt8(left(y)), UInt8(right(y))]) // filter: none
            }
            var palette = Data()
            for colour in playpal { palette.append(contentsOf: [colour.r, colour.g, colour.b]) }
            png = try PNGPatchBitDepthTests.png(width: 2, height: Self.height, depth: 8, chunks: [
                ("PLTE", palette), ("tRNS", Data([0])),
            ], rows: rows)

            let sum = { (colour: (Int) -> Int) in
                (0..<Self.height).reduce(0) { ($0 + ($1 + 1) * colour($1)) & 0xFFFF }
            }
            expected = "2x\(Self.height)@0,0:tall:"
                + String(format: "0+300#%04x/10+10.260+40#%04x", sum(left), sum(right))
        }
    }

    /// A 5x3 paletted PNG at 2 bits per pixel with a `tRNS` chunk that
    /// leaves colour 0 opaque and makes colour 1 transparent.
    private struct LowBitTransparentPicture {
        static let width = 5, height = 3
        let png: Data
        let expected: String

        init(playpal: [RGB]) throws {
            let colours = [playpal[1], playpal[40], playpal[120], playpal[200]]
            let index = { (x: Int, y: Int) in (x + y) % 4 }
            var rows = Data()
            for y in 0..<Self.height {
                rows.append(0) // filter: none
                for x in stride(from: 0, to: Self.width, by: 4) {
                    var packed = 0
                    for i in 0..<4 { packed = packed << 2 | (x + i < Self.width ? index(x + i, y) : 0) }
                    rows.append(UInt8(packed))
                }
            }
            var palette = Data()
            for colour in colours { palette.append(contentsOf: [colour.r, colour.g, colour.b]) }
            png = try PNGPatchBitDepthTests.png(width: Self.width, height: Self.height, depth: 2, chunks: [
                ("PLTE", palette), ("tRNS", Data([255, 0])),
            ], rows: rows)

            let mapped = colours.map { PNGPatchBitDepthTests.nearest(to: $0.quantized, in: playpal) }
            var pixels = ""
            for y in 0..<Self.height {
                for x in 0..<Self.width {
                    pixels += index(x, y) == 1 ? "--" : String(format: "%02x", mapped[index(x, y)])
                }
            }
            expected = "\(Self.width)x\(Self.height)@0,0:\(pixels)"
        }
    }

    /// A blank placeholder as a PNG optimiser leaves it: 1x1 at 1 bit per
    /// pixel (or `depth`), its one colour transparent and not black.
    private struct BlankPicture {
        let png: Data

        init(playpal: [RGB], depth: UInt8 = 1) throws {
            let key = try XCTUnwrap(playpal.last { $0 != playpal[0] }, "PLAYPAL has one colour")
            png = try PNGPatchBitDepthTests.png(width: 1, height: 1, depth: depth, chunks: [
                ("PLTE", Data([key.r, key.g, key.b])), ("tRNS", Data([0])),
            ], rows: Data([0, 0]))
        }
    }

    /// A 7x5 paletted PNG at 4 bits per pixel: an odd width, so each packed
    /// row ends in a padding nibble. Its sixteen colours are colours of the
    /// game's own palette. A `grAb` chunk gives it offsets, which the engine
    /// reads from the unknown chunks. It has no `tRNS` chunk;
    /// `LowBitTransparentPicture` has one.
    private struct LowBitPicture {
        static let width = 7, height = 5, left = 3, top = 2
        let png: Data
        let expected: String

        init(playpal: [RGB]) throws {
            // Sixteen colours spread across the palette.
            let colours = (0...15).map { playpal[$0 * 16 + 7] }
            let index = { (x: Int, y: Int) in (x + 3 * y) % 16 }

            var rows = Data()
            for y in 0..<Self.height {
                rows.append(0) // filter: none
                for x in stride(from: 0, to: Self.width, by: 2) {
                    let high = index(x, y), low = x + 1 < Self.width ? index(x + 1, y) : 0
                    rows.append(UInt8(high << 4 | low))
                }
            }
            var palette = Data()
            for colour in colours { palette.append(contentsOf: [colour.r, colour.g, colour.b]) }
            var offsets = Data()
            offsets.appendBE32(UInt32(Self.left)); offsets.appendBE32(UInt32(Self.top))
            png = try PNGPatchBitDepthTests.png(width: Self.width, height: Self.height, depth: 4, chunks: [
                ("PLTE", palette), ("grAb", offsets),
            ], rows: rows)

            // The engine has libspng expand it to RGBA and maps each colour
            // through its 6-bit-per-channel nearest-colour table.
            let mapped = colours.map { PNGPatchBitDepthTests.nearest(to: $0.quantized, in: playpal) }
            XCTAssertGreaterThan(Set(mapped).count, 8, "the fixture's colours should stay mostly distinct")
            var pixels = ""
            for y in 0..<Self.height {
                for x in 0..<Self.width {
                    pixels += String(format: "%02x", mapped[index(x, y)])
                }
            }
            expected = "\(Self.width)x\(Self.height)@\(Self.left),\(Self.top):\(pixels)"
        }
    }

    /// A 4x1 paletted PNG at 8 bits per pixel whose palette has two entries
    /// and whose last two pixels name colours 200 and 255. Entry 0 is a colour
    /// the game's palette holds elsewhere, so the engine builds its
    /// translation table; entry 1 is the game's own colour 1. Pixels past the
    /// PNG's palette keep their number.
    private struct BigIndexPicture {
        let png: Data
        let expected: String

        init(playpal: [RGB]) throws {
            let moved = try XCTUnwrap(playpal.indices.first { playpal[$0] != playpal[0] && playpal[$0] != playpal[1] },
                                      "PLAYPAL has no third colour")
            let palette = Data([playpal[moved].r, playpal[moved].g, playpal[moved].b,
                                playpal[1].r, playpal[1].g, playpal[1].b])
            png = try PNGPatchBitDepthTests.png(width: 4, height: 1, depth: 8, chunks: [("PLTE", palette)],
                                                rows: Data([0, 0, 1, 200, 255]))
            let first = PNGPatchBitDepthTests.nearest(to: playpal[moved], in: playpal)
            let second = PNGPatchBitDepthTests.nearest(to: playpal[1], in: playpal)
            expected = "4x1@0,0:" + [first, second, 200, 255].map { String(format: "%02x", $0) }.joined()
        }
    }

    struct RGB: Equatable {
        let r, g, b: UInt8
        /// As the engine's `RGB2PAL_BPC` table sees it: the top 6 bits.
        var quantized: RGB { RGB(r: r & 0xFC, g: g & 0xFC, b: b & 0xFC) }
    }

    /// `V_GetNearestColor` (v_palette.c): the first palette entry at the
    /// smallest squared distance in linear sRGB.
    static func nearest(to colour: RGB, in playpal: [RGB]) -> Int {
        func linear(_ byte: UInt8) -> Double {
            let c = Double(byte) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(colour.r), g = linear(colour.g), b = linear(colour.b)
        var best = 0, bestDistance = Double.greatestFiniteMagnitude
        for (i, entry) in playpal.enumerated() {
            if entry == colour { return i }
            let dr = r - linear(entry.r), dg = g - linear(entry.g), db = b - linear(entry.b)
            let distance = dr * dr + dg * dg + db * db
            if distance < bestDistance { best = i; bestDistance = distance }
        }
        return best
    }

    /// The first 256 colours of `PLAYPAL` in the runner's Freedoom Phase 1,
    /// the WAD `provideFreedoom()` hands the app.
    static func freedoomPlaypal() throws -> [RGB] {
        let url = try XCTUnwrap(Bundle(for: PNGPatchBitDepthTests.self).url(forResource: "freedoom1", withExtension: "wad"),
                                "freedoom1.wad is missing from the test bundle; run `mise run bootstrap`")
        let wad = try Data(contentsOf: url, options: .mappedIfSafe)
        func le32(_ at: Int) -> Int {
            Int(wad[wad.startIndex + at..<wad.startIndex + at + 4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        }
        let count = le32(4), table = le32(8)
        for i in 0..<count {
            let entry = table + 16 * i
            let name = String(decoding: wad[wad.startIndex + entry + 8..<wad.startIndex + entry + 16].prefix { $0 != 0 },
                              as: UTF8.self)
            guard name == "PLAYPAL" else { continue }
            let position = le32(entry)
            XCTAssertGreaterThanOrEqual(le32(entry + 4), 768, "PLAYPAL is shorter than one palette")
            return (0..<256).map { colour in
                let at = wad.startIndex + position + 3 * colour
                return RGB(r: wad[at], g: wad[at + 1], b: wad[at + 2])
            }
        }
        return try XCTUnwrap(nil as [RGB]?, "freedoom1.wad has no PLAYPAL")
    }

    /// A paletted, non-interlaced PNG: IHDR, the given chunks, one IDAT of
    /// `rows` (each row already led by its filter byte), IEND.
    static func png(width: Int, height: Int, depth: UInt8, chunks: [(type: String, body: Data)],
                    rows: Data) throws -> Data {
        var ihdr = Data()
        ihdr.appendBE32(UInt32(width)); ihdr.appendBE32(UInt32(height))
        ihdr.append(contentsOf: [depth, 3, 0, 0, 0]) // indexed, deflate, no filter, no interlace

        var zlib = Data([0x78, 0x01])
        zlib.append(try (rows as NSData).compressed(using: .zlib) as Data)
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in rows { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        zlib.appendBE32(b << 16 | a)

        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        for (type, body) in [("IHDR", ihdr)] + chunks + [("IDAT", zlib), ("IEND", Data())] {
            let typed = Data(type.utf8) + body
            png.appendBE32(UInt32(body.count))
            png.append(typed)
            png.appendBE32(SessionStartStateTests.crc32(typed))
        }
        return png
    }

    static func pwad(_ lumps: [(name: String, data: Data)]) -> Data {
        var body = Data(), directory = Data()
        for lump in lumps {
            directory.appendLE32(UInt32(12 + body.count)); directory.appendLE32(UInt32(lump.data.count))
            var name = Data(lump.name.utf8)
            precondition(name.count <= 8, "a lump name is at most 8 bytes")
            name.append(Data(repeating: 0, count: 8 - name.count))
            directory += name
            body += lump.data
        }
        var wad = Data("PWAD".utf8)
        wad.appendLE32(UInt32(lumps.count)); wad.appendLE32(UInt32(12 + body.count))
        return wad + body + directory
    }

    // MARK: - Session helpers (as OversizedDiskIconTests')

    private func label(_ app: XCUIApplication, _ identifier: String, name: String) -> String? {
        let element = app.staticTexts[identifier]
        guard element.waitForExistence(timeout: 5) else { return nil }
        let attachment = XCTAttachment(string: element.label)
        attachment.name = "\(name)-\(identifier)"
        attachment.lifetime = .keepAlways
        add(attachment)
        return element.label
    }

    /// Plays Freedoom Phase 1 for one autoquit window and requires a clean
    /// exit that lasted the whole window.
    private func play(_ app: XCUIApplication, name: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let tile = app.buttons["playFreedoom1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "\(name): tile missing", file: file, line: line)
        let exitLabel = app.staticTexts["engineExitLabel"]
        let start = Date()
        tile.tap()
        XCTAssertTrue(exitLabel.waitForNonExistence(timeout: 15),
                      "\(name): previous exit label never cleared", file: file, line: line)
        XCTAssertTrue(exitLabel.waitForExistence(timeout: 90),
                      "\(name): engine never returned to the launcher", file: file, line: line)
        XCTAssertEqual(exitLabel.label, "Engine exited: 0",
                       "\(name): engine exit code was not 0", file: file, line: line)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, autoquitSeconds - 1.0,
                                    "\(name): session died before its autoquit window (\(elapsed)s)",
                                    file: file, line: line)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(name)-shelf-after-session"
        shot.lifetime = .keepAlways
        add(shot)
    }
}

private extension Data {
    mutating func appendLE32(_ value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func appendBE32(_ value: UInt32) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
}
