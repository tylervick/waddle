import SwiftUI
import UIKit

/// The menus' wall: Freedoom's BRICK9 above Freedoom's NUKAGE liquid, lit in
/// the engine's stepped light levels (#707; the owner's pick of 2026-12-15).
///
/// Drawn the way the engine draws, not the way a UI would: 2 pt per texel,
/// nearest-neighbour, and no blur, gradient, glow or noise of its own. Every
/// colour is one of the committed strips' texels (`Scripts/extract-freedoom-textures.py`
/// already put them through COLORMAP and PLAYPAL), so a darker patch is a
/// whole light level, never a blend.
///
/// - The wall darkens in whole brick courses away from a lamp near the top,
///   from level 9 at the lamp to 21, and in three steps either side of it.
/// - Below the horizon, the liquid is laid in perspective as `R_DrawPlanes`
///   lays a floor: one distance and one light level per row, 0 near to 7 far.
/// - It is composed once per window size into images (`WallBackdropCache`),
///   off the main thread and at a size rounded up to whole brick courses, so
///   a resize recomposes once per 32 pt and never stalls a frame. When the
///   pool first appears it turns, showing NUKAGE1, 2 and 3 in turn at the
///   engine's flat rate for a few cycles, then settles on NUKAGE1 for good
///   (the owner, on the Duo: the moving acid was distracting). With Reduce
///   Motion on it shows NUKAGE1 and never changes.
///
/// Decoration only: hidden from VoiceOver, under the safe area, and the same
/// in light and dark system settings (the strips are universal images).
struct WallBackdrop: View {
    enum Ground: Hashable {
        /// The wall from top to bottom.
        case wall
        /// The wall, with the pool across its bottom third.
        case wallAndPool
    }

    var ground: Ground = .wallAndPool
    /// Whole light levels added to the whole wall (not the pool), from 0 to
    /// `WallBackdropComposer.maxDarkening`: the game page and Settings sit
    /// `menuDarkening` steps darker than the shelf.
    var darkening: Int = 0

    /// How much darker than the shelf the menus' wall is: the game page,
    /// Settings and every screen under it (#710, #711; the owner's pick on
    /// 2026-12-22). Their headers and footers stand straight on it, with no
    /// bed behind them, so the lightest texel this wall has, the lamp's at
    /// level 18, is what they are held to: `AppSecondaryText` reaches 4.97:1
    /// there and the system's secondary label 5.1:1 (`MenuWallTests`).
    nonisolated static let menuDarkening = 9
    /// Where the pool starts, in points below the backdrop's top, moved down
    /// to the next whole brick course. Nil is the bottom third. Read only with
    /// `.wallAndPool`: the shelf puts the pool below its first tile row.
    var poolTop: CGFloat?

    /// The highest a borrowed picture's pool may start, in points below the
    /// backdrop's top, while this layout's own is composed: the shelf's first
    /// tile row ends there. Nil is where this layout's own pool starts.
    var poolLimit: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            WallBackdropPicture(
                layout: WallBackdropComposer.Layout(points: proxy.size, ground: ground, darkening: darkening,
                                                    poolTop: poolTop),
                poolLimit: poolLimit,
                animates: Self.liquidAnimates(ground: ground, reduceMotion: reduceMotion))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: The liquid's clock

    /// The engine animates a flat every 8 tics of 1/35 s (`P_UpdateSpecials`).
    static let liquidFrameInterval: TimeInterval = 8.0 / 35.0

    /// How many times the pool shows NUKAGE1, 2 and 3 before it settles:
    /// about 2 s.
    static let liquidTurns = 3

    /// Whether anything may move at all: only a pool does, briefly, and not
    /// with Reduce Motion on.
    static func liquidAnimates(ground: Ground, reduceMotion: Bool) -> Bool {
        ground == .wallAndPool && !reduceMotion
    }
}

/// Draws the composed frames, and turns the liquid's in Core Animation rather
/// than in SwiftUI. A `TimelineView` did it until #709 put the backdrop behind
/// the shelf: each of its ticks updated the shelf's own view graph, and a tap
/// on a tile's open context menu was swallowed about one time in three
/// (`docs/learnings/a-ticking-view-swallows-menu-taps.md`).
///
/// The view asks for its own picture too. A `.task(id:)` did, and SwiftUI never
/// started it for the last of several layouts in one frame
/// (`docs/learnings/task-id-misses-the-last-change-in-a-frame.md`).
private struct WallBackdropPicture: UIViewRepresentable {
    let layout: WallBackdropComposer.Layout
    let poolLimit: CGFloat?
    let animates: Bool

