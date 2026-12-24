import GameController
import SwiftUI
import UIKit

/// The home screen (spec §§2–3): a Continue hero, one adaptive grid of every
/// playable item, and two doors — a gear for player settings and Add for the
/// importer; files and hidden games live under Settings (spec §3.3). Replaces
/// the Play/Library `TabView`; management is reachable but never on the
/// primary path.
///
/// Composition is decided entirely by `LibraryService.shelfGames()` and the
/// pure functions in `Shelf`, which is what the hermetic tests exercise.
struct ShelfView: View {
    let library: LibraryService
    let importer: ImportService
    @Binding var lastExitCode: Int32?
    /// Where Details and Settings open on a regular-width window (issue
    /// #372). The inspector itself is `ContentView`'s; this view decides
    /// what goes in it and lends it `play` and `refresh`.
    let panelModel: ShelfPanelModel

    @State private var items: [Game] = []
    /// What the top zone shows: the welcome card, a Continue hero, or nothing.
    /// `Shelf.heroZone` decides; this only holds the answer.
    @State private var zone: Shelf.HeroZone = .empty
    /// `zone` as drawn: without the Continue hero while the launcher is in
    /// two halves, where the lower half is that game's page (issue #429).
    /// From the pose alone, so bending the device measures nothing.
    private var shownZone: Shelf.HeroZone {
        Shelf.heroZone(zone, inTwoHalves: panelModel.isSplit)
    }
    @State private var showImporter = false
    @State private var showLinkImport = false
    /// The one link download (#500), shared by **From a Link…**, a link
    /// dropped on the shelf (#550) and the Get Freedoom tile (#552), so the
    /// sheet shows a dropped link's progress and no two download at once.
    @State private var linkImport: LinkImport
    /// The Get Freedoom tile's download, on `linkImport` (#552).
    @State private var getFreedoom: GetFreedoom
    /// Whether the grid leads with the Get Freedoom tile:
    /// `LibraryService.offersFreedoom()`, read on every refresh.
    @State private var offersFreedoom = false
    /// The games on the shelf that are waiting on the Get Freedoom download
    /// (`LibraryService.needsFreedoomDownload`), and the library's
    /// `filesRevision`, both as of the last `refresh()`. What a tile and the
    /// hero draw from the files comes from these, set together with `items`,
    /// so it follows a download that lands or a file that goes, and no tile
    /// is ever redrawn for a game the shelf no longer holds.
    @State private var needsDownload: Set<UUID> = []
    @State private var filesRevision = 0
    /// True while a drag is over the shelf, for `ShelfDropHighlight`.
    @State private var dropTargeted = false
    /// The item whose tap opened the Continue / New Game / Details sheet.
    @State private var actionItem: Game?
    /// Where the game a shelf dialog is about (`anchoredGame`) is drawn: its
    /// tile, or the hero when the hero is its game. Both of the shelf's
    /// dialogs about one game, its actions and its Delete, are anchored here
    /// (`actionDialogAnchor`).
    @State private var actionAnchor: ShelfActionAnchor?
    /// Which move of the anchor the pending relayout answers; a later move
    /// supersedes it (`relayActionDialogOnceSettled`).
    @State private var actionRelayGeneration = 0

    /// The game whose page is pushed (spec §3.2): one screen for every tile,
    /// reached by navigation rather than a sheet.
    @State private var pageGame: Game?
    /// The non-base game a destructive context-menu tap is confirming removal
    /// of, via `deleteGamePrompt` on `actionDialogAnchor`.
    @State private var deleteCandidate: Game?
    @State private var showPlayerSettings = false
    @AppStorage(debugHUDUserDefaultsKey) private var debugHUD: Bool = false
    @State private var errorAlert: EngineErrorAlert?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Compact is a landscape phone and nothing else (design-system spec §9):
    /// the one height class where the hero zone goes side by side.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var compactHeight: Bool { verticalSizeClass == .compact }

    /// Width available to the hero's art and the height visible without
    /// scrolling, measured from the scroll view itself rather than from its
    /// contents: the contents are as tall as they need to be, and it is the
    /// *viewport* the hero has to fit inside (`ShelfHeroLayout`). Both start
    /// at zero, which that type reads as "not measured yet".
    @State private var heroContentWidth: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    /// The grid's top within the shelf's content, where scrolling does not
    /// move it. Only the backdrop's horizon is placed from it, which lays
    /// nothing out, so it cannot feed back into what it measures.
    @State private var gridTop: CGFloat?

    /// What the wider of the hero's two button labels needs on one line, as
    /// SwiftUI lays it out at the reader's text size (`heroButtonLabelGauge`).
    /// Zero until measured, which asks nothing of the art.
    @State private var heroButtonLabelWidth: CGFloat = 0
    /// The taller of the two labels, from the same gauge: a `Label`'s icon
    /// makes it a little taller than its text's line (issue #457). As drawn,
    /// to the pixel; the last-played rule rounds it up to the point, as it
    /// always has, and the title's cap takes it as it is (issue #493).
    @State private var heroButtonLabelHeight: CGFloat = 0
    /// The New Game label's own height, from the same gauge: the second
    /// button where the two are stacked (issue #547).
    @State private var heroNewGameLabelHeight: CGFloat = 0
    /// One line and two lines of the hero's title as SwiftUI draws them
    /// (`heroTitleLineGauge`). Zero until measured, which caps no title
    /// (issue #493).
    @State private var heroTitleOneLine: CGFloat = 0
    @State private var heroTitleTwoLines: CGFloat = 0

