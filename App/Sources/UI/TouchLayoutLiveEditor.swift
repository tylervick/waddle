import Observation
import SwiftUI
import UIKit
import WoofEngine

/// The session's geometry as the editor over the paused game last heard it
/// (issue #748). Observed by the editor's view, so a turn of the device, a
/// fold or the picture moving lays the canvas, the bar and the chip out
/// again.
@MainActor
@Observable
final class TouchLayoutLiveGeometryModel {
    var value: TouchLayoutLiveGeometry

    init(_ value: TouchLayoutLiveGeometry) {
        self.value = value
    }
}

/// Adjusting the touch controls over the player's own paused game, from
/// Doom's menu (issue #748): puts the editor up over a session, keeps what
/// it edits, and takes it down again.
///
/// **What it is made of.** The Settings editor's own canvas
/// (`TouchLayoutEditorCanvas`, built live), its chip and its pill, in a
/// window of their own over SDL's. One set of marks: nothing of the editor
/// is written twice. The session's overlay stays where it is underneath,
/// with its six buttons put away, and says what it lays out by, so the
/// canvas draws each control where play does.
///
/// **Why a window.** A gesture recognizer's action never runs in SDL's
/// window (docs/learnings/sdl-window-gesture-recognizers.md), and the chip's
/// slider and the pill's buttons are SwiftUI's. In a window with a root view
/// controller they take touches as they do anywhere, which is how the
/// feedback sheet already comes up over a game. The window covers the
/// screen and passes nothing on, so while it is up no touch reaches the
/// overlay and so none reaches the engine. It never becomes the key window:
/// the game keeps the keyboard and the gamepad.
///
/// **How the game is held still.** Doom's menu pauses a single-player level
/// for as long as it is open. Adjusting leaves it open and only stops the
/// engine drawing it (`WoofIOS_SetMenuUndrawn`), so the pause that froze the
/// frame the player sees is the one still in force: no pause key is pressed,
/// no PAUSE graphic is drawn, and there is no second pause to keep track of
/// and undo. Done closes the menu. Leaving any other way leaves it open and
/// drawn, as the engine's own pause for an app in the background does.
///
/// **Saving.** Every way out saves what is on screen and gives it to the
/// overlay: Done, the app going to the background, and the session ending.
@MainActor
final class TouchLayoutLiveEditor {
    /// What is asked of the engine. The tests stand in for it.
    struct Engine {
        var setMenuUndrawn: @MainActor (Bool) -> Void = { WoofIOS_SetMenuUndrawn($0) }
        var closeMenu: @MainActor () -> Void = { WoofIOS_CloseMenu() }
    }

    /// The working copy and its steps, for as long as the editor is up.
    let draft = TouchLayoutEditorDraft()
    private(set) var geometry: TouchLayoutLiveGeometryModel?
    private(set) var window: UIWindow?
    private weak var overlay: TouchOverlayView?
    private let engine: Engine
    private let defaults: UserDefaults
    private var backgroundObserver: NSObjectProtocol?

    init(engine: Engine = Engine(), defaults: UserDefaults = .standard) {
        self.engine = engine
        self.defaults = defaults
    }

    var isAdjusting: Bool { overlay != nil }

    /// Puts the editor up over `overlay`'s session. Returns false, having
    /// done nothing, where the overlay says Adjust Controls may not be
    /// offered, or while the editor is already up.
    @discardableResult
    func begin(over overlay: TouchOverlayView) -> Bool {
        guard !isAdjusting, overlay.beginAdjusting() else { return false }
        self.overlay = overlay
        draft.begin(with: overlay.layouts)
        let model = TouchLayoutLiveGeometryModel(overlay.liveGeometry)
        geometry = model
        overlay.onAdjustingGeometry = { [weak model] in
            if let model, model.value != $0 { model.value = $0 }
        }
        overlay.onAdjustingEnded = { [weak self] in self?.leave() }
        engine.setMenuUndrawn(true)
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.leave() }
        }
        show(model, over: overlay)
        return true
    }

    /// Done: saves, and returns straight to play. The menu is closed and
    /// the game is running, with the controls where they now are.
    func done() { finish(closingMenu: true) }

    /// Every other way out (rule 7): the app went to the background, the
    /// session ended, a controller took the overlay's place or the menu
    /// closed under the editor. Saves, and leaves the menu as it is, drawn
    /// again. Nothing while the editor is not up.
    func leave() { finish(closingMenu: false) }

    /// Gives the overlay what is on screen, at once: every change is in
    /// force as it is made.
    func apply(_ layouts: TouchOverlayLayoutSet) {
        overlay?.layouts = layouts
    }

    private func finish(closingMenu: Bool) {
        guard let overlay else { return }
        self.overlay = nil
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
        overlay.onAdjustingGeometry = nil
        overlay.onAdjustingEnded = nil
        // A drag still under way is a step like any other, and is kept.
        draft.endStep()
        overlay.layouts = draft.layouts
        draft.save(to: defaults)
        window?.isHidden = true
        window = nil
        geometry = nil
        overlay.endAdjusting()
        engine.setMenuUndrawn(false)
        if closingMenu { engine.closeMenu() }
    }

    private func show(_ model: TouchLayoutLiveGeometryModel, over overlay: TouchOverlayView) {
        // No scene: an overlay that is in no window, which is a unit test.
        guard let scene = overlay.window?.windowScene else { return }
        let window = TouchLayoutLiveEditorWindow(windowScene: scene)
        window.rootViewController = TouchLayoutLiveEditorController(rootView: TouchLayoutLiveEditorView(
            draft: draft, model: model,
            apply: { [weak self] in self?.apply($0) },
            done: { [weak self] in self?.done() }))
        // Over SDL's window, and under the feedback sheet and SDL's error
        // box, which are at the alert level.
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = .dark
        // Not `makeKeyAndVisible`: the keyboard and the gamepad stay with
        // the game.
        window.isHidden = false
        self.window = window
    }
}