    func makeUIView(context: Context) -> WallBackdropPictureView { WallBackdropPictureView() }

    func updateUIView(_ view: WallBackdropPictureView, context: Context) {
        view.want(layout, poolLimit: poolLimit, animates: animates)
    }

    static func dismantleUIView(_ view: WallBackdropPictureView, coordinator: ()) {
        view.stopWaiting()
    }
}

final class WallBackdropPictureView: UIView {
    static let animationKey = "liquid"
    let picture = CALayer()
    var cache = WallBackdropCache.shared
    private var images: [CGImage] = []
    private var animates = false
    /// The layout the picture on screen was composed for, and the one asked
    /// for last: the same, except while the latter is being composed.
    private(set) var shown: WallBackdropComposer.Layout?
    private var wanted: WallBackdropComposer.Layout?
    private var waiting: Task<Void, Never>?
    /// When the pool's one turn began: the first time this view showed a pool
    /// that may move. Nil until then.
    private(set) var turnBegan: CFTimeInterval?
    /// The clock the turn is timed by; tests move it.
    var now: () -> CFTimeInterval = CACurrentMediaTime

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        // Until there is a picture that may be shown.
        backgroundColor = UIColor(Color.appBackground)
        isUserInteractionEnabled = false
        // Nearest-neighbour: a texel is a square of whole pixels.
        picture.magnificationFilter = .nearest
        picture.minificationFilter = .nearest
        layer.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows `layout`'s picture: at once if it is composed already, else as
    /// soon as it is, whatever was asked for before. Until then the picture on
    /// screen stays, or the nearest cached one stands in, but only one whose
    /// pool starts no higher than `poolLimit` (nil: than `layout`'s own). With
    /// none, the flat page colour shows.
    func want(_ layout: WallBackdropComposer.Layout, poolLimit: CGFloat? = nil, animates: Bool) {
        if wanted != layout {
            stopWaiting()
            wanted = layout
        }
        if let exact = cache.cached(layout) {
            stopWaiting()
            show(exact, animates: animates)
            return
        }
        if shown == layout {
            show(images, animates: animates)
            return
        }
        let limit = poolLimit.map { Int(($0 / WallBackdropComposer.pointsPerTexel).rounded(.up)) }
        if let shown, shown.canStandIn(for: layout, highestPool: limit) {
            show(images, animates: animates)
        } else if let near = cache.nearest(to: layout, highestPool: limit) {
            show(near, animates: animates)
        } else {
            shown = nil
            show([], animates: false)
        }
        self.animates = animates
        guard waiting == nil else { return }
        waiting = Task { [weak self, cache] in
            guard let composed = await cache.frames(for: layout), !Task.isCancelled,
                  let self, self.wanted == layout else { return }
            self.waiting = nil
            self.show(composed, animates: self.animates)
        }
    }

    func stopWaiting() {
        waiting?.cancel()
        waiting = nil
    }

    private func show(_ frames: WallBackdropFrames, animates: Bool) {
        shown = frames.layout
        show(frames.images, animates: animates)
    }

    /// The first image, and with `animates` each of them in turn until the
    /// pool's one turn is over. That turn begins the first time a pool that
    /// may move is shown; pictures shown during it (the shelf's first layout
    /// passes) carry it on to the same end, and any shown after it (Home and
    /// back, a fold, a rotation, a resize) stay settled. Asked again for what
    /// it already shows it changes nothing, so the liquid does not start over.
    func show(_ images: [CGImage], animates: Bool) {
        let same = images.count == self.images.count && zip(images, self.images).allSatisfy { $0 === $1 }
        guard !same || animates != self.animates else { return }
        self.images = images
        self.animates = animates
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = images.first
        picture.removeAnimation(forKey: Self.animationKey)
        if animates, images.count > 1 {
            let now = now()
            let began = turnBegan ?? now
            turnBegan = began
            let turn = Self.liquid(images, beginTime: began)
            if now < began + turn.duration * Double(turn.repeatCount) {
                picture.add(turn, forKey: Self.animationKey)
            }
        }
        CATransaction.commit()
        setNeedsLayout()
    }

