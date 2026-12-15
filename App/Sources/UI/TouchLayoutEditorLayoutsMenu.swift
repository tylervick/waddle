import SwiftUI

/// One of the windows a device can give the game, as the layouts menu names
/// and draws it.
struct TouchLayoutWindow: Equatable, Identifiable {
    /// The layout this window uses.
    let shape: TouchLayoutShape
    let name: String
    let size: CGSize
    let insets: UIEdgeInsets
    var split: HalfOpenSplit?
    let isOnScreen: Bool
    var id: TouchLayoutShape { shape }

    /// An open iPhone Duo's window is at least this in both directions, and
    /// a closed one's is not (669 by 951 pt, and 466 by 678).
    static let openDuoSide: CGFloat = 600

    static let duoClosed = CGSize(width: 466, height: 678)
    static let duoOpen = CGSize(width: 951, height: 669)
    /// The column the system keeps for the clock and the status icons.
    static let duoInsets = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84)

    /// The windows this device has, the editor's own (`size`, `insets`,
    /// drawing `shape`) among them.
    ///
    /// A layout is kept for the window's shape and not for the device's
    /// pose, so on an iPhone Duo the names are those of the poses each
    /// shape belongs to with the device held the usual way up: closed is
    /// upright, open is sideways. Turned, it is the other way about, and
    /// then the one on screen is named for what it is: "Open, turned" is
    /// the layout Closed uses too.
    static func all(shape: TouchLayoutShape, size: CGSize, insets: UIEdgeInsets, hasHinge: Bool) -> [TouchLayoutWindow] {
        guard hasHinge else {
            return [TouchLayoutShape.upright, .sideways].map { other in
                let here = other == shape
                return TouchLayoutWindow(shape: other, name: other == .upright ? "Portrait" : "Landscape",
                                         size: here ? size : CGSize(width: size.height, height: size.width),
                                         insets: here ? insets : turned(insets), isOnScreen: here)
            }
        }
        let isOpen = min(size.width, size.height) >= openDuoSide
        let tabletop = CGSize(width: duoOpen.height, height: duoOpen.width)
        let bounds = CGRect(origin: .zero, size: tabletop)
        let split = HalfOpenSplit(bounds: bounds, hingePartiallyOpen: true, divisions: [
            FoldDivision(frame: CGRect(x: 0, y: bounds.midY - 20, width: bounds.width, height: 40), isActive: true),
        ])
        return [
            TouchLayoutWindow(shape: .upright, name: shape == .upright && isOpen ? "Open, turned" : "Closed",
                              size: shape == .upright ? size : duoClosed,
                              insets: shape == .upright ? insets : duoInsets, isOnScreen: shape == .upright),
            TouchLayoutWindow(shape: .sideways, name: shape == .sideways && !isOpen ? "Closed, turned" : "Open",
                              size: shape == .sideways ? size : duoOpen,
                              insets: shape == .sideways ? insets : duoInsets, isOnScreen: shape == .sideways),
            TouchLayoutWindow(shape: .tabletop, name: "Tabletop", size: tabletop,
                              insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0), split: split,
                              isOnScreen: shape == .tabletop),
        ]
    }

    /// A phone's insets after a quarter turn: what was above is at both
    /// sides, and the home indicator's is at the bottom either way. An iPad
    /// has no such cutout, and its insets stay.
    private static func turned(_ insets: UIEdgeInsets) -> UIEdgeInsets {
        if insets.top > 40 { return UIEdgeInsets(top: 0, left: insets.top, bottom: 21, right: insets.top) }
        let side = max(insets.left, insets.right)
        return side > 40 ? UIEdgeInsets(top: side, left: 0, bottom: 34, right: 0) : insets
    }

    /// Where the controls stand in it, and the picture behind them.
    func layout(_ overrides: TouchOverlayLayoutOverrides) -> TouchOverlayLayout {
        TouchOverlayLayout(bounds: CGRect(origin: .zero, size: size), safeAreaInsets: insets, hudReserve: 0,
                           overrides: overrides, pictureRect: picture, controlsArea: split?.controlsArea)
    }

    var picture: CGRect {
        TouchOverlayLayout.predictedPictureRect(in: split?.pictureArea ?? CGRect(origin: .zero, size: size))
    }
}

/// A small picture of a window: where the game is, and where the controls
/// are.
struct TouchLayoutPicture: View {
    let window: TouchLayoutWindow
    let overrides: TouchOverlayLayoutOverrides
    /// The longest side, in points.
    static let side: CGFloat = 92

    private var scale: CGFloat { Self.side / max(window.size.width, window.size.height, 1) }

