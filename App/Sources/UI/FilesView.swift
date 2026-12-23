import SwiftUI

/// Storage, and nothing else (spec §3.4): every file on disk grouped by role,
/// with its size, where it came from, and which games load it. Reached from
/// Settings; has no import button — the shelf's Add is the one door.
struct FilesView: View {
    let library: LibraryService

    @Environment(\.openURL) private var openURL
    @State private var groups: [FileGroup] = []
    @State private var usedBy: [UUID: [Game]] = [:]
    /// The player's SoundFonts (#610): not library rows, so not in `groups`.
    var soundFontStore = SoundFontStore()
    var engineConfig = EngineConfig()
    @State private var soundFonts: [SoundFontStore.Entry] = []
    /// The SoundFont the engine's saved MIDI device names, if any.
    @State private var chosenSoundFont: String?
    /// Where the "File in use" alert is kept when Settings is the shelf's
    /// panel (`PanelPresentation.swift`); nil keeps it here.
    var presentation: SettingsPresentation?
    @State private var ownPresentation = SettingsPresentation()
    private var shown: SettingsPresentation { presentation ?? ownPresentation }
    @Environment(\.panelHost) private var host
    private var deleteBlocked: [BlockedFile] { shown.filesDeleteBlocked }

    /// One file a delete refused, with the games holding it. A batch blocks on
    /// several files at once, and the alert has to say which file belongs to
    /// which games.
    struct BlockedFile: Equatable {
        let filename: String
        var games: [String]
    }

    /// The Files app opens container paths handed to it under its own URL
    /// scheme; only file URLs have a Files-app location.
    static func filesAppURL(for fileURL: URL) -> URL? {
        guard fileURL.isFileURL,
              var components = URLComponents(url: fileURL, resolvingAgainstBaseURL: false)
        else { return nil }
        components.scheme = "shareddocuments"
        return components.url
    }