    /// NUKAGE1, 2 and 3 in turn at the engine's flat rate, `liquidTurns`
    /// times from `beginTime`. Then it is removed, and the layer's own
    /// contents, NUKAGE1, stay: the settled pool is Reduce Motion's.
    static func liquid(_ images: [CGImage], beginTime: CFTimeInterval) -> CAKeyframeAnimation {
        let turn = CAKeyframeAnimation(keyPath: "contents")
        turn.values = images
        turn.calculationMode = .discrete
        // Discrete: one more time than there are values.
        turn.keyTimes = (0...images.count).map { NSNumber(value: Double($0) / Double(images.count)) }
        turn.duration = WallBackdrop.liquidFrameInterval * Double(images.count)
        turn.repeatCount = Float(WallBackdrop.liquidTurns)
        turn.beginTime = beginTime
        return turn
    }

    /// An image composed for this size covers it at 2 pt per texel: drawn at
    /// that scale, centred across (so the lamp stays in the middle) on a whole
    /// point, and cut at the bottom. One composed for an earlier, smaller size
    /// is stretched to cover until this size's is ready.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = images.first else { return }
        var size = CGSize(width: CGFloat(image.width) * WallBackdropComposer.pointsPerTexel,
                          height: CGFloat(image.height) * WallBackdropComposer.pointsPerTexel)
        let stretch = max(1, bounds.width / size.width, bounds.height / size.height)
        size = CGSize(width: size.width * stretch, height: size.height * stretch)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = CGRect(origin: CGPoint(x: -((size.width - bounds.width) / 2).rounded(.down), y: 0), size: size)
        CATransaction.commit()
    }
}

// MARK: - Textures

/// The committed strips, read once: each texture repeated once per light
/// level, lightest at the top. `Scripts/extract-freedoom-textures.py` writes
/// them; the level ranges here are its `WALL_LEVELS` and `POOL_LEVELS`.
struct WallBackdropTexture {
    let width: Int
    let height: Int
    let firstLevel: Int
    let levelCount: Int
    /// RGBA, one `UInt32` per texel, every level in order.
    let texels: [UInt32]

    static let wallFirstLevel = 9
    static let wallLevelCount = 23   // 9...31
    static let poolFirstLevel = 0
    static let poolLevelCount = 8    // 0...7

    /// The texel at (x, y) of the texture at `level`, wrapping as the engine
    /// tiles a texture.
    @inline(__always)
    func texel(x: Int, y: Int, level: Int) -> UInt32 {
        let l = min(max(level - firstLevel, 0), levelCount - 1)
        let tx = ((x % width) + width) % width
        let ty = ((y % height) + height) % height
        return texels[(l * height + ty) * width + tx]
    }

    /// Reads an image set from the app's asset catalogue into texels.
    static func load(named name: String, width: Int, height: Int,
                     firstLevel: Int, levelCount: Int,
                     bundle: Bundle = .main) -> WallBackdropTexture? {
        guard let image = UIImage(named: name, in: bundle, with: nil)?.cgImage,
              image.width == width, image.height == height * levelCount,
              let texels = rgba(of: image) else { return nil }
        return WallBackdropTexture(width: width, height: height, firstLevel: firstLevel,
                                   levelCount: levelCount, texels: texels)
    }

    /// The image's pixels as sRGB RGBA, unscaled and so unchanged.
    static func rgba(of image: CGImage) -> [UInt32]? {
        let (w, h) = (image.width, image.height)
        var out = [UInt32](repeating: 0, count: w * h)
        let drawn = out.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                              | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? out : nil
    }

    struct Textures {
        let wall: WallBackdropTexture
        /// NUKAGE1, 2, 3.
        let liquid: [WallBackdropTexture]
    }

    static func loadSet(bundle: Bundle = .main) -> Textures? {
        guard let wall = load(named: "BackdropBRICK9", width: 64, height: 128,
                              firstLevel: wallFirstLevel, levelCount: wallLevelCount, bundle: bundle)
        else { return nil }
        let liquid = (1...3).compactMap {
            load(named: "BackdropNUKAGE\($0)", width: 64, height: 64,
                 firstLevel: poolFirstLevel, levelCount: poolLevelCount, bundle: bundle)
        }
        return liquid.count == 3 ? Textures(wall: wall, liquid: liquid) : nil
    }
}

