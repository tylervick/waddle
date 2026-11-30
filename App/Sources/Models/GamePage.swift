import Foundation

/// A staged change to what a game loads (spec §3.2). Rename, compat and touch
/// layout never go through here: they cannot make a save unloadable.
enum GameEdit: Equatable {
    case base(UUID?)
    case files([UUID])
}

/// The game page's decisions, pure and separate from the view for the same
/// reason `Shelf` is: the repo has no view harness, and these are the rules the
/// spec states outright.
enum GamePage {
    /// Spec §3.2: a base or file-list change on a game with saves is confirmed
    /// first, with Duplicate Instead as the default.
    static func warnsBeforeApplying(_ edit: GameEdit, saveCount: Int) -> Bool {
        saveCount > 0
    }

    /// What that confirmation says under its title, for a base change and a
    /// file-list change alike (issue #585). A save holds every floor, ceiling
    /// and wall as a number in the tables of what was loaded when its level
    /// was started, and the engine checks only the map's own lumps before
    /// loading it, so under other tables the numbers name other pictures, or
    /// none. It makes no promise about changing back: that puts a save right
    /// only until its level is started again under the new tables (the level
    /// finished, the player killed, a new game), after which the save holds
    /// the new numbers and it is changing back that breaks it. The one choice
    /// that is always safe is in the dialog, so the message points at it:
    /// `LibraryService.duplicate` gives the copy a new id and does not touch
    /// the original or its saves folder. See
    /// docs/learnings/a-save-names-its-surfaces-by-number.md for the run.
    static let saveWarningMessage = "After this change they may load with the wrong floors, ceilings "
        + "and walls, or fail to load. Duplicate Instead makes the change on a copy and leaves this "
        + "game and its saves alone."

    /// Whether a new value in the base picker is a change for the page to
    /// decide on (apply it, or ask first). Not when it is the game's base
    /// already, and not when it is the choice a warning is already asking
    /// about: the page puts the picker on that choice itself when a tree
    /// that kept its page from before a fold comes on screen, and deciding
    /// again there used that page's own save count, which can be stale. A
    /// count of 0 applied the change under a warning still asking whether to
    /// (review of pull request 524).
    static func decidesOnBaseSelection(_ selected: UUID?, currentBase: UUID?, pending: GameEdit?) -> Bool {
        guard selected != currentBase else { return false }
        if case .base(let asked)? = pending, asked == selected { return false }
        return true
    }

    /// Spec §4.2. Deliberately no "copy 2" counter — the player renames.
    static func duplicateName(for name: String) -> String {
        "\(name) copy"
    }

    /// The row label for a game's file (spec §3.2 copy).
    static func roleLabel(for file: WADFile) -> String {
        switch file.role {
        case .base: return "Base"
        case .mapSet: return "Map set"
        case .addOn: return file.kind == .deh ? "Patch" : "Add-on"
        }
    }

    /// What the Add… picker offers: every non-base file the game does not
    /// already load, in the order given.
    static func addableFiles(from all: [WADFile], to game: Game) -> [WADFile] {
        all.filter { $0.role != .base && !game.fileIDs.contains($0.id) }
    }

    /// The Delete Game confirmation's message (spec §4.4).
    static func deleteMessage(gameName: String, saveCount: Int, deletableFiles: [String]) -> String {
        var lines: [String] = []
        switch saveCount {
        case 0: lines.append("Delete \(gameName)?")
        case 1: lines.append("Delete \(gameName) and its 1 save?")
        default: lines.append("Delete \(gameName) and its \(saveCount) saves?")
        }
        switch deletableFiles.count {
        case 0: break
        case 1: lines.append("\(deletableFiles[0]) isn't used by any other game.")
        default:
            let list = deletableFiles.dropLast().joined(separator: ", ") + " and " + deletableFiles.last!
            lines.append("\(list) aren't used by any other game.")
        }
        return lines.joined(separator: "\n")
    }

    /// The Files screen's second line (spec §3.4).
    static func usedByLine(gameNames: [String]) -> String {
        gameNames.isEmpty ? "Not used by any game" : "Used by " + gameNames.joined(separator: ", ")
    }
}