    /// Adaptive, and re-derived from the current Dynamic Type size rather than
    /// fixed: at accessibility sizes the wider floor fits fewer columns, which
    /// is spec §5's "drops columns rather than shrinking text".
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: tileMinimumWidth), spacing: gridSpacing)]
    }

    /// The grid's tile floor for the width the shelf has been measured at:
    /// the phone floor until that is known and on anything phone-sized, a
    /// wider one on a wide window (issue #353). One property, because the
    /// column definition and the hero zone's budget must agree on it.
    private var tileMinimumWidth: CGFloat {
        Theme.gridMinimumTileWidth(for: dynamicTypeSize, contentWidth: heroContentWidth)
    }

    /// The shape of a grid tile in this window: 4:3, or wider where a tile of
    /// that shape would be taller than the viewport (issue #431).
    ///
    /// Worked out, not measured: the column's width is the arithmetic
    /// `ShelfHeroLayout.gridColumnWidth` already does for the hero's budget,
    /// over the scroll view's own width and height. Neither of those follows
    /// the shelf's content (issue #437), and a tile's own frame is never read.
    private var tileAspectRatio: CGFloat {
        PlayableTileLayout.tileAspectRatio(
            width: ShelfHeroLayout.gridColumnWidth(contentWidth: heroContentWidth,
                                                   minimum: tileMinimumWidth,
                                                   spacing: gridSpacing),
            viewportHeight: viewportHeight,
            contentPadding: contentPadding)
    }

    /// The bottom of the first tile row with the shelf scrolled to its top,
    /// from the safe area's top: what `ShelfBackdrop` keeps its pool below.
    private var firstRowBottom: CGFloat? {
        guard let gridTop, heroContentWidth > 0 else { return nil }
        return gridTop + ShelfHeroLayout.gridColumnWidth(
            contentWidth: heroContentWidth, minimum: tileMinimumWidth, spacing: gridSpacing) / tileAspectRatio
    }

    init(library: LibraryService, importer: ImportService, lastExitCode: Binding<Int32?>,
         panelModel: ShelfPanelModel) {
        self.library = library
        self.importer = importer
        _lastExitCode = lastExitCode
        self.panelModel = panelModel
        let links = LinkImport(importer: importer, downloader: .forThisLaunch())
        _linkImport = State(initialValue: links)
        _getFreedoom = State(initialValue: GetFreedoom(link: links, library: library))
    }

    var body: some View {
        // The content is laid out at, and reports, the width the scroll view
        // is offered and nothing else. The scroll view is measured below to
        // size the hero, and a scroll view follows content that reports
        // wider than offered: without this the measurement fed itself and a
        // launch could spin for ever (issue #437). Not the scroll view's own
        // width either: that follows the content too, and a column opening
        // beside the shelf left it wider than its column and cut (issue #469).
        OfferedWidthScrollView {
            ScrollViewReader { scroller in
                VStack(alignment: .leading,
                       spacing: ShelfHeroLayout.sectionSpacing(compactHeight: compactHeight)) {
                    switch shownZone {
                    case .welcome: welcomeCard
                    case .resume(let game): hero(for: game).id(game.id)
                    case .empty: EmptyView()
                    }
                    LazyVGrid(columns: columns, spacing: gridSpacing) {
                        // First, before the games: on the empty shelf it
                        // is the one thing to play (#552). Not a game, so
                        // it does not count toward the Add Games hint.
                        if offersFreedoom {
                            getFreedoomTile
                        }
                        // Not `items`: the hero's game would otherwise repeat as
                        // the first tile directly beneath itself. `Shelf.gridItems`
                        // owns that rule and is where it is tested.
                        ForEach(Shelf.gridItems(from: items, heroZone: shownZone)) { item in
                            tile(for: item).id(item.id)
                        }
                        if Shelf.showsAddHint(itemCount: items.count) {
                            addHintTile
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named(Self.contentSpace)).minY
                    } action: { gridTop = $0 }
                }
                .padding(contentPadding)
                .coordinateSpace(.named(Self.contentSpace))
                // A turn, a resized window or a change of pose can leave the
                // game whose actions or Delete is up out of view: landscape's shorter
                // window, or a tile low in a scrolled shelf whose columns
                // changed. It is brought back the least distance, so the
                // actions keep pointing at something on screen.
                .onChange(of: heroContentWidth) { revealActionItem(scroller) }
                .onChange(of: viewportHeight) { revealActionItem(scroller) }
                .onChange(of: panelModel.isSplit) { revealActionItem(scroller) }
            }
        }
        // A tile's actions are presented from here, above the lazy grid, and
        // only their anchor follows the tile. From iOS 26 a confirmation
        // dialog on an iPhone is a popover anchored to the view carrying it:
        // on the shelf's root, every tile's actions pointed at the screen's
        // middle (issue #532); on the tile itself, they went with the tile
        // when the grid rebuilt it for a turn of the phone, and when the
        // hero took its game back on opening a Duo flat (review of pull
        // request 536). Here the dialog lives as long as the shelf does and
        // points at whatever draws the game now.
        .coordinateSpace(.named(Self.actionAnchorSpace))
        .overlay(alignment: .topLeading) { actionDialogAnchor }
        // Measured round the ScrollView, at what it is offered, so this is the
        // viewport: what is visible between the toolbar and the home
        // indicator, less the padding above.
        // Rotation and window resizing both re-fire it.
        //
        // `proxy.size` is already that region -- 724 pt on an iPhone 17 Pro --
        // with the bars outside it reported separately as `safeAreaInsets`.
        // Subtracting those again (as this did until 2026-09-30) under-measured
        // the viewport by 150 pt, so the hero zone's budget was spent against
        // a screen 20% shorter than the one it was drawn on. See
        // `docs/learnings/geometry-proxy-size-already-excludes-safe-area.md`.
        .onGeometryChange(for: CGSize.self) { proxy in
            CGSize(width: proxy.size.width - contentPadding * 2,
                   height: proxy.size.height)
        } action: { size in
            heroContentWidth = size.width
            viewportHeight = size.height
        }
        // The hero's budget is spent against that height, so scrolling must
        // not move it: on a closed iPhone Duo the bar minimizes as the shelf
        // scrolls under it, and by default the safe area followed it, 562 pt
        // at rest and growing with every frame of a scroll (issue #624).
        .barMinimizationKeepsTheSafeArea()
        .background { ShelfBackdrop(firstRowBottom: firstRowBottom) }
        // The title stays set — it is the back button's label on the game
        // page and what `navigationBars["Waddle"]` matches — but what the bar
        // *shows* is the wordmark (design-system spec §5): the one retro
        // element in the shell, and the thing that ties it to the icon.
        .navigationTitle("Waddle")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        // Pushed, not presented (spec §3.2): one page for every tile, and no
        // second sheet to promote after the first dismisses.
        .navigationDestination(item: $pageGame) { game in
            // The page's presentation state is the panel model's, so a
            // page that moves to the lower half when the device is bent
            // takes its open dialog with it (issue #429).
            GamePageView(game: game, library: library,
                         onPlay: { play($0, mode: $1) },
                         onChanged: refresh,
                         onClose: { pageGame = nil },
                         presentation: panelModel.gamePagePresentation(for: game),
                         getFreedoom: getFreedoom)
                .environment(\.panelHost, panelModel.columnHost)
                .onDisappear { if pageGame == nil { panelModel.pageClosed(game) } }
                .modifier(freedoomOfferAlert(whilePagePushed: true))
                .modifier(engineErrorAlert(whilePagePushed: true))
        }
        // .overlay, not .safeAreaInset -- a conditionally-empty safeAreaInset
        // directly above a ScrollView/LazyVGrid crashed SwiftUI's layout engine
        // here (HVGrid.minorGeometry, SwiftUI internal, iOS 26.2 SDK).
        .overlay(alignment: .bottom) {
            if debugHUD {
                Text("Waddle \(BuildInfo.commit) (\(BuildInfo.branch)) · built \(BuildInfo.builtAt)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.vertical, 4)
                    .padding(.horizontal, Theme.Spacing.sm)
                    // Over the pool, where no translucent bed would do.
                    .waddleBanner()
                    .accessibilityIdentifier("buildInfoLabel")
            }
        }
        // `onDismiss: refresh`, not just `.onAppear` on this view: Settings is
        // a sheet, so dismissing it never re-runs the presenter's `onAppear`.
        // Files and Hidden Games live under Settings and can restore or
        // delete WADs, and without this the shelf would keep showing stale
        // tiles until some other trigger happened to call `refresh()`.
        // The crash sheet (issue #750), raised only over a clear shelf.
        .modifier(CrashReportOfferModifier(library: library, shelfIsOnTop: pageGame == nil,
                                           panelIsOpen: panelModel.panel != nil,
                                           presentationsAreHeld: panelModel.presentationsHeld))
        .sheet(isPresented: $showPlayerSettings, onDismiss: {
            panelModel.settingsSheetClosed()
            refresh()
        }) {
            PlayerSettingsView(library: library, presentation: panelModel.settingsPresentation)
                .environment(\.panelHost, panelModel.columnHost)
        }
        // The panel's content is built at the root, but starting a session
        // and reloading the shelf are this view's, and so is the Get
        // Freedoom download a game's page shows (issue #568). Closing the panel
        // refreshes for the same reason dismissing the Settings sheet does:
        // Files and Hidden Games under it can change what the shelf shows.
        .onAppear {
            panelModel.play = { play($0, mode: $1) }
            panelModel.changed = { refresh() }
            panelModel.getFreedoom = getFreedoom
        }
        .onChange(of: panelModel.panel) { _, panel in
            if panel == nil { refresh() }
        }
        // Bent with a page pushed or the Settings sheet up, which is how a
        // compact window has them (a closed iPhone Duo opened straight to
        // half open): each moves to the lower half, where it would have
        // opened in this pose. Left alone, the page would take the shelf's
        // half and the sheet would lie across the fold (issue #429).
        .onChange(of: panelModel.isSplit) { _, isSplit in
            guard isSplit else { return }
            // The panel is set before the sheet or the page goes, so that
            // when it has gone its state is seen to have moved, not closed.
            if showPlayerSettings {
                panelModel.panel = .settings
                showPlayerSettings = false
            } else if let game = pageGame {
                panelModel.panel = .game(game)
                pageGame = nil
            }
        }
        #if DEBUG
        // Test-only seam, same WADDLE_* family as the others: opens the
        // panel at launch so a capture can show it without a gesture. On an
        // open iPhone Duo nothing synthetic can long-press a tile to reach
        // Details (`docs/learnings/iphone-duo-simulator-traps.md`).
        // `settings`, or a game's name. Never set in production.
        .task {
            guard let wanted = ProcessInfo.processInfo.environment["WADDLE_OPEN_PANEL"] else { return }
            try? await Task.sleep(for: .milliseconds(800))
            guard panelModel.opensInPanel else { return }
            if wanted == "settings" {
                panelModel.panel = .settings
            } else if let game = items.first(where: { $0.name == wanted }) {
                panelModel.panel = .game(game)
            }
        }
        #endif
        // The welcome card's Add Your Games opens the same importer the
        // toolbar's Add button and the ghost tile do, down to the accepted
        // types (spec §4).
        .wadFileImporter(isPresented: $showImporter, importer: importer) { _ in
            refresh()
        }
        // A file dropped on the shelf -- from Finder onto a Mac window, or
        // from Files in an iPad's Split View -- goes the picker's way (#481).
        // A link dropped from Safari beside Waddle is downloaded as From a
        // Link… does, in its sheet, which opens to show the progress (#550).
        .wadDropDestination(importer: importer, links: linkImport, isTargeted: $dropTargeted,
                            onLinkDownloadsStarted: showDroppedLinkProgress) { _ in
            refresh()
        }
        .overlay {
            if dropTargeted {
                ShelfDropHighlight().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        #if DEBUG
        // Test-only seam, as WADDLE_OPEN_PANEL is: holds the Get Freedoom
        // tile in one state (#552), so a capture can show each with no
        // network. `downloading`, `importing`, `offline` or `checksum`.
        // Never set in production.
        .task {
            switch ProcessInfo.processInfo.environment["WADDLE_TEST_GET_FREEDOOM"] {
            case "downloading":
                getFreedoom.forcedState = .downloading(received: 10_150_000, expected: FreedoomRelease.byteCount)
            case "importing":
                getFreedoom.forcedState = .importing
            case "offline":
                getFreedoom.forcedState = .offered(failure: GetFreedoom.shortReason(.offline))
            case "checksum":
                getFreedoom.forcedState = .offered(failure: GetFreedoom.shortReason(.checksumMismatch))
            default:
                break
            }
        }
        #endif
        #if DEBUG
        // Test-only seam, as WADDLE_OPEN_PANEL is: shows the drop highlight
        // with no drag in progress, so a capture can show it. Nothing
        // synthetic can hold a drag from Files over the shelf. Never set in
        // production.
        .task {
            if ProcessInfo.processInfo.environment["WADDLE_SHOW_DROP_TARGET"] == "1" {
                dropTargeted = true
            }
        }
        // Test-only seam, as above: drops the space-separated links in
        // WADDLE_DROP_LINKS on the shelf at launch, each built as WebKit
        // builds a dragged link (an NSURL and the same URL as text), so a
        // capture can show a dropped link's progress and its notice (#550).
        // Never set in production.
        .task {
            guard let links = ProcessInfo.processInfo.environment["WADDLE_DROP_LINKS"] else { return }
            try? await Task.sleep(for: .milliseconds(800))
            let providers = links.split(separator: " ").compactMap { link -> NSItemProvider? in
                guard let url = URL(string: String(link)) else { return nil }
                let provider = NSItemProvider(object: url as NSURL)
                provider.registerObject(String(link) as NSString, visibility: .all)
                return provider
            }
            WADDrop.handleDrop(providers, into: importer, links: linkImport,
                               onLinkDownloadsStarted: showDroppedLinkProgress,
                               onOutcome: { _ in refresh() })
        }
        #endif
        .sheet(isPresented: $showLinkImport) {
            LinkImportSheet(model: linkImport)
        }
        // The sheet closes once the last queued link has ended, however it
        // was started.
        .onChange(of: linkImport.isBusy) { _, busy in
            if !busy { showLinkImport = false }
        }
        .modifier(freedoomOfferAlert(whilePagePushed: false))
        .modifier(engineErrorAlert(whilePagePushed: false))
        .onAppear {
            refresh()
            #if DEBUG || WADDLE_PROFILE_HARNESS
            startProfileSessionIfRequested()
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .libraryDidChange)) { _ in refresh() }
        #if DEBUG || WADDLE_PROFILE_HARNESS
        .onReceive(NotificationCenter.default.publisher(for: ProfileHarness.adoptionDidFinish)) { _ in
            startProfileSessionIfRequested()
        }
        #endif
    }

    // Split out of `body`: a toolbar this size inline was enough for the Swift
    // type checker to give up entirely ("failed to produce diagnostic for
    // expression") rather than report a real error.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // No interpolation: a 15 px pixel face at `Theme.wordmarkHeight`
            // is an integer number of device pixels per source pixel, and
            // smoothing it is what turns a crisp bevel into mush.
            Image("WaddleWordmark")
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(height: Theme.wordmarkHeight)
                .accessibilityLabel("Waddle")
                .accessibilityAddTraits(.isHeader)
        }
        ToolbarItem(placement: .navigationBarLeading) {
            Button {
                openSettings()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            // Identifier kept from the gear *menu* this button replaces: it is
            // the same door in the same place, and `ShipUITests` addresses it
            // by this name on its way to About.
            .accessibilityIdentifier("touchSchemeMenu")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            // The one import door (spec §3.4): From Files… opens the same
            // importer the welcome card and the ghost tile do; From a Link…
            // is the only way in that downloads (#500).
            Menu {
                Button {
                    showImporter = true
                } label: {
                    Label("From Files…", systemImage: "folder")
                }
                .accessibilityIdentifier("importFromFiles")
                Button {
                    showLinkImport = true
                } label: {
                    Label("From a Link…", systemImage: "link")
                }
                .accessibilityIdentifier("importFromLink")
                // Not while the Get Freedoom tile downloads: the sheet is
                // for a link's download (#552). A dropped link's still
                // opens it, to show the progress (#550).
                .disabled(getFreedoom.ownsDownload)
            } label: {
                Label("Add", systemImage: "plus")
            }
            .accessibilityIdentifier("importButton")
        }
    }

    /// Opens From a Link… on the download of a link dropped on the shelf
    /// (#550), unless it has already ended.
    private func showDroppedLinkProgress() {
        if linkImport.isBusy { showLinkImport = true }
    }

    /// A game's page: beside the library on a regular-width window, pushed
    /// on a compact one (issue #372). What a tap on a tile does is the same
    /// everywhere; this is only where Details lands.
    private func openDetails(_ game: Game) {
        if panelModel.opensInPanel {
            panelModel.panel = .game(game)
        } else {
            pageGame = game
        }
    }

    /// Settings: the same panel on a regular-width window, the sheet on a
    /// compact one.
    private func openSettings() {
        if panelModel.opensInPanel {
            panelModel.panel = .settings
        } else {
            showPlayerSettings = true
        }
    }

    /// The game whose actions or whose Delete confirmation is up: the one
    /// `actionDialogAnchor` follows. A tap opens the first and the long-press
    /// menu the second, and the menu cannot open over the actions' popover,
    /// so they are never both set.
    private var anchoredGame: Game? { actionItem ?? deleteCandidate }

    /// Up once the item's anchor has been measured, so the popover never
    /// opens pointing at the last game's.
    private var actionDialogShown: Binding<Bool> {
        Binding(get: { actionItem != nil && actionAnchor?.id == actionItem?.id },
                set: { if !$0 { actionItem = nil } })
    }

    /// `deleteCandidate`, once its anchor has been measured: the same rule as
    /// `actionDialogShown`, for the Delete confirmation.
    private var deletePromptGame: Binding<Game?> {
        Binding(get: { deleteCandidate.flatMap { actionAnchor?.id == $0.id ? $0 : nil } },
                set: { deleteCandidate = $0 })
    }

    static let actionAnchorSpace = "shelfActionAnchor"
    private static let contentSpace = "shelfContent"

    /// A clear view over whatever draws the game whose actions or Delete
    /// confirmation is up, carrying both dialogs. It is not in the grid, so
    /// nothing the grid does to its tiles takes a dialog down; when the tile
    /// leaves the screen it stays where the tile was last seen until the
    /// tile is back. The Delete confirmation was on the shelf's root and
    /// pointed at the top of the screen from every tile (issue #535); the
    /// game page keeps its own, on the page.
    private var actionDialogAnchor: some View {
        let rect = actionAnchor?.rect ?? .zero
        return Color.clear
            .frame(width: max(rect.width, 1), height: max(rect.height, 1))
            .confirmationDialog(actionItem?.name ?? "", isPresented: actionDialogShown,
                                titleVisibility: .visible, presenting: actionItem) { item in
                Button("Continue") { play(item, mode: .continueNewest) }
                    .accessibilityIdentifier("continueAction")
                Button("New Game") { play(item, mode: .newGame) }
                    .accessibilityIdentifier("newGameAction")
                Button("Details") { openDetails(item) }
                    .accessibilityIdentifier("detailsAction")
            }
            .deleteGamePrompt(game: deletePromptGame, library: library) { deleted in
                // Its page may be open beside the shelf, where the page's own
                // close cannot reach it (issue #570).
                panelModel.gameDeleted(deleted)
                refresh()
            }
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Put behind the view that draws `game` (its tile, or the hero): while
    /// `game`'s actions or Delete confirmation are up, it reports where that
    /// view is, which is all the dialogs' anchor follows.
    @ViewBuilder
    private func actionAnchorReporter(for game: Game) -> some View {
        if anchoredGame?.id == game.id {
            Color.clear.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(Self.actionAnchorSpace))
            } action: { rect in
                let moved = actionAnchor?.id == game.id && actionAnchor?.rect != rect
                actionAnchor = ShelfActionAnchor(id: game.id, rect: rect)
                if moved { relayActionDialogOnceSettled() }
            }
        }
    }

    /// Lays the actions' popover out afresh once its anchor has stopped
    /// moving. SwiftUI keeps the popover's source rect on the anchor as it
    /// moves, but UIKit places a popover only when it is presented and when
    /// its container lays out, which a change of window size causes and a
    /// move within an unchanged window does not. So after a Duo's change of
    /// pose, where the hero comes back over the tile's place, the popover
    /// stayed where the tile had put it: pointing into the hero on an
    /// iPhone 18 Pro, 30 pt below it on an iPhone Duo, which is the device
    /// this pose belongs to (re-review of pull request 536). Re-presenting
    /// the dialog was tried and left the popover at the hero's place after
    /// bending again; laying out its container is what moved it, every time.
    private func relayActionDialogOnceSettled() {
        actionRelayGeneration += 1
        let generation = actionRelayGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard generation == actionRelayGeneration, anchoredGame != nil else { return }
            ShelfActionPopover.layOutAgain()
        }
    }

    private func revealActionItem(_ scroller: ScrollViewProxy) {
        guard let id = anchoredGame?.id else { return }
        scroller.scrollTo(id)
    }

    /// The inset around the whole shelf. Named because the hero's own width is
    /// derived from it above, and a `.padding()` that means one thing to the
    /// layout and another to the measurement would cap the hero against a
    /// width it is not drawn at.
    private var contentPadding: CGFloat { 16 }

    /// Grid gap, shared by the column definition and the row spacing below, so
    /// the width `ShelfHeroLayout` reasons about is the width actually drawn.
    ///
    /// 20, deliberately off the outer padding's 16: with every interval equal
    /// the screen has no rhythm, and between two edge-to-edge art tiles a
    /// 16 pt gap disappears entirely (2026-08-21 design pass). Two columns
    /// still fit the narrowest supported phone — the 360 pt mini gives
    /// (328 − 20) / 2 = 154 pt tiles against the 150 pt floor, and
    /// `ShelfHeroLayoutTests` pins that arithmetic off its boundary.
    private var gridSpacing: CGFloat { 20 }

    /// Whether the welcome card can afford its description line on this
    /// viewport (spec §4 vs. the shelf staying playable in one tap).
    ///
    /// The heights come from `UIFont` rather than from constants, the same
    /// way `heroCaptionHeight` below does: every row of the card grows at
    /// accessibility text sizes, and so does the tile row it has to leave room
    /// for, so a budget written against the default size would clear a card
    /// that does not fit.
    private var showsWelcomeDescription: Bool {
        ShelfHeroLayout.welcomeCardShowsDescription(
            viewportHeight: viewportHeight,
            contentWidth: heroContentWidth,
            tileMinimumWidth: tileMinimumWidth,
            contentPadding: contentPadding,
            gridSpacing: gridSpacing,
            fullCardHeight: ShelfHeroLayout.welcomeCardHeight(
                descriptionHeight: welcomeDescriptionHeight,
                buttonHeight: welcomeButtonHeight,
                compactHeight: compactHeight),
            compactHeight: compactHeight)
    }

    /// `WaddlePrimaryButtonStyle` with its `minHeight`, so the row is the
    /// taller of that floor and the label's own line box plus the style's
    /// vertical padding.
    private var welcomeButtonHeight: CGFloat {
        max(Theme.minimumTapTarget,
            UIFont.preferredFont(forTextStyle: .body).lineHeight
                + Theme.buttonVerticalPadding * 2)
    }

    /// The description as it actually wraps at this width and text size —
    /// two lines by default, more at accessibility sizes, which is the whole
    /// reason this is measured instead of assumed.
    private var welcomeDescriptionHeight: CGFloat {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        var inner = heroContentWidth - ShelfHeroLayout.welcomeCardPadding * 2
        // Beside the button the tagline has half the card, less the gap.
        if compactHeight { inner = (inner - ShelfHeroLayout.welcomeCardRowSpacing) / 2 }
        guard inner > 0 else { return font.lineHeight }
        let box = (welcomeDescription as NSString).boundingRect(
            with: CGSize(width: inner, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        return ceil(box.height)
    }

    /// One copy, because it is both rendered and measured: what the card
    /// says depends on what is under it (`Shelf.welcomeDescription`).
    private var welcomeDescription: String {
        Shelf.welcomeDescription(offersFreedoom: offersFreedoom, shelfHasGames: !items.isEmpty)
    }

    /// Gap between the hero's art, title and Continue line.
    private var heroCaptionSpacing: CGFloat { ShelfHeroLayout.captionSpacing }

    /// What the hero's title and Continue line need below the art, measured
    /// rather than assumed: `UIFont` already carries the reader's Dynamic Type
    /// setting, so at accessibility sizes this reserves the taller block those
    /// two lines really occupy instead of a default-size constant that would
    /// leave the caption hanging off the bottom of a landscape phone -- the
    /// same reason `columns` re-derives its floor from `dynamicTypeSize`.
    private var heroCaptionHeight: CGFloat {
        UIFont.preferredFont(forTextStyle: .title2).lineHeight
            + UIFont.preferredFont(forTextStyle: .subheadline).lineHeight
            + heroCaptionSpacing * 2
    }

    /// The first-launch welcome card (spec §4): app name, one line, and the
    /// primary **Add Your Games** button. It sits in the hero zone because on a
    /// factory-state library there is no Continue hero to occupy it, and the
    /// first tile row stays on the shelf immediately below: the Get Freedoom
    /// tile on a new install (#505), the Freedoom games once they are here.
    /// One tap on that row gets or plays Freedoom with nothing else added,
    /// which is the property the card must not get in the way of.
    ///
    /// Deliberately not a `Button` wrapping the whole card: only the labelled
    /// control acts, so a reader dragging the shelf past it cannot start a file
    /// picker by accident.
    private var welcomeCard: some View {
        // No app-name row (spec §4, amended 2026-08-21): the navigation title
        // directly above this card already says "Waddle", and a first launch
        // was greeting the player with the name twice in a row.
        // Tagline over button, or beside it on a landscape phone (design-system
        // spec §9), where a stacked card would push the first tile row off the
        // fold before the tagline had earned its place.
        Group {
            switch ShelfHeroLayout.arrangement(compactHeight: compactHeight) {
            case .stacked:
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    welcomeDescriptionText
                    welcomeButton
                }
            case .sideBySide:
                HStack(alignment: .center, spacing: Theme.Spacing.md) {
                    welcomeDescriptionText
                        .frame(maxWidth: .infinity, alignment: .leading)
                    welcomeButton
                        .frame(maxWidth: .infinity)
                }
            }
        }
        // `waddleCard` pads by `Theme.Spacing.base`, which is
        // `ShelfHeroLayout.welcomeCardPadding` -- the measured card height
        // depends on the two agreeing.
        .waddleCard()
        .accessibilityIdentifier("welcomeCard")
    }

    /// Dropped on viewports where the card would otherwise push the first
    /// tile row past the fold -- see
    /// `ShelfHeroLayout.welcomeCardShowsDescription`. The button is what spec
    /// §4 leads with; the sentence is the part that can go when "playable in
    /// one tap" is the thing at stake.
    @ViewBuilder
    private var welcomeDescriptionText: some View {
        if showsWelcomeDescription {
            Text(welcomeDescription)
                .font(Theme.Typography.secondary)
                .foregroundStyle(Color.appSecondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Adding games is this screen's primary action while it is on screen,
    /// and spec §5 names it as one of the two that wear the single accent
    /// (the other being Continue, which by §4's rule cannot be showing at the
    /// same time). The primary style owns the dark label the light accent
    /// needs.
    private var welcomeButton: some View {
        Button {
            showImporter = true
        } label: {
            AddYourGamesLabel()
        }
        .buttonStyle(.waddlePrimary)
        .accessibilityIdentifier("addYourGamesButton")
    }

    /// The Continue hero: full-width art, title, and when it was last played.
    /// One tap resumes its newest save. It keeps the art's own wide shape
    /// rather than the 3:4 tile crop — spec §5 has the hero spanning the width.
    ///
    /// Its height, though, is capped against the viewport rather than left to
    /// the aspect ratio: at full width on a landscape phone that ratio asks
    /// for more height than the whole screen has, which used to push the grid
    /// — and this hero's own caption — below the fold. `ShelfHeroLayout` owns
    /// that arithmetic and is where it is tested.
    private func hero(for game: Game) -> some View {
        Group {
            switch heroArrangement {
            case .stacked:
                // One button, art over caption: a tap anywhere resumes.
                Button {
                    play(game, mode: .continueNewest)
                } label: {
                    VStack(alignment: .leading, spacing: heroCaptionSpacing) {
                        heroArt(game, height: stackedHeroArtHeight)
                        HeroStackedCaption(title: game.name, lastPlayed: game.lastPlayed)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("continueHero")
                .accessibilityLabel("Continue \(TileAccessibility.label(for: game))")
            case .sideBySide:
                // Art beside its caption: a landscape phone (design-system
                // spec §9), where stacked art was on its 96 pt floor, and a
                // wide window, where it was a banner it could not fill
                // (issue #371). The row beside the art has room for the two
                // actions as buttons, so they are buttons.
                HStack(alignment: .top, spacing: ShelfHeroLayout.sideBySideSpacing) {
                    Button {
                        play(game, mode: .continueNewest)
                    } label: {
                        heroArt(game, height: ShelfHeroLayout.sideBySideArtHeight(
                            contentWidth: heroContentWidth, viewportHeight: viewportHeight,
                            captionMinimumWidth: heroButtonMinimumWidth))
                            .frame(width: ShelfHeroLayout.sideBySideArtWidth(
                                contentWidth: heroContentWidth, viewportHeight: viewportHeight,
                                captionMinimumWidth: heroButtonMinimumWidth))
                    }
                    .buttonStyle(.plain)
                    // The art is a second, larger target for the Continue
                    // button beside it. VoiceOver gets the button, not both.
                    .accessibilityHidden(true)
                    sideBySideHeroCaption(game)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background { heroButtonLabelGauge }
                .background { heroTitleLineGauge }
            }
        }
        .contextMenu { contextMenuItems(for: game) }
        // Opening a Duo flat brings the hero back and takes its game's tile
        // out of the grid; the game's actions move here with it.
        .background { actionAnchorReporter(for: game) }
    }

    /// Where the hero puts its art for the window it is in. `ShelfHeroLayout`
    /// owns the rule and is where it is tested.
    private var heroArrangement: ShelfHeroLayout.Arrangement {
        ShelfHeroLayout.arrangement(compactHeight: compactHeight,
                                    contentWidth: heroContentWidth,
                                    stackedArtHeight: stackedHeroArtHeight)
    }

    /// The art's height when it sits over its caption, capped against the
    /// viewport so the first tile row stays above the fold.
    private var stackedHeroArtHeight: CGFloat {
        ShelfHeroLayout.artHeight(
            contentWidth: heroContentWidth,
            viewportHeight: viewportHeight,
            captionHeight: heroCaptionHeight,
            gridPeek: ShelfHeroLayout.gridPeek(
                contentWidth: heroContentWidth,
                tileMinimumWidth: tileMinimumWidth,
                gridSpacing: gridSpacing,
                contentPadding: contentPadding,
                viewportHeight: viewportHeight))
    }

    /// The caption beside the art: title, when it was last played, and the
    /// two things to do with it. The same buttons, in the same styles, as the
    /// game page's (design-system spec §3): Continue is the primary action
    /// and wears the accent, New Game sits next to it.
    private func sideBySideHeroCaption(_ game: Game) -> some View {
        let captionWidth = ShelfHeroLayout.sideBySideCaptionWidth(
            contentWidth: heroContentWidth, viewportHeight: viewportHeight,
            captionMinimumWidth: heroButtonMinimumWidth)
        let lastPlayed = game.lastPlayed.map(HeroSideBySideCaption.lastPlayedText)
        let category = UIContentSizeCategory(dynamicTypeSize)
        // In a row where the caption holds two buttons as wide as the wider
        // label, stacked where it does not. `ShelfHeroLayout` owns the rule
        // and is where it is tested; `ViewThatFits` asked a different
        // question and let through rows that cut "New Game".
        let buttonArrangement = ShelfHeroLayout.buttonArrangement(
            captionWidth: captionWidth, buttonMinimumWidth: heroButtonMinimumWidth)
        let titleLines = HeroSideBySideCaption.titleLineCount(game.name, width: captionWidth, category: category)
        let titleLineStep = heroTitleOneLine > 0 ? heroTitleTwoLines - heroTitleOneLine : 0
        let continueHeight = HeroSideBySideCaption.buttonHeight(labelHeight: heroButtonLabelHeight)
        let newGameHeight = HeroSideBySideCaption.buttonHeight(labelHeight: heroNewGameLabelHeight)
        // Whose bottom the rules below keep inside the viewport: New Game's
        // where the buttons are stacked and it can be kept whole (issue
        // #547), Continue's otherwise (`sideBySideBoundArrangement`).
        let boundArrangement = ShelfHeroLayout.sideBySideBoundArrangement(
            viewportHeight: viewportHeight, contentPadding: contentPadding,
            titleFirstLine: heroTitleOneLine, buttonHeight: continueHeight,
            newGameButtonHeight: newGameHeight, buttonArrangement: buttonArrangement)
        // The last-played line gives way where it would push Continue below
        // the viewport (issue #457): arithmetic over the reader's fonts at the
        // caption's width, never a frame of the caption's own, and exactly
        // the rule `main` had. Where New Game is the bound it must leave New
        // Game whole too, worked out from the title and buttons as drawn
        // (the gauges), as the title's cap is: the rounded-up heights of the
        // first check, carried down to New Game, dropped the line where the
        // caption with it fitted by up to 3 pt (review of pull request 553).
        let showsLastPlayed = lastPlayed.map { text in
            let lastPlayedHeight = HeroSideBySideCaption.lastPlayedHeight(text, width: captionWidth,
                                                                          category: category)
            let continueFits = ShelfHeroLayout.sideBySideCaptionShowsLastPlayed(
                viewportHeight: viewportHeight,
                contentPadding: contentPadding,
                titleHeight: HeroSideBySideCaption.titleHeight(game.name, width: captionWidth,
                                                               category: category),
                lastPlayedHeight: lastPlayedHeight,
                buttonHeight: HeroSideBySideCaption.buttonHeight(labelHeight: ceil(heroButtonLabelHeight)),
                newGameButtonHeight: HeroSideBySideCaption.buttonHeight(labelHeight: ceil(heroNewGameLabelHeight)),
                buttonArrangement: .row)
            guard continueFits, boundArrangement == .column else { return continueFits }
            return ShelfHeroLayout.sideBySideCaptionShowsLastPlayed(
                viewportHeight: viewportHeight,
                contentPadding: contentPadding,
                titleHeight: ShelfHeroLayout.titleHeight(lines: titleLines, firstLine: heroTitleOneLine,
                                                         lineStep: titleLineStep),
                lastPlayedHeight: lastPlayedHeight,
                buttonHeight: continueHeight,
                newGameButtonHeight: newGameHeight,
                buttonArrangement: .column)
        } ?? false
        // Where the buttons still end below the viewport without the line,
        // the title gives way next: capped at the lines that leave them whole,
        // never fewer than one (issues #493 and #547). Nil, no cap, wherever
        // they fit.
        let titleLineLimit = showsLastPlayed ? nil : ShelfHeroLayout.sideBySideTitleLineLimit(
            viewportHeight: viewportHeight,
            contentPadding: contentPadding,
            titleLines: titleLines,
            titleFirstLine: heroTitleOneLine,
            titleLineStep: titleLineStep,
            buttonHeight: continueHeight,
            newGameButtonHeight: newGameHeight,
            buttonArrangement: boundArrangement)
        return HeroSideBySideCaption(
            title: game.name,
            titleLineLimit: titleLineLimit,
            lastPlayed: showsLastPlayed ? lastPlayed : nil,
            buttonArrangement: buttonArrangement,
            buttonsDisabled: game.baseID == nil,
            continueAccessibilityLabel: "Continue \(TileAccessibility.label(for: game))",
            onContinue: { play(game, mode: .continueNewest) },
            onNewGame: { play(game, mode: .newGame) })
    }

    /// The narrowest caption column that shows either button's label whole:
    /// the wider label plus the button style's padding either side of it.
    /// `ShelfHeroLayout.sideBySideArtHeight` takes it out of the art's half.
    private var heroButtonMinimumWidth: CGFloat {
        heroButtonLabelWidth > 0 ? heroButtonLabelWidth + Theme.Spacing.base * 2 : 0
    }

    /// The two labels at their natural width, never drawn: measured from the
    /// views themselves rather than from `UIFont`, because a `Label`'s icon
    /// and the gap after it are SwiftUI's to size and both grow with the text.
    /// At the largest accessibility size a label is wider than half the row
    /// of an open iPhone Duo turned tall, and the buttons were cut to
    /// "Contin…" and "New Ga…" (issue #424).
    ///
    /// One over the other, so the gauge is as wide as the wider label and as
    /// tall as the taller. It is laid out on its own, at its ideal size, so
    /// nothing the hero draws can change what it reads.
    private var heroButtonLabelGauge: some View {
        ZStack {
            HeroSideBySideCaption.continueLabel
            // Its own height too: stacked under Continue, New Game is the
            // caption's bottom (issue #547), and its glyph draws it a pixel
            // shorter than Continue at the accessibility sizes.
            HeroSideBySideCaption.newGameLabel
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroNewGameLabelHeight = $0 }
        }
        .font(Theme.Typography.button)
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGSize.self) { proxy in
            CGSize(width: ceil(proxy.size.width), height: proxy.size.height)
        } action: { size in
            heroButtonLabelWidth = size.width
            heroButtonLabelHeight = size.height
        }
    }

    /// One line and two lines of the hero's title font, never drawn: what
    /// SwiftUI gives a title's first line and each line after it. The step is
    /// the text style's own leading, not `UIFont.lineHeight`, and the first
    /// line is rounded to the display's pixel; both come from SwiftUI's
    /// layout at this window's display scale, so nothing here assumes one.
    /// Fixed text laid out at its ideal size, so the title it is used to cap
    /// cannot change what it reads (issue #493).
    private var heroTitleLineGauge: some View {
        ZStack {
            HeroSideBySideCaption.titleLineGauge(lines: 1)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroTitleOneLine = $0 }
            HeroSideBySideCaption.titleLineGauge(lines: 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroTitleTwoLines = $0 }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private func heroArt(_ game: Game, height: CGFloat) -> some View {
        TitleArtView(game: game, library: library,
                     aspectRatio: Theme.heroAspectRatio,
                     height: height, filesRevision: filesRevision)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
    }

    /// The ghost tile closing a small library's grid (spec §5, amended
    /// 2026-08-21): the same slot, shape and radius as a real tile, drawn as
    /// a dashed outline so it reads as an invitation rather than a game: the
    /// accent, in whole 2 pt pixels like the wall's. Its words stand on the
    /// card surface, since secondary text may not sit on the wall (#709). Same
    /// action as **Add Your Games**; `Shelf.showsAddHint` decides when it
    /// appears at all.
    private var addHintTile: some View {
        Button {
            showImporter = true
        } label: {
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color.appSurface)
                .strokeBorder(Color.appAccent, style: Self.addHintStroke)
                .aspectRatio(tileAspectRatio, contentMode: .fit)
                .overlay {
                    VStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.title2)
                        Text("Add Games")
                            .font(.subheadline)
                    }
                    .foregroundStyle(Color.appSecondaryText)
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("addGamesHintTile")
        .accessibilityLabel("Add Games")
    }

    static let addHintStroke = StrokeStyle(lineWidth: WallBackdropComposer.pointsPerTexel,
                                           dash: [4, 2].map { $0 * WallBackdropComposer.pointsPerTexel })

    /// The Get Freedoom tile (#552), shown while the library has no
    /// Freedoom. Its download refreshes the shelf as any import does
    /// (`.libraryDidChange`), and the two games then take its place.
    private var getFreedoomTile: some View {
        GetFreedoomTile(state: getFreedoom.state,
                        isBlocked: getFreedoom.isBlocked,
                        aspectRatio: tileAspectRatio,
                        onGet: { getFreedoom.get { refresh() } },
                        onCancel: { getFreedoom.cancel() },
                        onHide: hideGetFreedoom)
            // Long-press, as on a base game's tile: the same words, the same
            // destructive style, no confirmation (#552). Hidden Games brings
            // it back.
            .contextMenu {
                Button(GetFreedoomTile.hideActionName, role: .destructive, action: hideGetFreedoom)
                    .accessibilityIdentifier("hideGetFreedoom")
            }
    }

    /// Takes the Get Freedoom tile off the shelf, stopping its download if
    /// it has one, so nothing downloads where the player cannot see it.
    private func hideGetFreedoom() {
        getFreedoom.cancel()
        library.hideGetFreedoom()
        refresh()
    }

    private func tile(for game: Game) -> some View {
        Button {
            // A game waiting on Freedoom offers the download at once: no
            // Continue / New Game choice for a session that cannot start.
            if library.needsFreedoomDownload(game) { return offerFreedoom(for: game) }
            switch Shelf.tapAction(for: game, hasResumableSave: hasResumableSave) {
            case .actionSheet: actionItem = game
            case .launchNewGame: play(game, mode: .newGame)
            case .openPage: openDetails(game)
            }
        } label: {
            PlayableTileView(game: game, library: library, aspectRatio: tileAspectRatio,
                             needsDownload: needsDownload.contains(game.id), filesRevision: filesRevision)
                // The tile whose page is open beside the library wears the
                // accent, so the panel reads as belonging to something.
                .overlay {
                    if panelModel.shownGameID == game.id {
                        RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                            .strokeBorder(Color.appAccent, lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID(for: game))
        // Replaces the merged title-plus-scrim reading with spec §5's phrasing
        // ("DOOM II, last played yesterday"). Set here rather than inside
        // `PlayableTileView` on purpose: the label belongs to the button that
        // already owns this tile's identifier and traits, and making the tile
        // its own accessibility element would split the two apart.
        .accessibilityLabel(TileAccessibility.label(
            for: game, needsFreedoomDownload: needsDownload.contains(game.id)))
        .contextMenu { contextMenuItems(for: game) }
        .background { actionAnchorReporter(for: game) }
    }

    /// One menu for every presentation of an item. The hero needs it too
    /// since spec §2's 2026-08-21 amendment: its game no longer repeats as a
    /// tile, so this menu is where that game's New Game, Details and Remove
    /// live — losing the tile must not lose the gestures.
    @ViewBuilder
    private func contextMenuItems(for game: Game) -> some View {
        if hasResumableSave(game) {
            Button("Continue") { play(game, mode: .continueNewest) }
                .disabled(game.baseID == nil)
        }
        Button("New Game") { play(game, mode: .newGame) }
            .disabled(game.baseID == nil)
        Button("Details") { openDetails(game) }
        if game.isBaseGame {
            Button("Hide from Shelf", role: .destructive) {
                // Its page may be open beside the shelf; the page's own
                // Hide from Shelf closes it, and so does this (issue #574).
                // The id is read first, as for a delete.
                let id = game.id
                if (try? library.hide(game)) != nil { panelModel.gameHidden(id) }
                refresh()
            }
        } else {
            Button("Delete", role: .destructive) { deleteCandidate = game }
        }
    }

    private func hasResumableSave(_ game: Game) -> Bool {
        GameLauncher.continuableSlot(for: game, library: library) != nil
    }

    /// Identifiers the UI tests address tiles by. Kept byte-for-byte through
    /// the Game switch (plan 1); plan 2 renames them with the screens.
    private func accessibilityID(for game: Game) -> String {
        if game.isBaseGame && game.name == "Freedoom Phase 1" { return "playFreedoom1" }
        return "game-\(game.name)"
    }

    /// Starts the session on the main run loop's next pass instead of inside
    /// the tap that asked for it (issue #95). The engine runs synchronously
    /// until the session ends, so starting it from a button action nested the
    /// whole session inside UIKit's dispatch of that tap, and UIKit does not
    /// deliver another gesture's action until the first one returns. Touch
    /// input still arrived, but SDL's error box (`I_ErrorMsg`) highlighted OK
    /// and never ran its action, so the app needed a force quit.
    ///
    /// A run-loop block, not `DispatchQueue.main.async` or a `@MainActor`
    /// task: those would run the session inside a main-queue block, and the
    /// serial main queue would then hold every other block queued to it (the
    /// UI tests' autoquit, SwiftUI's own async work) until the session ended.
    private func play(_ game: Game, mode: LaunchMode = .newGame) {
        // Every launch route comes through here (tile, hero, action sheet,
        // context menu, the game page's buttons, the panel's). A game whose
        // Freedoom file is not on this device never starts a session: it
        // offers the download that brings the file back (#505).
        if library.needsFreedoomDownload(game) { return offerFreedoom(for: game) }
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { startSession(game, mode: mode) }
        }
        CFRunLoopWakeUp(main)
    }

    #if DEBUG || WADDLE_PROFILE_HARNESS
    /// Profiling only (issue #246, see `ProfileHarness`): starts the game the
    /// launch environment names, once, without a tap, and ends the process
    /// when that session exits cleanly -- which is what stops
    /// `xctrace record --launch`, so a trace holds the demo and no idle
    /// launcher after it. A session that failed leaves the app, and its
    /// error alert, on screen instead.
    ///
    /// Waits for the launch's loose-file scan (`ProfileHarness.adoptionFinished`),
    /// which is what imports the IWAD `Scripts/profile-session.sh` put in
    /// `Documents/`: called when the shelf appears and again when the scan
    /// ends, whichever comes second starts the session.
    ///
    /// Matches the title exactly across the full library, including hidden
    /// games, preferring a base game. An invalid request, missing game, or
    /// library read error returns without starting a session. A match is
    /// scheduled on the main run loop and consumes this launch's one attempt,
    /// even if starting or running the session fails.
    private func startProfileSessionIfRequested() {
        guard !ProfileHarness.started, ProfileHarness.adoptionFinished,
              let request = ProfileHarness.request(
                  environment: ProcessInfo.processInfo.environment)
        else { return }
        let games = (try? library.games()) ?? []
        guard let game = games.first(where: { $0.isBaseGame && $0.name == request.gameName })
            ?? games.first(where: { $0.name == request.gameName })
        else { return }
        ProfileHarness.started = true
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated {
                startSession(game, mode: .newGame)
                if lastExitCode == 0 { exit(0) }
            }
        }
        CFRunLoopWakeUp(main)
    }
    #endif

    /// Offers the Get Freedoom download for a game that cannot start without
    /// it. The offer names the size before anything downloads (App Review
    /// guideline 4.2.3(ii), as the Get tile does); while the tile's own
    /// download is already running there is nothing more to offer, and
    /// while another link's is, the player is told that Get waits for it
    /// (#567). `GetFreedoom.prompt(for:)` decides which.
    private func offerFreedoom(for game: Game) {
        getFreedoom.prompt(for: game)
    }

    /// Starts the same download the Get Freedoom tile starts
    /// (`GetFreedoom.acceptOffer`). The download restores the missing rows
    /// under their own ids, so the game then plays, with its saves.
    private func getFreedoomForGame() {
        getFreedoom.acceptOffer { refresh() }
        refresh()
    }

    /// The offer's alert. It hangs in two places, each up only in its own
    /// case: on the shelf, and on a game's page while one is pushed over the
    /// shelf. An alert on the shelf alone does not come up from under a
    /// pushed page, so Play on the page did nothing at all (found by
    /// `PlayTabTests.testAFreedoomGameWithoutItsFileOffersTheDownloadOnEveryLaunchRoute`).
    private func freedoomOfferAlert(whilePagePushed: Bool) -> FreedoomOfferAlert {
        FreedoomOfferAlert(model: getFreedoom,
                           isActive: { (pageGame != nil) == whilePagePushed },
                           onGet: getFreedoomForGame)
    }

    /// The alert for a session that failed or could not start, hung in the
    /// same two places as the offer above and for the same reason: from
    /// under a pushed page it did not come up until the player went back to
    /// the shelf, so Play on the page of a game with a missing file did
    /// nothing visible, and the alert then appeared detached from the tap
    /// (#505's second review; it had always hung on the shelf alone).
    private func engineErrorAlert(whilePagePushed: Bool) -> EngineErrorAlertModifier {
        EngineErrorAlertModifier(alert: Binding(
            get: { (pageGame != nil) == whilePagePushed ? errorAlert : nil },
            set: { if $0 == nil, (pageGame != nil) == whilePagePushed { dismissErrorAlert() } }
        ), onDismiss: dismissErrorAlert)
    }

    static func freedoomOfferMessage(for game: Game) -> String {
        "\(game.name) needs Freedoom, which is not on this device. It is a free \(FreedoomRelease.sizeText) download, and your saves are kept."
    }

    private func startSession(_ game: Game, mode: LaunchMode) {
        lastExitCode = nil
        // Recorded before prepare() can throw: the user did try to start this
        // one, and a "session begin" with an immediate argument-failure end is
        // a truer trail than no begin at all.
        BreadcrumbLog.shared.record(.sessionBegin(name: game.name))
        // Counted here for the same reason, and on the main thread before the
        // engine starts: a session the engine never returns from (a crash)
        // then shows as started and never ended. The scheme is resolved the
        // way `GameLauncher.prepare` resolves it. The bucket, never the name:
        // see `UsageSummary`.
        var usageExitCode = EngineSession.ExitCode.argumentFailure
        let usage = UsageSession(
            store: .shared,
            bucket: UsageGameBucket.of(game, in: library),
            scheme: TouchControlScheme.effective(override: game.schemeOverrideRaw),
            controllerConnected: !GCController.controllers().isEmpty,
            orientation: Self.currentUsageOrientation(),
            startsActive: UIApplication.shared.applicationState == .active)
        defer { usage.end(exitCode: usageExitCode) }
        do {
            let plan = try GameLauncher.prepare(game, library: library, mode: mode)
            // An import that runs during the session must not change this
            // game's base under the engine (issue #575).
            // Put back, not cleared: a second call while a session runs is
            // turned away by `EngineSession.play`, and must leave the first
            // session's game marked.
            let gameAlreadyInSession = library.gameInSession
            library.gameInSession = game.id
            defer { library.gameInSession = gameAlreadyInSession }
            let exitCode = EngineSession.play(arguments: plan.arguments, scheme: plan.scheme)
            lastExitCode = exitCode
            usageExitCode = exitCode
            BreadcrumbLog.shared.record(
                .sessionEnd(exitCode: exitCode,
                            engineMessage: EngineSession.lastErrorMessage))
            present(EngineErrorAlert.from(exitCode: exitCode,
                                          engineMessage: EngineSession.lastErrorMessage))
            // The chosen SoundFont could not be used (issue #608): the
            // session played SONiVOX, and this is the only place that says so.
            if let fallback = EngineSession.lastMusicFallback {
                ImportNotices.shared.post(message: fallback.notice)
            }
        } catch {
            let message = LaunchFailure.message(for: error)
            lastExitCode = EngineSession.ExitCode.argumentFailure
            BreadcrumbLog.shared.record(
                .sessionEnd(exitCode: EngineSession.ExitCode.argumentFailure,
                            engineMessage: message))
            present(EngineErrorAlert.from(exitCode: EngineSession.ExitCode.argumentFailure,
                                          engineMessage: message))
        }
        refresh()
    }

    /// How the device is held right now, for the usage counts: the active
    /// window scene's interface orientation, portrait when it cannot be read.
    private static func currentUsageOrientation() -> UsageOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.effectiveGeometry.interfaceOrientation.isLandscape == true ? .landscape : .portrait
    }

    /// Both alert transitions go through these two, so every "alert presented"
    /// in the breadcrumb trail has a matching "alert dismissed" -- and the
    /// absence of that pairing is exactly the stuck-UI evidence a force quit
    /// otherwise destroys.
    private func present(_ alert: EngineErrorAlert?) {
        guard let alert else { return }
        errorAlert = alert
        BreadcrumbLog.shared.record(.alertPresented(title: alert.title))
    }

    /// Idempotent on purpose: the OK button and the alert's own dismissal
    /// binding both fire for one dismissal, and a second "alert dismissed"
    /// line would read as a second alert.
    private func dismissErrorAlert() {
        guard errorAlert != nil else { return }
        errorAlert = nil
        BreadcrumbLog.shared.record(.alertDismissed)
    }

    private func refresh() {
        let read = try? library.shelfGames()
        let all = read ?? []
        // Whatever took a game off the shelf, the panel does not go on
        // holding its page (issue #574). Not after a failed read: an
        // unreadable library says nothing about what has gone.
        if let read { panelModel.shelfReloaded(gameIDs: Set(read.map(\.id))) }
        items = Shelf.ordered(all)
        needsDownload = Set(all.filter(library.needsFreedoomDownload).map(\.id))
        filesRevision = library.filesRevision
        // A library that cannot be read offers nothing rather than a second
        // copy of what may well be there.
        offersFreedoom = (try? library.offersFreedoom()) ?? false
        // What the lower half shows with nothing open, while the launcher is
        // in two halves (issue #429).
        panelModel.restingGame = Shelf.restingGame(from: items)
        // A library that cannot be read is not a factory-state one: falling
        // back to `false` keeps a transient read failure from greeting a
        // player who has been here for months as a new arrival.
        zone = Shelf.heroZone(from: all,
                              isFactoryState: (try? library.isFactoryState()) ?? false,
                              hasResumableSave: hasResumableSave)
    }
}

/// The Continue hero's caption under its art: the title over the Continue
/// line. Continue is this screen's primary action, so it -- and only it --
/// wears the one accent (spec §5); the last-played half stays secondary.
///
/// Its own type so a test can draw it over the wall with its words clear and
/// read the pixels behind them (#709).
struct HeroStackedCaption: View {
    let title: String
    let lastPlayed: Date?
    var actionColor: Color = .appAccent
    var secondaryColor: Color = .appSecondaryText

    var body: some View {
        VStack(alignment: .leading, spacing: ShelfHeroLayout.captionSpacing) {
            Text(title).font(Theme.Typography.heroTitle)
            // On one line where it fits, Continue over the date where it does
            // not. Squeezed into one row at the largest accessibility size on
            // a closed iPhone Duo, the two halves became columns and the
            // hero's own action was broken as "Con-" / "tinue" (issue #424).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.xs) {
                    action
                    if let lastPlayed {
                        Text("·")
                        Text(lastPlayed, format: .relative(presentation: .named))
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    action
                    if let lastPlayed {
                        Text(lastPlayed, format: .relative(presentation: .named))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(Theme.Typography.secondary)
            .foregroundStyle(secondaryColor)
        }
        .wallTextScrim()
    }

    /// The word Continue and the automap's player arrow, in the accent: it
    /// marks where you left off. One line at its own width wherever it is
    /// put: this is the hero's action, and it is never the half that gives way.
    private var action: some View {
        HStack(spacing: Theme.Spacing.xs) {
            PlayerArrow()
            Text("Continue")
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(actionColor)
    }
}

/// The Continue hero's caption beside its art: the title, when it was last
/// played, and the Continue and New Game buttons (design-system spec §3).
///
/// Its own type so a test can draw it: the heights `ShelfView` hands
/// `ShelfHeroLayout.sideBySideCaptionShowsLastPlayed` are worked out from
/// the reader's fonts below, and `HeroCaptionFitTests` checks them against
/// this view as SwiftUI lays it out (issue #457).
struct HeroSideBySideCaption: View {
    let title: String
    /// The most lines the title may wrap to, its tail truncated past them;
    /// nil for no limit (`ShelfHeroLayout.sideBySideTitleLineLimit`).
    var titleLineLimit: Int?
    /// Nil draws the caption without the line.
    let lastPlayed: String?
    let buttonArrangement: ShelfHeroLayout.ButtonArrangement
    var buttonsDisabled = false
    var continueAccessibilityLabel = "Continue"
    /// Clear in a test that reads the pixels behind the line.
    var secondaryColor: Color = .appSecondaryText
    var onContinue: () -> Void = {}
    var onNewGame: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: ShelfHeroLayout.captionSpacing) {
            // Nested at the same spacing, so the two lines lie where they
            // would without the scrim's stack.
            VStack(alignment: .leading, spacing: ShelfHeroLayout.captionSpacing) {
                Text(title)
                    .font(Theme.Typography.heroTitle)
                    .lineLimit(titleLineLimit)
                    .truncationMode(.tail)
                if let lastPlayed {
                    Text(lastPlayed)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(secondaryColor)
                }
            }
            .wallTextScrim()
            Group {
                switch buttonArrangement {
                case .row:
                    HStack(spacing: ShelfHeroLayout.buttonRowSpacing) { buttons }
                case .column:
                    VStack(spacing: ShelfHeroLayout.buttonColumnSpacing) { buttons }
                }
            }
            .padding(.top, ShelfHeroLayout.captionButtonsTopPadding)
        }
    }

    /// Continue and New Game, for whichever stack `buttonArrangement` chose.
    /// Labels stay on one line.
    @ViewBuilder
    private var buttons: some View {
        Button(action: onContinue) { Self.continueLabel }
            .buttonStyle(.waddlePrimary)
            .disabled(buttonsDisabled)
            .accessibilityIdentifier("continueHero")
            .accessibilityLabel(continueAccessibilityLabel)
        Button(action: onNewGame) { Self.newGameLabel }
            .buttonStyle(.waddleSecondary)
            .disabled(buttonsDisabled)
            .accessibilityIdentifier("heroNewGameButton")
    }

    static var continueLabel: some View {
        Label("Continue", systemImage: "clock.arrow.circlepath").lineLimit(1)
    }

    static var newGameLabel: some View {
        Label("New Game", systemImage: "play.fill").lineLimit(1)
    }

    /// One copy of the line's wording, because it is both drawn and measured.
    static func lastPlayedText(_ date: Date) -> String {
        "Last played \(date.formatted(.relative(presentation: .named)))"
    }

    // MARK: Heights, from the reader's fonts

    /// The title as it wraps at `width`.
    static func titleHeight(_ title: String, width: CGFloat, category: UIContentSizeCategory) -> CGFloat {
        wrappedHeight(title, font: titleFont(category), width: width)
    }

    /// How many lines the title wraps to at `width`, by TextKit 2 with the
    /// standard line-break strategy: the layout SwiftUI's own text uses, so
    /// it breaks where SwiftUI does. TextKit 1 with only a font did not: it
    /// broke Hangul between any two syllables where SwiftUI keeps Korean
    /// words whole, counting two lines where SwiftUI drew three, so a Korean
    /// title was never capped (review of pull request 546). Given the
    /// strategy, TextKit 1 still broke at soft hyphens SwiftUI does not.
    ///
    /// Only the count is taken from it: the height of each line is SwiftUI's
    /// (`titleLineGauge`), because TextKit gives a line the height of the
    /// tallest font on it, and a Thai or Devanagari title falls back to
    /// fonts up to 30% taller than SwiftUI draws its line.
    static func titleLineCount(_ title: String, width: CGFloat, category: UIContentSizeCategory) -> Int {
        guard width > 0, !title.isEmpty else { return 1 }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakStrategy = .standard
        let content = NSTextContentStorage()
        content.attributedString = NSAttributedString(
            string: title, attributes: [.font: titleFont(category), .paragraphStyle: paragraph])
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.textContainer = container
        var lines = 0
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) {
            lines += $0.textLineFragments.count
            return true
        }
        return max(1, lines)
    }

    /// `lines` lines of the title's font, for measuring what SwiftUI gives a
    /// line of the title (`ShelfView.heroTitleLineGauge`).
    static func titleLineGauge(lines: Int) -> some View {
        Text(verbatim: Array(repeating: "X", count: lines).joined(separator: "\n"))
            .font(Theme.Typography.heroTitle)
            .fixedSize()
    }

    private static func titleFont(_ category: UIContentSizeCategory) -> UIFont {
        let base = font(.title2, category)
        return base.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? base
    }

    /// The last-played line as it wraps at `width`.
    static func lastPlayedHeight(_ text: String, width: CGFloat, category: UIContentSizeCategory) -> CGFloat {
        wrappedHeight(text, font: font(.subheadline, category), width: width)
    }

    /// One button: its label and the style's vertical padding, never below
    /// the tap target (`WaddlePrimaryButtonStyle`). The label's height is
    /// measured from the label, as its width is: its icon makes it up to a
    /// point taller than `UIFont`'s line, and an estimate short of the drawn
    /// button would keep a line that pushes Continue out of sight.
    static func buttonHeight(labelHeight: CGFloat) -> CGFloat {
        max(Theme.minimumTapTarget, labelHeight + Theme.buttonVerticalPadding * 2)
    }

    private static func font(_ style: UIFont.TextStyle, _ category: UIContentSizeCategory) -> UIFont {
        UIFont.preferredFont(forTextStyle: style,
                             compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    /// With the standard line-break strategy, as SwiftUI breaks lines:
    /// without it, Hangul broke between any two syllables, a Korean title
    /// came out a line short, and the last-played line was kept where it
    /// pushed Continue below the viewport (review of pull request 546).
    private static func wrappedHeight(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
        guard width > 0 else { return font.lineHeight }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakStrategy = .standard
        let box = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph], context: nil)
        return ceil(box.height)
    }
}

/// Where the game whose actions or Delete is up is drawn, in the shelf's
/// `actionAnchorSpace`, and which game that is.
struct ShelfActionAnchor: Equatable {
    let id: UUID
    let rect: CGRect
}

/// The one popover a shelf shows over its grid: a tile's actions, or its
/// Delete confirmation. While it is up nothing else can be presented over
/// the shelf, so the topmost presented controller with a popover is it.
enum ShelfActionPopover {
    /// Asks UIKit to place the popover again against its current source
    /// rect, which SwiftUI keeps up to date (`relayActionDialogOnceSettled`).
    /// Measured on an iPhone Duo: the source rect already held the hero's
    /// frame after opening flat, and the tile's after bending again.
    @MainActor static func layOutAgain() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var top = window.rootViewController
                while let next = top?.presentedViewController { top = next }
                guard let popover = top?.popoverPresentationController,
                      let container = popover.containerView else { continue }
                // Its source view taken away and given back, then its own
                // source rect set again: this has the popover placed afresh,
                // arrow direction included. Setting only the rect again moved
                // the popover but kept the side its arrow was first put on.
                // On a 13-inch iPad the bent tile's actions sit to its right,
                // arrow pointing left; opened flat, the arrow still pointed
                // left, into the 1000 pt wide hero, and the actions covered
                // it, where a fresh presentation puts them below the hero,
                // arrow up. Setting the same source view again is a no-op
                // and fixed nothing; going through nil is what resets it.
                let sourceView = popover.sourceView
                popover.sourceView = nil
                popover.sourceView = sourceView
                popover.sourceRect = popover.sourceRect
                container.setNeedsLayout()
                container.layoutIfNeeded()
            }
        }
    }
}

/// "Get Freedoom?" for a game that cannot start without it (#505): the size
/// before anything downloads, then Get or Cancel. While another link's
/// download holds the queue (#567) it is instead the reason Get has to wait,
/// and OK: a Get that could start nothing is not offered.
///
/// Two alerts, each up for its own case of the one prompt. Each tells the
/// model which of them closed, and the model clears only that case
/// (`GetFreedoom.offerClosed`), so that Get, when it finds the queue taken
/// after all and turns the offer into the wait, is not undone by the offer
/// closing.
///
/// It holds the model and reads the prompt in its own body, never a value
/// handed to it: the one on a game's page is built inside
/// `navigationDestination`'s closure, which is not run again when the
/// prompt changes, so a prompt passed in went stale there, and Play on the
/// page showed nothing once a download had started or ended under the page
/// (review of pull request 656). `isActive` is read live for the same
/// reason.
private struct FreedoomOfferAlert: ViewModifier {
    let model: GetFreedoom
    let isActive: () -> Bool
    let onGet: () -> Void

    private var offered: Game? {
        if isActive(), case .offer(let game) = model.prompt { return game }
        return nil
    }

    private var waiting: Game? {
        if isActive(), case .waiting(let game) = model.prompt { return game }
        return nil
    }

    func body(content: Content) -> some View {
        // Read here whatever `isActive` says, so that this body depends on
        // the prompt even while its side is the idle one.
        _ = model.prompt
        return content
            .alert("Get Freedoom?", isPresented: Binding(
                get: { offered != nil }, set: { if !$0, isActive() { model.offerClosed() } }
            ), presenting: offered) { _ in
                Button("Get") { onGet() }
                    .accessibilityIdentifier("freedoomOfferGet")
                Button("Cancel", role: .cancel) {}
            } message: { game in
                Text(ShelfView.freedoomOfferMessage(for: game))
            }
            .alert(GetFreedoom.waitingTitle, isPresented: Binding(
                get: { waiting != nil }, set: { if !$0, isActive() { model.noticeClosed() } }
            ), presenting: waiting) { _ in
                Button("OK") {}
            } message: { game in
                Text(GetFreedoom.waitingMessage(for: game))
            }
    }
}

/// The alert `EngineErrorAlert` describes: its title, the engine's message
/// and the hint under it, and OK.
private struct EngineErrorAlertModifier: ViewModifier {
    @Binding var alert: EngineErrorAlert?
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        content.alert(alert?.title ?? "", isPresented: Binding(
            get: { alert != nil }, set: { if !$0 { alert = nil } }
        ), presenting: alert) { _ in
            Button("OK") { onDismiss() }
        } message: { alert in
            Text([alert.engineMessage, alert.hint].compactMap { $0 }
                .joined(separator: "\n\n"))
        }
    }
}