// MARK: - Composition

/// Where every texel of the backdrop comes from, and at which light level.
/// Pure, so tests can hold the lighting to the rules in `WallBackdrop`.
enum WallBackdropComposer {
    static let pointsPerTexel: CGFloat = 2
    /// The size step a layout is composed at, in texels: one brick course.
    static let quantum = 16
    /// BRICK9's courses are 16 texels; the wall steps in whole courses.
    static let course = 16
    static let lampLevel = 9
    static let darkestWallLevel = 21
    /// The one row above the horizon, the wall's foot in shadow.
    static let horizonEdgeLevel = 24
    /// As dark as the caller may ask for: the menus' `WallBackdrop.menuDarkening`.
    static let maxDarkening = WallBackdrop.menuDarkening
    /// COLORMAP's darkest level. Darkening never goes past it: the far
    /// courses of a menu's wall and the horizon's edge stop here.
    static let darkestLevel = 31
    static let nearPoolLevel = 0
    static let farPoolLevel = 7
    /// Half-widths, in texels, of the three bands either side of the lamp.
    static let lampBands = [44, 72, 104]
    /// The wall's texture offset, so the lamp does not sit on a joint.
    static let wallOffsetX = 12
    /// The floor's eye height and focal length, in texels, and the flat's offset.
    static let eye = 46.0
    static let focal = 110.0
    static let poolOffset = (x: 9, y: 20)

    struct Layout: Hashable {
        let width: Int
        let height: Int
        let ground: WallBackdrop.Ground
        let darkening: Int
        /// The first row of the pool, or `height` with no pool.
        let horizon: Int

        init(width: Int, height: Int, ground: WallBackdrop.Ground, darkening: Int, horizon: Int? = nil) {
            self.width = max(1, width)
            self.height = max(1, height)
            self.ground = ground
            self.darkening = min(max(darkening, 0), WallBackdropComposer.maxDarkening)
            self.horizon = ground == .wallAndPool
                ? min(max(horizon ?? self.height - self.height / 3, 1), self.height)
                : self.height
        }

        /// Texels enough to cover `points`, rounded up to whole brick
        /// courses (16 texels, 32 pt) both ways. A window being resized, or a
        /// sheet's detent being dragged, so composes once per 32 pt it
        /// crosses, not once per point.
        init(points: CGSize, ground: WallBackdrop.Ground, darkening: Int, poolTop: CGFloat? = nil) {
            func texels(_ length: CGFloat) -> Int {
                let exact = Int((max(length, 1) / pointsPerTexel).rounded(.up))
                return (exact + quantum - 1) / quantum * quantum
            }
            self.init(width: texels(points.width), height: texels(points.height),
                      ground: ground, darkening: darkening, horizon: poolTop.map(texels))
        }

        /// Whether this layout's picture may be shown while `other`'s is
        /// composed: only if its pool starts no higher than row `highestPool`
        /// (nil: than `other`'s own), so it is never behind what `other` keeps
        /// clear of it. A wall has no pool to be in the way; over one, only a
        /// wall will do. Stretching a picture only moves its pool down.
        func canStandIn(for other: Layout, highestPool: Int? = nil) -> Bool {
            if ground == .wall { return true }
            return other.ground == .wallAndPool && horizon >= highestPool ?? other.horizon
        }

        var lampColumn: Int { width / 2 }
        /// The lamp sits a tenth of the way down, near the toolbar.
        var lampRow: Int { height / 10 }
    }

    /// The light level of the course holding row `y`, at the lamp's column:
    /// it darkens in whole courses below the lamp, and lightens a little in the
    /// last two courses above a pool, which lights them.
    static func courseLevel(row y: Int, layout: Layout) -> Int {
        let start = y - y % course
        let end = min(layout.horizon, start + course)
        let middle = Double(start + end) / 2
        let distance = max(0, middle - Double(layout.lampRow)) / Double(course)
        var level = min(darkestWallLevel,
                        lampLevel + Int(distance * Double(darkestWallLevel - lampLevel) / 3.2))
        if layout.ground == .wallAndPool {
            let above = Double(layout.horizon - end) / Double(course)
            level = min(level, darkestWallLevel - (above < 0.6 ? 4 : above < 1.6 ? 2 : 0))
        }
        return level
    }