/// Covers the screen and takes every touch on it, and is never the key
/// window.
final class TouchLayoutLiveEditorWindow: UIWindow {
    override var canBecomeKey: Bool { false }
}

/// The window's root: answers for the session's window under it, so the
/// status bar stays hidden, the safe area stays the session's and the screen
/// turns only as the game would. The editor's view is its one child.
final class TouchLayoutLiveEditorController: OverlayWindowController {
    private let host: UIHostingController<TouchLayoutLiveEditorView>

    init(rootView: TouchLayoutLiveEditorView) {
        host = UIHostingController(rootView: rootView)
        super.init()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        host.view.backgroundColor = .clear
        // The view places everything from the session's own insets.
        host.safeAreaRegions = []
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

/// The editor over the paused game: the canvas over the whole window, and
/// over it the bar and, for a selected control, the chip.
///
/// The bar is where the Adjust Controls button was, top centre between MAP
/// and ≡, and at the bottom centre while the selected control is under that
/// place (`AdjustControlsPlacement.barFrame`). Nothing here moves from one
/// place to another: the bar and the chip are at their place or they are
/// not there.
struct TouchLayoutLiveEditorView: View {
    @Bindable var draft: TouchLayoutEditorDraft
    let model: TouchLayoutLiveGeometryModel
    let apply: @MainActor (TouchOverlayLayoutSet) -> Void
    let done: @MainActor () -> Void
    @State private var pill = CGSize(width: 150, height: TouchLayoutEditorToolbar.height)

    var body: some View {
        let geometry = model.value
        let area = geometry.chromeArea
        ZStack(alignment: .topLeading) {
            TouchLayoutEditorCanvasRepresentable(draft: draft, live: model)
            if area.width > 0, area.height > 0 {
                chrome(in: geometry.space, area: area, layout: geometry.layout(draft.overrides))
                    .frame(width: area.width, height: area.height, alignment: .topLeading)
                    .offset(x: area.minX, y: area.minY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .tint(.white)
        .preferredColorScheme(.dark)
        .onChange(of: draft.layouts) { _, layouts in apply(layouts) }
    }

    /// Everything over the canvas, in the coordinates of `area`.
    private func chrome(in space: TouchLayoutEditorSpace, area: CGRect, layout: TouchOverlayLayout) -> some View {
        let bar = Self.barFrame(for: pill, selection: draft.selection, area: area, layout: layout)
        return ZStack(alignment: .topLeading) {
            if let control = draft.selection, !draft.isHolding {
                TouchLayoutEditorPlacedChip(draft: draft, control: control, space: space, chrome: bar)
                    .transition(.opacity)
            }
            TouchLayoutEditorToolbar(canUndo: draft.canUndo, canRedo: draft.canRedo, close: nil,
                                     undo: { draft.undo() }, redo: { draft.redo() }, layouts: nil,
                                     done: done)
                .frame(maxWidth: AdjustControlsPlacement.barMaxWidth)
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { pill = $0 })
                .offset(x: bar.minX, y: bar.minY)
                // At its place or not there: it never travels between them.
                .transaction { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.15), value: draft.isHolding)
    }

    /// The bar's frame in the coordinates of `area`, for a bar of `size`
    /// with `selection` selected in `layout`.
    static func barFrame(for size: CGSize, selection: TouchOverlayControl?, area: CGRect,
                         layout: TouchOverlayLayout) -> CGRect {
        let band = AdjustControlsPlacement.band(in: layout)
        let selected = selection.map { TouchLayoutEditorMarks.square(round: layout.frame(for: $0)) }
        return AdjustControlsPlacement
            .barFrame(for: size, in: area, middle: (band.lowerBound + band.upperBound) / 2, selected: selected)
            .offsetBy(dx: -area.minX, dy: -area.minY)
    }
}