    var body: some View {
        Canvas { context, size in
            let scale = size.width / max(window.size.width, 1)
            func scaled(_ rect: CGRect) -> CGRect { rect.applying(CGAffineTransform(scaleX: scale, y: scale)) }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            context.fill(Path(scaled(window.picture)), with: .color(.white.opacity(0.14)))
            let layout = window.layout(overrides)
            for control in TouchOverlayControl.drawOrder {
                let frame = scaled(layout.frame(for: control))
                let diameter = max(frame.width, 3.5)
                context.fill(Path(ellipseIn: CGRect(x: frame.midX - diameter / 2, y: frame.midY - diameter / 2,
                                                    width: diameter, height: diameter)),
                             with: .color(.white.opacity(0.75)))
            }
        }
        .frame(width: window.size.width * scale, height: window.size.height * scale)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(
            window.isOnScreen ? Color(uiColor: TouchLayoutEditorStyle.selectedRing) : .white.opacity(0.35),
            lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}

/// The layouts menu (issue #677): a picture of each shape the window can
/// have on this device, the one on screen marked; whether they are all one
/// arrangement; and while they are not, copying the one on screen to
/// another.
struct TouchLayoutEditorLayoutsMenu: View {
    static let width: CGFloat = 300

    @Bindable var draft: TouchLayoutEditorDraft
    let windows: [TouchLayoutWindow]
    /// Set while the player is asked which arrangement wins.
    @State private var isAskingToShare = false

    private var isSame: Bool { draft.layouts.sameInEveryShape }
    private var others: [TouchLayoutWindow] { windows.filter { !$0.isOnScreen } }
    private var here: String { windows.first(where: \.isOnScreen)?.name ?? "this one" }

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
            rows.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            rows.dynamicTypeSize(...DynamicTypeSize.large)
            ScrollView { rows.dynamicTypeSize(...DynamicTypeSize.large) }
        }
        .frame(width: Self.width)
        .foregroundStyle(TouchLayoutEditorStyle.text)
        .touchLayoutEditorSurface(in: RoundedRectangle(cornerRadius: TouchLayoutEditorStyle.cornerRadius,
                                                       style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .alert("Use this arrangement everywhere?", isPresented: $isAskingToShare) {
            Button("Use \(here)") { draft.shareEverywhere() }
                .accessibilityIdentifier("layoutEditorShareButton")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.shareMessage(here: here, others: others.map(\.name)))
        }
    }

    /// Says which arrangement wins, and that it can be taken back.
    static func shareMessage(here: String, others: [String]) -> String {
        "\(here), the one on screen, replaces \(others.joined(separator: " and ")). Undo puts them back."
    }

    static let putBackTitle = "Put Back As It Was"

    static let sameNote = "A change here is a change in every shape."
    static func separateNote(hasHinge: Bool) -> String {
        "Each shape keeps its own arrangement. \(hasHinge ? "Turn or fold" : "Turn") the device to edit another."
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Layouts").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { draft.resetAll() } label: {
                    Text("Reset All").font(.subheadline)
                        .foregroundStyle(TouchLayoutEditorStyle.secondaryText.opacity(canReset ? 1 : 0.45))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!canReset)
                .accessibilityIdentifier("layoutEditorResetAllButton")
            }
            HStack(alignment: .bottom, spacing: 14) {
                ForEach(windows) { window in
                    VStack(spacing: 5) {
                        TouchLayoutPicture(window: window, overrides: draft.layouts[window.shape])
                        HStack(spacing: 3) {
                            Text(window.name).lineLimit(1).fixedSize()
                            if window.isOnScreen { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                        .font(.caption)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .foregroundStyle(window.isOnScreen ? TouchLayoutEditorStyle.text
                                                               : TouchLayoutEditorStyle.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(window.name)
                    .accessibilityAddTraits(window.isOnScreen ? .isSelected : [])
                    .accessibilityIdentifier("layoutEditorShape.\(window.shape.rawValue)")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)
            Toggle("Same in every shape", isOn: Binding(get: { isSame }, set: { wanted in
                if !wanted {
                    draft.keepApart()
                } else if draft.layouts.areEqual {
                    draft.shareEverywhere()
                } else {
                    isAskingToShare = true
                }
            }))
            .font(.subheadline)
            .tint(.green)
            .frame(minHeight: 44)
            .accessibilityIdentifier("layoutEditorSameToggle")
            Text(isSame ? Self.sameNote : Self.separateNote(hasHinge: draft.hasHinge))
                .font(.footnote)
                .foregroundStyle(TouchLayoutEditorStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            // Only to a shape that has something else: a copy over the same
            // arrangement is nothing to offer.
            let differing = isSame ? [] : others.filter { draft.layouts[$0.shape] != draft.overrides }
            if !differing.isEmpty {
                VStack(spacing: 0) {
                    ForEach(differing) { window in
                        Button { draft.copy(to: window.shape) } label: {
                            Label("Copy to \(window.name)", systemImage: "doc.on.doc")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("layoutEditorCopyTo.\(window.shape.rawValue)")
                    }
                }
                .padding(.top, 2)
            }
            // Reset's other choice from issue #676: everything as it was
            // when the editor opened, without leaving it. Offered only when
            // that is somewhere else.
            if draft.hasChanges {
                Button { draft.putBack() } label: {
                    Label(Self.putBackTitle, systemImage: "arrow.uturn.backward")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("layoutEditorPutBackButton")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var canReset: Bool {
        TouchLayoutShape.allCases.contains { !draft.layouts[$0].isEmpty }
    }
}