    /// A file name that may wrap in front of its extension. With no break
    /// offered, a name wider than its line is cut wherever the line ends,
    /// which leaves a stub of the extension on a line of its own
    /// ("freedoom1.wa" / "d", issue #425). A zero-width space before the last
    /// dot gives the line somewhere better to end; it draws nothing, and the
    /// row's accessibility label is the name without it.
    nonisolated static func wrappingFilename(_ filename: String) -> String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return filename }
        return filename[..<dot] + "\u{200B}" + filename[dot...]
    }

    /// Between a file's size and its status on the one metadata line. The
    /// space before the dot does not break, so a wrapped line ends "28.8 MB ·"
    /// and never starts with the dot.
    nonisolated static let metadataSeparator = "\u{00A0}· "

    /// Merges game names, dropping repeats.
    static func blockedNames(_ existing: [String], adding names: [String]) -> [String] {
        var merged = existing
        for name in names where !merged.contains(name) { merged.append(name) }
        return merged
    }

    /// One entry per blocked file across a batch, each keeping its own games.
    static func blockedFiles(_ existing: [BlockedFile],
                             adding games: [String],
                             for filename: String) -> [BlockedFile] {
        var merged = existing
        if let index = merged.firstIndex(where: { $0.filename == filename }) {
            merged[index].games = blockedNames(merged[index].games, adding: games)
        } else {
            merged.append(BlockedFile(filename: filename, games: blockedNames([], adding: games)))
        }
        return merged
    }

    /// Runs a whole delete batch, accumulating one entry per refused row. Static
    /// and service-taking so it can be tested without a view harness.
    @MainActor
    static func deleting(_ wads: [WADFile],
                         from library: LibraryService,
                         blocked existing: [BlockedFile]) -> [BlockedFile] {
        var blocked = existing
        for wad in wads {
            do {
                try library.deleteWAD(wad)
            } catch LibraryError.wadInUse(let names) {
                blocked = blockedFiles(blocked, adding: names, for: wad.filename)
            } catch {}
        }
        return blocked
    }

    /// One game a delete would take with its saves.
    struct SavesLost: Equatable {
        let game: String
        let saves: Int
    }

    /// The games, with saves, that deleting `wads` would delete: each base
    /// game file's own game, when it has saves and nothing else would refuse
    /// the delete first (`LibraryService.deleteWAD`). Deleting a base game
    /// file deletes its game and that game's saves, and Files deletes on one
    /// swipe, so this is what the swipe has to ask about before it does.
    /// Since #505 that includes Freedoom, which used not to be deletable.
    @MainActor
    static func savesLost(deleting wads: [WADFile], from library: LibraryService) -> [SavesLost] {
        wads.compactMap { wad in
            guard !library.cameWithTheApp(wad),
                  let own = try? library.game(id: wad.id), own.isBaseGame,
                  let users = try? library.gamesUsing(fileID: wad.id),
                  users.allSatisfy({ $0.id == wad.id }) else { return nil }
            let saves = library.saveSlots(forKey: own.id).count
            return saves > 0 ? SavesLost(game: own.name, saves: saves) : nil
        }
    }

    /// The confirmation's title and body for what `savesLost` found.
    static func confirmation(for lost: [SavesLost]) -> (title: String, message: String) {
        func saves(_ n: Int) -> String { n == 1 ? "1 save" : "\(n) saves" }
        if lost.count == 1, let only = lost.first {
            return ("Delete \(only.game)?",
                    "Its \(saves(only.saves)) will be deleted too. This can't be undone.")
        }
        let lines = lost.map { "\($0.game) — \(saves($0.saves))" }
        return ("Delete \(lost.count) games?",
                (lines + ["Their saves will be deleted too. This can't be undone."]).joined(separator: "\n"))
    }

    /// The "File in use" alert's body: one line per blocked file, then a closing
    /// instruction that agrees in number with what is listed.
    static func blockedMessage(for files: [BlockedFile]) -> String {
        guard let only = files.first else { return "" }
        let lines = files.map { "\($0.filename) — used by \($0.games.joined(separator: ", "))" }
        let closing: String
        if files.count > 1 {
            closing = "Remove each file from those games first."
        } else if only.games.count == 1 {
            closing = "Remove it from that game first."
        } else {
            closing = "Remove it from those games first."
        }
        return (lines + [closing]).joined(separator: "\n")
    }

    // MARK: SoundFonts (#610)

    static let soundFontsTitle = "SoundFonts"
    static let soundFontsFooter = "SoundFonts are not included in device backups."
    static let deleteChosenTitle = "Delete the SoundFont that plays the music?"
    static let deleteChosenMessage = "Music uses this SoundFont. After deleting it, music plays with SONiVOX, or with a game's own SoundFont if it brings one."
    /// The row's status for the SoundFont the engine plays.
    static let chosenStatus = "Plays the music"

    /// Whether deleting `names` takes away the SoundFont the music plays,
    /// which is asked about first.
    static func deletesChosenSoundFont(_ names: [String], chosen: String?) -> Bool {
        guard let chosen else { return false }
        return names.contains(chosen)
    }

    /// Deletes `names` from the SoundFont folder. When one is the SoundFont
    /// the engine's saved device names, the saved device becomes
    /// `EngineConfig.wadSoundFontsOnly`: games play SONiVOX without #608's
    /// notice about a missing SoundFont (the player chose this), and a game
    /// with its own SoundFont still plays it (review of PR #634).
    ///
    /// Nothing is said when the config cannot take that change (re-review of
    /// PR #634). A config the app cannot read names no chosen SoundFont here,
    /// so it is never rewritten, and the delete goes ahead without asking;
    /// the engine, which can read it, then plays SONiVOX at the next session
    /// and its notice names the missing SoundFont. A write that fails for
    /// another reason (a full disk) ends the same way. Static and
    /// service-taking so it is tested without a view.
    static func deletingSoundFonts(_ names: [String], store: SoundFontStore, config: EngineConfig) {
        let chosen = config.chosenSoundFont()
        for name in names {
            try? store.delete(filename: name)
        }
        guard deletesChosenSoundFont(names, chosen: chosen) else { return }
        try? config.setMidiPlayer(EngineConfig.wadSoundFontsOnly)
    }

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.wads, id: \.id) { wad in
                        row(for: wad)
                            .waddleRowSurface()
                    }
                    .onDelete { offsets in
                        delete(offsets.map { group.wads[$0] })
                    }
                } header: {
                    WaddleSectionHeader(group.title)
                }
            }
            // Absent with none imported, as every other role's group is.
            if !soundFonts.isEmpty {
                Section {
                    ForEach(soundFonts) { entry in
                        soundFontRow(entry)
                            .waddleRowSurface()
                    }
                    .onDelete { offsets in
                        deleteSoundFonts(offsets.map { soundFonts[$0].filename })
                    }
                } header: {
                    WaddleSectionHeader(Self.soundFontsTitle)
                } footer: {
                    Text(Self.soundFontsFooter)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.appSecondaryText)
                        .accessibilityIdentifier("soundFontsFooter")
                }
            }
        }
        .waddleScrollSurface()
        .accessibilityIdentifier("filesScreen")
        .navigationTitle("Files")
        .navigationBarTitleDisplayMode(.inline)
        .alert("File in use", isPresented: host.presented(
            { !shown.filesDeleteBlocked.isEmpty }, dismiss: { shown.filesDeleteBlocked = [] }
        )) {
            Button("OK") { shown.filesDeleteBlocked = [] }
        } message: {
            Text(Self.blockedMessage(for: deleteBlocked))
        }
        // `presenting:` hands the buttons the batch as it was when the alert
        // went up: SwiftUI may clear the binding (and so the shared state)
        // before it runs a button's action.
        .alert(Self.confirmation(for: Self.savesLost(deleting: shown.filesDeleteConfirming, from: library)).title,
               isPresented: host.presented(
                { !shown.filesDeleteConfirming.isEmpty }, dismiss: { cancelDelete() }),
               presenting: shown.filesDeleteConfirming
        ) { wads in
            Button("Delete", role: .destructive) {
                shown.filesDeleteConfirming = []
                deleteNow(wads)
            }
            .accessibilityIdentifier("confirmFileDelete")
            Button("Cancel", role: .cancel) { cancelDelete() }
        } message: { wads in
            Text(Self.confirmation(for: Self.savesLost(deleting: wads, from: library)).message)
        }
        .alert(Self.deleteChosenTitle, isPresented: host.presented(
            { !shown.filesSoundFontsPendingDelete.isEmpty },
            dismiss: { shown.filesSoundFontsPendingDelete = [] }
        )) {
            Button("Delete", role: .destructive) {
                let names = shown.filesSoundFontsPendingDelete
                shown.filesSoundFontsPendingDelete = []
                Self.deletingSoundFonts(names, store: soundFontStore, config: engineConfig)
                refresh()
            }
            Button("Cancel", role: .cancel) { shown.filesSoundFontsPendingDelete = [] }
        } message: {
            Text(Self.deleteChosenMessage)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .libraryDidChange)) { _ in refresh() }
    }

    private func row(for wad: WADFile) -> some View {
        let status = library.fileStatus(for: wad)
        let size = library.fileSize(for: wad)
        let games = usedBy[wad.id] ?? []
        let unpaired = games.contains { $0.baseID == nil }
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs / 2) {
            // Beside the name while the text is an ordinary size, under it at
            // an accessibility size: the badge would otherwise take the width
            // the name needs to stay in one piece (issue #425).
            AccessibilityStack(spacing: Theme.Spacing.sm) {
                Text(Self.wrappingFilename(wad.filename))
                    .accessibilityLabel(wad.filename)
                if wad.role == .mapSet && unpaired {
                    StatusBadge("no base", tone: .warning)
                }
            }
            // One `Text`, not an `HStack` of three: a stack shares the row's
            // width out between its children and a child that gets less than
            // its longest word breaks inside it ("Bun-" / "dled" at the
            // largest accessibility size, issue #425). One text wraps at its
            // spaces.
            metadataLine(size: size, status: status)
                .font(Theme.Typography.caption)
                .foregroundStyle(Color.appSecondaryText)
            Text(GamePage.usedByLine(gameNames: games.map(\.name)))
                .font(Theme.Typography.caption)
                .foregroundStyle(Color.appSecondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("fileRow-\(wad.filename)")
        .deleteDisabled(library.cameWithTheApp(wad))
        .contextMenu {
            if status == .imported, let url = Self.filesAppURL(for: library.fileURL(for: wad)) {
                Button { openURL(url) } label: { Label("Show in Files", systemImage: "folder") }
            }
            if !library.cameWithTheApp(wad) {
                Button(role: .destructive) { delete([wad]) } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    private func soundFontRow(_ entry: SoundFontStore.Entry) -> some View {
        let chosen = entry.filename == chosenSoundFont
        let size = Text(entry.size, format: .byteCount(style: .file))
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs / 2) {
            Text(Self.wrappingFilename(entry.filename))
                .accessibilityLabel(entry.filename)
            (chosen ? Text("\(size)\(Self.metadataSeparator)\(Self.chosenStatus)") : size)
                .font(Theme.Typography.caption)
                .foregroundStyle(Color.appSecondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("fileRow-\(entry.filename)")
        .contextMenu {
            Button(role: .destructive) { deleteSoundFonts([entry.filename]) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// Deletes at once, as a WAD is, unless the batch takes the SoundFont the
    /// music plays: that is asked about first.
    private func deleteSoundFonts(_ names: [String]) {
        if Self.deletesChosenSoundFont(names, chosen: engineConfig.chosenSoundFont()) {
            shown.filesSoundFontsPendingDelete = names
            return
        }
        Self.deletingSoundFonts(names, store: soundFontStore, config: engineConfig)
        refresh()
    }

    private func metadataLine(size: Int64?, status: LibraryFileStatus) -> Text {
        let state = Text(statusLabel(status))
            .foregroundStyle(status == .missing ? Color.appDanger : Color.appSecondaryText)
        guard let size else { return state }
        return Text("\(Text(size, format: .byteCount(style: .file)))\(Self.metadataSeparator)\(state)")
    }

    private func statusLabel(_ status: LibraryFileStatus) -> String {
        switch status {
        case .bundled: return "Bundled"
        case .imported: return "Imported"
        case .missing: return "Missing"
        }
    }

    /// Deletes at once, unless a game's saves would go with a file: then it
    /// asks first (`savesLost`).
    private func delete(_ wads: [WADFile]) {
        if Self.savesLost(deleting: wads, from: library).isEmpty {
            deleteNow(wads)
        } else {
            shown.filesDeleteConfirming = wads
        }
    }

    /// Puts back the row a swipe took out of the list while it asked.
    private func cancelDelete() {
        shown.filesDeleteConfirming = []
        refresh()
    }

    private func deleteNow(_ wads: [WADFile]) {
        shown.filesDeleteBlocked = Self.deleting(wads, from: library, blocked: shown.filesDeleteBlocked)
        // The shelf is presented underneath Settings as a sheet, so its own
        // `.onAppear` never re-fires when Settings dismisses; without this
        // post a deleted WAD's game would keep showing stale tile state.
        NotificationCenter.default.post(name: .libraryDidChange, object: nil)
        refresh()
    }

    private func refresh() {
        groups = (try? library.fileGroups()) ?? []
        var map: [UUID: [Game]] = [:]
        for group in groups {
            for wad in group.wads {
                map[wad.id] = (try? library.gamesUsing(fileID: wad.id)) ?? []
            }
        }
        usedBy = map
        soundFonts = soundFontStore.entries()
        chosenSoundFont = engineConfig.chosenSoundFont()
    }
}
