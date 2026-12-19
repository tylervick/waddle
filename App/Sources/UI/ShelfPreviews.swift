#if DEBUG
import SwiftData
import SwiftUI

/// Xcode-canvas fixtures for the shelf: an in-memory library built the same
/// way `LibraryServiceTests` builds one, holding the two Freedoom games as a
/// player has them after tapping Get Freedoom. Nothing here ships — the
/// whole file is compiled out of Release, which is also what lets it call
/// the DEBUG-only `seedContinueSaveForCapture()`.
///
/// The app bundles no game data (issue #505), so the fixture has no real
/// Freedoom to read: each row carries the release's SHA-1, which is what makes
/// it Freedoom to the library (its title, factory state), over a stand-in
/// file of an empty IWAD in a throwaway store under the preview host's temp
/// dir. The tiles therefore draw their no-art placeholder, not TITLEPIC.
// Internal, not private: ScreenPreviews.swift builds the detail page, preset
// editor and Control Feel from the same in-memory library, and a second copy
// of this fixture would drift from it.
@MainActor
enum ShelfPreviewFixture {
    /// A factory-state library: the Freedoom base games, nothing played,
    /// no saves — the shelf a player sees after Get Freedoom, welcome card
    /// and all.
    static func factory() -> (library: LibraryService, importer: ImportService) {
        library(withFreedoom: true)
    }

    /// A new install: no games, so the welcome card, the Get Freedoom tile
    /// and the Add Games place, over the pool.
    static func firstLaunch() -> (library: LibraryService, importer: ImportService) {
        library(withFreedoom: false)
    }

    private static func library(
        withFreedoom: Bool
    ) -> (library: LibraryService, importer: ImportService) {
        do {
            let config = ModelConfiguration(isStoredInMemoryOnly: true)
            let container = try ModelContainer(for: WADFile.self, Game.self,
                                               configurations: config)
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let store = WADStore(directory: tmp)
            let library = LibraryService(context: ModelContext(container), store: store)
            // "IWAD", no lumps, directory at 12: the smallest valid WAD.
            let emptyIWAD = Data([0x49, 0x57, 0x41, 0x44, 0, 0, 0, 0, 0x0c, 0, 0, 0])
            for entry in withFreedoom ? LibraryService.freedoomIWADs : [] {
                guard let sha1 = LibraryService.shippedFreedoomSHA1[entry.file] else { continue }
                try emptyIWAD.write(to: store.url(forFilename: entry.file))
                try library.registerImported(filename: entry.file, sha1: sha1,
                                             kind: WADKind.iwad.rawValue,
                                             family: entry.family.rawValue, hasMaps: true)
            }
            return (library, ImportService(library: library, store: store))
        } catch {
            fatalError("Shelf preview fixture failed: \(error)")
        }
    }

    /// The factory library with Freedoom Phase 1 marked played and holding a
    /// seeded autosave, so `Shelf.heroZone` resolves to the Continue hero.
    /// The save lands in the preview sandbox's Documents/Saves/<fresh UUID>/,
    /// same as the capture flow's — an empty marker file, never read.
    static func continueHero() -> (library: LibraryService, importer: ImportService) {
        let fixture = factory()
        do {
            if let game = try fixture.library.shelfGames().first {
                try fixture.library.markPlayed(game)
                try fixture.library.seedContinueSaveForCapture()
            }
        } catch {
            fatalError("Shelf preview fixture failed: \(error)")
        }
        return fixture
    }
}

/// The `NavigationStack` + dark pin mirror `ContentView`, which is where the
/// real shelf gets both; without the stack the toolbar has nowhere to land.
private struct ShelfPreviewHost: View {
    let fixture: (library: LibraryService, importer: ImportService)

    var body: some View {
        NavigationStack {
            ShelfView(library: fixture.library,
                      importer: fixture.importer,
                      lastExitCode: .constant(nil),
                      panelModel: ShelfPanelModel())
        }
        .preferredColorScheme(.dark)
    }
}

/// A new install: the wall, with the pool below the one row.
#Preview("First launch") {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.firstLaunch())
}

/// The same on an open iPhone Duo held wide.
#Preview("First launch, open iPhone Duo", traits: .fixedLayout(width: 951, height: 669)) {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.firstLaunch())
}

/// After Get Freedoom: welcome card over the Freedoom tiles.
#Preview("Factory state") {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.factory())
}

/// A returning player: Continue hero over the grid.
#Preview("Continue hero") {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.continueHero())
}

/// The geometry every recent sizing defect lived in: a short viewport where
/// the hero cap and the fold clearance actually bind.
#Preview("Continue hero, landscape", traits: .landscapeLeft) {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.continueHero())
}

// MARK: - Accessibility text sizes (issue #216)
//
// `AccessibilityTextSizeLayoutTests` pins the arithmetic at these sizes, but
// `docs/learnings/geometry-tests-cannot-see-the-screen.md` is the standing
// reminder that green numbers say nothing about the composed screen — five
// visual defects shipped under all-green geometry tests. These are where an
// eye plugs in.
//
// `.accessibility3` rather than the largest size: it is the first size past
// `isAccessibilitySize`, so it is where the 150 → 320 pt column floor drops
// the grid to one column and the tile row becomes 4:3 of the whole content
// width. The largest size only makes an already-decided layout taller.

/// First launch at an accessibility size — the welcome card's description is
/// the first thing the budget gives up.
#Preview("Factory state, accessibility3") {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.factory())
        .dynamicTypeSize(.accessibility3)
}

/// The tightest combination the shelf has: a short landscape viewport *and* an
/// accessibility text size, which is the pair that drives the hero's art onto
/// its 96 pt floor and spends the grid's peek to get there.
#Preview("Continue hero, landscape, accessibility3", traits: .landscapeLeft) {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.continueHero())
        .dynamicTypeSize(.accessibility3)
}

/// The ceiling, portrait: nothing about the layout is still deciding here, so
/// what this checks is purely that text at the largest supported size is not
/// clipped or overlapping.
#Preview("Continue hero, accessibility5") {
    ShelfPreviewHost(fixture: ShelfPreviewFixture.continueHero())
        .dynamicTypeSize(.accessibility5)
}
#endif
