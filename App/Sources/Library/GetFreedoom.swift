import Foundation
import Observation
import UIKit

/// The one Freedoom release the Get Freedoom tile downloads (#552): the
/// file the owner chose on 2026-11-23 (#502), pinned by its SHA-256 and
/// shown by its size before anything is fetched.
enum FreedoomRelease {
    /// Freedoom 0.13.0's release zip on GitHub, which holds `freedoom1.wad`
    /// and `freedoom2.wad` beside their documents.
    static let url = URL(string: "https://github.com/freedoom/freedoom/releases/download/v0.13.0/freedoom-0.13.0.zip")!
    /// From the release's PGP-signed `freedoom-0.13.0-CHECKSUM`. Bytes that
    /// hash to anything else are refused (`LinkDownloadError.checksumMismatch`).
    static let sha256 = "3f9b264f3e3ce503b4fb7f6bdcb1f419d93c7b546f4df3e874dd878db9688f59"
    /// The zip's size, known in advance so the tile can say it before the
    /// tap (App Review Guideline 4.2.3(ii)) without asking the network.
    static let byteCount: Int64 = 24_143_781
    /// SHA-1 of the two WADs inside: the same Freedoom 0.13.0 the app has
    /// bundled, so the same as `LibraryService.shippedFreedoomSHA1`
    /// (`GetFreedoomTests` holds them together) and `IWADCatalog`'s titles.
    static let wadSHA1s: Set<String> = [
        "97bb88094a51457a8dcad98c58be22a2d0fa9a37",   // freedoom1.wad
        "975f781e6d801c0a23e3caa33f70493efe68a880",   // freedoom2.wad
    ]

    /// `byteCount` as the tile shows it: "24.1 MB".
    static var sizeText: String {
        ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }
}

/// The Get Freedoom tile's state and its one action (#552). It drives the
/// shelf's shared `LinkImport`, so it and **From a Link…** never download
/// at the same time: whichever starts first holds it, and the other waits.
@MainActor
@Observable
final class GetFreedoom {
    /// What the tile shows.
    enum State: Equatable {
        /// **Get**, with the size, and the short reason the last try
        /// failed when it did.
        case offered(failure: String?)
        /// Bytes so far, and the total when known.
        case downloading(received: Int64, expected: Int64?)
        /// The zip arrived and is being added.
        case importing
    }

    let link: LinkImport
    private let library: LibraryService
    /// Says something to VoiceOver: that the download started, and how it
    /// ended. A test replaces it to hear what was said.
    var announce: @MainActor (String) -> Void = { text in
        UIAccessibility.post(notification: .announcement, argument: text)
    }
    /// The short reason the last tap failed. In memory only: a relaunch
    /// clears it, and so does a download that arrives.
    private(set) var failure: String?
    #if DEBUG
    /// Test-only: a state the tile shows whatever the download is doing, so
    /// a capture can show each one with no network (`WADDLE_TEST_GET_FREEDOOM`).
    var forcedState: State?
    #endif

    /// The link and its pin. Production always downloads `FreedoomRelease`;
    /// a test passes a pin its own stand-in zip matches, since the release's
    /// own bytes are not in the repository.
    private let url: URL
    private let sha256: String

    init(link: LinkImport, library: LibraryService,
         url: URL = FreedoomRelease.url, sha256: String = FreedoomRelease.sha256) {
        self.link = link
        self.library = library
        self.url = url
        self.sha256 = sha256
    }

    /// The queue entry this tile started, while it is queued or running.
    private var entry: UUID?

    /// Whether the running download is the entry this tile started. Not
    /// decided by its link: the release's link pasted into From a Link… is
    /// an ordinary download, which the tile neither shows nor cancels.
    var ownsDownload: Bool { entry != nil && link.currentEntry == entry }

    var state: State {
        #if DEBUG
        if let forcedState { return forcedState }
        #endif
        guard ownsDownload else { return .offered(failure: failure) }
        switch link.phase {
        case .idle: return .offered(failure: failure)
        case .downloading(let received, let expected): return .downloading(received: received, expected: expected)
        case .importing: return .importing
        }
    }

    /// True while **From a Link…** or a dropped link is downloading: **Get**
    /// waits for the queue to empty.
    var isBlocked: Bool { link.isBusy && !ownsDownload }

    /// What a game that cannot start without Freedoom is answered with
    /// when the player tries to start it (#505, #567).
    enum Prompt: Equatable {
        /// "Get Freedoom?", with the size, then Get or Cancel.
        case offer(Game)
        /// Another link's download holds the queue, so Get could start
        /// nothing: the player is told that it waits, as the tile's dimmed
        /// Get says, and is offered nothing to tap but OK.
        case waiting(Game)
    }

    /// The prompt on screen, if any. The shelf shows it as an alert.
    private(set) var prompt: Prompt?

    /// Answers a try at starting `game`, which needs the download: the
    /// offer, or, while another link's download is running, why there is
    /// none yet. Nothing while the tile's own download is already running:
    /// there is nothing more to offer.
    func prompt(for game: Game) {
        guard !ownsDownload else { return }
        prompt = isBlocked ? .waiting(game) : .offer(game)
    }

    /// The offer's alert has closed. Clears the offer and nothing else: the
    /// alert closes after **Get** has run, and when Get found the queue
    /// taken and put `.waiting` in the offer's place, that closing must not
    /// take the notice with it. The view cannot be trusted to know which
    /// prompt it is closing (its alert closes with the prompt it was built
    /// with, a moment after the prompt has changed), so the rule is here
    /// (review of pull request 656).
    func offerClosed() {
        if case .offer = prompt { prompt = nil }
    }