    /// The light level of the wall texel at (x, y): its course's level at the
    /// lamp, three steps darker in each band away from it, and the caller's
    /// darkening on top.
    static func wallLevel(x: Int, y: Int, layout: Layout) -> Int {
        rowLevels(y: y, layout: layout)[band(x: x, layout: layout)]
    }

    /// Which band of the lamp column `x` lies in: 0 at the lamp, up to
    /// `lampBands.count` beyond the outermost.
    static func band(x: Int, layout: Layout) -> Int {
        let offset = abs(x - layout.lampColumn)
        return lampBands.firstIndex { offset < $0 } ?? lampBands.count
    }

    /// Row `y`'s level in each band, darkening included: the composer looks
    /// these up once a row, not once a texel.
    static func rowLevels(y: Int, layout: Layout) -> [Int] {
        if y == layout.horizon - 1 && layout.ground == .wallAndPool {
            return Array(repeating: min(darkestLevel, horizonEdgeLevel + layout.darkening),
                         count: lampBands.count + 1)
        }
        let lit = courseLevel(row: y, layout: layout)
        let away = min(darkestWallLevel, lit + 6)
        return (0...lampBands.count).map { band in
            min(darkestLevel,
                (band == lampBands.count ? away : lit + band * (away - lit) / lampBands.count) + layout.darkening)
        }
    }

    /// One pool row's distance (as a texture scale) and light level: near the
    /// viewer at the bottom, far at the horizon.
    static func poolRow(_ r: Int) -> (distance: Double, level: Int) {
        let distance = eye * focal / (eye + Double(r))
        let scaled = Double(farPoolLevel - nearPoolLevel) * (distance / focal - 0.35) / 0.65
        let level = min(max(nearPoolLevel + Int(scaled.rounded()), nearPoolLevel), farPoolLevel)
        return (distance, level)
    }

    /// The frames to show in turn: one with no pool, else one per liquid frame.
    static func compose(_ layout: Layout, textures: WallBackdropTexture.Textures) -> [CGImage] {
        let (w, h) = (layout.width, layout.height)
        let bands = (0..<w).map { band(x: $0, layout: layout) }
        var wall = [UInt32](repeating: 0, count: w * layout.horizon)
        for y in 0..<layout.horizon {
            // A size the window has already passed stops here, not at the end.
            if Task.isCancelled { return [] }
            let levels = rowLevels(y: y, layout: layout)
            for x in 0..<w {
                wall[y * w + x] = textures.wall.texel(x: x + wallOffsetX, y: y, level: levels[bands[x]])
            }
        }
        guard layout.ground == .wallAndPool else {
            return image(wall, width: w, height: h).map { [$0] } ?? []
        }
        let rows = (0..<(h - layout.horizon)).map(poolRow)
        return textures.liquid.compactMap { flat in
            var texels = wall
            texels.reserveCapacity(w * h)
            for (distance, level) in rows {
                if Task.isCancelled { return nil }
                let ty = Int(-distance + Double(poolOffset.y))
                for x in 0..<w {
                    let tx = Int(Double(x - layout.lampColumn) * distance / focal) + poolOffset.x
                    texels.append(flat.texel(x: tx, y: ty, level: level))
                }
            }
            return image(texels, width: w, height: h)
        }
    }

    private static func image(_ texels: [UInt32], width: Int, height: Int) -> CGImage? {
        guard texels.count == width * height,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: texels.withUnsafeBytes { Data($0) } as CFData)
        else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                                                    | CGBitmapInfo.byteOrder32Big.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }
}

/// One size's composed frames: one image with no pool, else one per liquid
/// frame. CGImages are immutable, so the frames cross from the composing task.
struct WallBackdropFrames: @unchecked Sendable {
    let layout: WallBackdropComposer.Layout
    let images: [CGImage]
}

/// Composed frames by layout. A size is composed once, off the main thread;
/// the view reads only what is already here and shows its last frames until a
/// new size's are ready, so a resize never stalls a frame. A handful of
/// layouts is all a session sees (rotation, the Duo's poses, iPad windows),
/// so it keeps the most recently used few.
///
/// A resize passes through sizes it never settles on. When every view that
/// asked for a size has moved on (its task is cancelled), that size's
/// composition is cancelled and nothing it made reaches the cache: a fast
/// drag cannot evict the size on screen with sizes it has already left.
@MainActor
final class WallBackdropCache {
    typealias Compose = @Sendable (WallBackdropComposer.Layout, WallBackdropTexture.Textures) -> [CGImage]