    /// The `.waiting` notice's alert has closed. Clears only the notice.
    func noticeClosed() {
        if case .waiting = prompt { prompt = nil }
    }

    /// **Get** on the offer: starts the tile's download, and puts the tile
    /// on the shelf if the player had hidden it, since its progress, Cancel
    /// and failure states are the download's only face. Returns whether the
    /// download started. Should a link's download have started while the
    /// offer was up, nothing can start, and the offer is replaced by
    /// `.waiting` rather than closing as if the tap had worked (#567).
    @discardableResult
    func acceptOffer(onFinish: @escaping @MainActor () -> Void = {}) -> Bool {
        guard case .offer(let game) = prompt else { return false }
        prompt = nil
        guard !isBlocked else {
            prompt = .waiting(game)
            return false
        }
        library.restoreGetFreedoom()
        return get(onFinish: onFinish)
    }

    /// The `.waiting` prompt's words: the offer's first sentence, then the
    /// tile's own reason for a dimmed Get.
    nonisolated static let waitingTitle = "Freedoom Has to Wait"
    static func waitingMessage(for game: Game) -> String {
        "\(game.name) needs Freedoom, which is not on this device. Getting it waits for the download from a link to finish."
    }

    /// Starts the download. `onFinish` runs once it has ended, however it
    /// ended. A failure's full reason goes to the import banner, in the
    /// tile's own words (`bannerMessage`); the tile keeps a short one.
    ///
    /// Freedoom that arrives is put on the shelf, even games the player once
    /// hid (`LibraryService.showFreedoomOnShelf`): tapping Get asks for it,
    /// and games restored hidden would take the tile away and add nothing.
    /// Only games whose files arrived: one that was there all along keeps
    /// its hidden state (#562). That holds for a download that brought one
    /// file and failed on the other, too: the one that came is shown, and
    /// the tile stays, with its reason, for the one that did not.
    @discardableResult
    func get(onFinish: @escaping @MainActor () -> Void = {}) -> Bool {
        // Taken now, before the download: what was already here, so that
        // what arrives can be told from it.
        let presentBefore = (try? library.presentFreedoomIDs()) ?? []
        let started = link.start(url, expectedSHA256: sha256,
                                 failureMessage: Self.bannerMessage(for:)) { [weak self] result in
            guard let self else { return }
            self.entry = nil
            switch result {
            case .failed(let error):
                self.failure = Self.shortReason(error)
                self.announce(Self.bannerMessage(for: error))
            case .imported(let outcome)
                where outcome.games.isEmpty && outcome.imported.isEmpty && outcome.duplicates.isEmpty:
                // Downloaded and checked, yet nothing was added: the banner
                // has the import's own reason.
                self.failure = "Couldn't add it"
                self.announce("Freedoom could not be added.")
            case .imported:
                let arrived = (try? self.library.showFreedoomOnShelf(arrivedSince: presentBefore)) ?? []
                if !((try? self.library.missingFreedoomIDs()) ?? []).isEmpty {
                    // The zip arrived, but a Freedoom game is still without
                    // its file (#562: storing it failed, say for want of
                    // space). A file already there counts as a duplicate,
                    // and one that did arrive is on the shelf, yet this is
                    // no success: the tile stays, and the banner has the
                    // import's reason.
                    self.failure = "Couldn't add it"
                    self.announce("Freedoom could not be added.")
                } else {
                    self.failure = nil
                    self.announce(Self.arrivalAnnouncement(arrived))
                }
            case .cancelled:
                // A cancel goes back to Get, keeping any earlier reason
                // until a download arrives.
                self.announce("Download cancelled.")
            }
            onFinish()
        }
        guard let started else { return false }
        entry = started
        announce("Downloading Freedoom, \(FreedoomRelease.sizeText).")
        return true
    }

    /// "Freedoom added: Freedoom Phase 1 and Freedoom Phase 2.", naming the
    /// games whose files this download brought.
    private static func arrivalAnnouncement(_ arrived: [Game]) -> String {
        let names = arrived.map(\.name).sorted()
        guard !names.isEmpty else { return "Freedoom added." }
        return "Freedoom added: \(ListFormatter.localizedString(byJoining: names))."
    }

    func cancel() {
        guard ownsDownload else { return }
        link.cancel()
    }

    /// A failure's notice for the import banner and VoiceOver. The player
    /// tapped Get and gave no link, so `LinkDownloadError.reason`, which
    /// talks about "that link", is not the tile's to say.
    nonisolated static func bannerMessage(for error: LinkDownloadError) -> String {
        switch error {
        case .offline:
            return "Freedoom was not downloaded: you appear to be offline. Connect to the internet and try again."
        case .unreachable:
            return "Freedoom was not downloaded: Waddle could not reach GitHub. Try again later."
        case .httpStatus(let code):
            return "Freedoom was not downloaded: GitHub refused the download (error \(code)). Try again later."
        case .checksumMismatch:
            return "Freedoom was not added: the file GitHub sent is not the exact file Waddle expects. It may have changed since this version of Waddle was made; trying again will not help until Waddle is updated."
        case .failed(let description):
            return "Freedoom was not downloaded: \(description)"
        case .notALink, .insecure, .tooLarge, .webPage, .refusedType, .notAGameFile:
            return "Freedoom was not added: GitHub did not send the Freedoom file. Try again later."
        }
    }

    /// A failure's reason in a few words, to fit under the tile's size.
    nonisolated static func shortReason(_ error: LinkDownloadError) -> String {
        switch error {
        case .offline: return "You're offline"
        case .checksumMismatch: return "File didn't match"
        default: return "Download failed"
        }
    }
}