    static let shared = WallBackdropCache()

    private let compose: Compose
    private let loadTextures: () -> WallBackdropTexture.Textures?
    private lazy var textures = loadTextures()
    private var frames: [WallBackdropComposer.Layout: WallBackdropFrames] = [:]
    private var inFlight: [WallBackdropComposer.Layout: Job] = [:]
    /// Least recently used first.
    private var order: [WallBackdropComposer.Layout] = []
    static let capacity = 8

    init(compose: @escaping Compose = WallBackdropComposer.compose,
         textures: @escaping () -> WallBackdropTexture.Textures? = { WallBackdropTexture.loadSet() }) {
        self.compose = compose
        self.loadTextures = textures
    }

    /// The frames for `layout` if they are composed already. Never composes.
    func cached(_ layout: WallBackdropComposer.Layout) -> WallBackdropFrames? {
        guard let hit = frames[layout] else { return nil }
        touch(layout)
        return hit
    }

    /// The cached frames nearest in size to `layout` with its ground and
    /// darkening, to stand in until `layout`'s own are composed. Never composes.
    /// Of two equally near, the larger wins, so the stand-in is cropped
    /// rather than stretched; the order never depends on the dictionary's.
    /// One whose pool starts too high is never lent (`Layout.canStandIn`).
    func nearest(to layout: WallBackdropComposer.Layout, highestPool: Int? = nil) -> WallBackdropFrames? {
        // One size can be cached with its pool at several heights, so those
        // last two break the ties the sizes leave.
        func rank(_ l: WallBackdropComposer.Layout)
            -> (distance: Int, smallness: Int, width: Int, poolDistance: Int, horizon: Int) {
            (abs(l.width - layout.width) + abs(l.height - layout.height), -(l.width * l.height), -l.width,
             abs(l.horizon - layout.horizon), -l.horizon)
        }
        return frames.keys
            .filter {
                $0.ground == layout.ground && $0.darkening == layout.darkening
                    && $0.canStandIn(for: layout, highestPool: highestPool)
            }
            .min { rank($0) < rank($1) }
            .flatMap { frames[$0] }
    }

    /// The frames for `layout`, composed off the main actor the first time
    /// (once, however many views ask at once). Nil, and nothing cached, if the
    /// caller's task is cancelled before they are ready.
    func frames(for layout: WallBackdropComposer.Layout) async -> WallBackdropFrames? {
        if let hit = cached(layout) { return hit }
        guard let textures else { return nil }
        let job: Job
        if let running = inFlight[layout], !running.isCancelled {
            job = running
        } else {
            let compose = self.compose
            job = Job(Task.detached(priority: .userInitiated) {
                let images = compose(layout, textures)
                return Task.isCancelled ? nil : WallBackdropFrames(layout: layout, images: images)
            })
            inFlight[layout] = job
        }
        job.join()
        let composed = await withTaskCancellationHandler {
            await job.task.value
        } onCancel: {
            job.leave()
        }
        // The composition has ended, finished or cancelled, once its value is in.
        if inFlight[layout] === job { inFlight[layout] = nil }
        guard !Task.isCancelled, let composed else { return nil }
        if frames[layout] == nil {
            frames[layout] = composed
            order.append(layout)
            if order.count > Self.capacity { frames[order.removeFirst()] = nil }
        }
        return composed
    }

    private func touch(_ layout: WallBackdropComposer.Layout) {
        if let i = order.firstIndex(of: layout), i != order.count - 1 {
            order.remove(at: i)
            order.append(layout)
        }
    }

    /// One size's composition and how many callers still wait for it; the
    /// last to leave cancels it. `leave` runs from a cancellation handler on
    /// any thread, hence the lock.
    private final class Job: @unchecked Sendable {
        let task: Task<WallBackdropFrames?, Never>
        private let lock = NSLock()
        private var waiters = 0

        init(_ task: Task<WallBackdropFrames?, Never>) { self.task = task }

        var isCancelled: Bool { task.isCancelled }

        func join() { lock.withLock { waiters += 1 } }

        func leave() {
            let last = lock.withLock { waiters -= 1; return waiters == 0 }
            if last { task.cancel() }
        }
    }
}
