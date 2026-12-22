import SwiftUI
import XCTest
@testable import Waddle

/// The menus' backdrop (#707): the liquid's clock, the light levels it draws
/// at, and the committed strips agreeing with what the composer slices.
@MainActor
final class WallBackdropTests: XCTestCase {

    private typealias Composer = WallBackdropComposer

    // MARK: Reduce Motion

    private func poolFrames() throws -> [CGImage] {
        Composer.compose(layout(.wallAndPool), textures: try XCTUnwrap(WallBackdropTexture.loadSet()))
    }

    /// With Reduce Motion on the pool shows NUKAGE1 and never changes: no
    /// animation at all, also when the setting is turned on while it moves.
    func testReduceMotionShowsNukage1AndNeverChanges() throws {
        XCTAssertFalse(WallBackdrop.liquidAnimates(ground: .wallAndPool, reduceMotion: true))
        let frames = try poolFrames()
        let view = WallBackdropPictureView()
        for movedBefore in [false, true] {
            if movedBefore { view.show(frames, animates: true) }
            view.show(frames, animates: false)
            XCTAssertTrue(view.picture.contents as AnyObject === frames[0], "Reduce Motion must hold NUKAGE1")
            XCTAssertNil(view.picture.animationKeys(), "a still pool has nothing to change it")
        }
    }

    /// Without it, the pool shows NUKAGE1, 2 and 3 in turn, each for 8 tics
    /// of 1/35 s, as the engine animates a flat, three times over (about
    /// 2 s), and then the animation is gone.
    func testLiquidCyclesAtTheEnginesFlatRate() throws {
        XCTAssertEqual(WallBackdrop.liquidFrameInterval, 8.0 / 35.0, accuracy: 1e-12)
        XCTAssertTrue(WallBackdrop.liquidAnimates(ground: .wallAndPool, reduceMotion: false))
        XCTAssertFalse(WallBackdrop.liquidAnimates(ground: .wall, reduceMotion: false),
                       "a wall with no pool never redraws")
        let frames = try poolFrames()
        let view = WallBackdropPictureView()
        view.show(frames, animates: true)
        let turn = try XCTUnwrap(view.picture.animation(forKey: WallBackdropPictureView.animationKey)
            as? CAKeyframeAnimation)
        XCTAssertEqual(turn.keyPath, "contents")
        XCTAssertEqual(turn.calculationMode, .discrete, "a frame is shown or not, never blended")
        let values = try XCTUnwrap(turn.values)
        XCTAssertEqual(values.count, 3)
        for (value, frame) in zip(values, frames) { XCTAssertTrue(value as AnyObject === frame) }
        let times = try XCTUnwrap(turn.keyTimes).map(\.doubleValue)
        XCTAssertEqual(times.count, 4)
        for (a, b) in zip(times, times.dropFirst()) {
            XCTAssertEqual((b - a) * turn.duration, 8.0 / 35.0, accuracy: 1e-9)
        }
        XCTAssertEqual(turn.repeatCount, 3)
        XCTAssertEqual(turn.duration * Double(turn.repeatCount), 9 * 8.0 / 35.0, accuracy: 1e-9,
                       "three cycles of three frames: about 2 s")
        XCTAssertTrue(turn.isRemovedOnCompletion, "a turn kept after its end would hold its last frame")
    }

    /// In a window, the pool turns, then settles on NUKAGE1, the frame Reduce
    /// Motion shows, and stays settled after its window has been away, as it
    /// is after Home and back, and when it is shown again.
    func testThePoolTurnsBrieflyThenSettlesForGood() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let frames = try poolFrames()
        let view = WallBackdropPictureView(frame: window.bounds)
        window.addSubview(view)
        /// The frames on screen over `seconds`, and whether a turn is still
        /// running by its own clock at the end.
        func watch(_ seconds: TimeInterval) -> (frames: Set<ObjectIdentifier>, turning: Bool) {
            var seen = Set<ObjectIdentifier>()
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                if let contents = view.picture.presentation()?.contents {
                    seen.insert(ObjectIdentifier(contents as AnyObject))
                }
            }
            let turn = view.picture.animation(forKey: WallBackdropPictureView.animationKey)
            let turning = turn.map { CACurrentMediaTime() < $0.beginTime + $0.duration * Double($0.repeatCount) }
            return (seen, turning ?? false)
        }
        view.show(frames, animates: true)
        XCTAssertEqual(watch(0.8).frames.count, 3, "the pool did not show NUKAGE1, 2 and 3 in turn")
        _ = watch(3 * 3 * WallBackdrop.liquidFrameInterval - 0.8 + 0.2)
        var after = watch(1)
        XCTAssertEqual(after.frames, [ObjectIdentifier(frames[0])], "the pool did not settle on NUKAGE1")
        XCTAssertFalse(after.turning, "the pool is still turning after its turn")
        view.removeFromSuperview()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.addSubview(view)
        view.show(frames, animates: true)
        after = watch(1)
        XCTAssertEqual(after.frames, [ObjectIdentifier(frames[0])], "the pool turned again after its window was away")
        XCTAssertFalse(after.turning)
    }

    /// A picture shown during the turn, as the shelf's first layout passes
    /// show several, carries the turn on to the same end; one shown after it,
    /// as a fold, rotation or resize shows, stays settled.
    func testAPictureShownDuringTheTurnEndsItOnTimeAndOneShownAfterStaysStill() throws {
        let first = try poolFrames()
        let textures = try XCTUnwrap(WallBackdropTexture.loadSet())
        let second = Composer.compose(Composer.Layout(points: CGSize(width: 440, height: 956), ground: .wallAndPool,
                                                      darkening: 0), textures: textures)
        let third = Composer.compose(Composer.Layout(points: CGSize(width: 956, height: 440), ground: .wallAndPool,
                                                     darkening: 0), textures: textures)
        let view = WallBackdropPictureView()
        var clock: CFTimeInterval = 1000
        view.now = { clock }
        view.show(first, animates: true)
        let turn = try XCTUnwrap(view.picture.animation(forKey: WallBackdropPictureView.animationKey))
        XCTAssertEqual(turn.beginTime, 1000)
        let length = turn.duration * Double(turn.repeatCount)
        clock += length / 2
        view.show(second, animates: true)
        let carried = try XCTUnwrap(view.picture.animation(forKey: WallBackdropPictureView.animationKey)
            as? CAKeyframeAnimation, "a new picture in the middle of the turn stopped it")
        XCTAssertEqual(carried.beginTime, 1000, "the turn started over")
        XCTAssertTrue(carried.values?.first as AnyObject === second[0])
        clock = 1000 + length + 0.01
        view.show(third, animates: true)
        XCTAssertNil(view.picture.animationKeys(), "a picture shown after the turn turned again")
        XCTAssertTrue(view.picture.contents as AnyObject === third[0])
    }

    /// The picture covers its view at 2 pt per texel with the lamp in the
    /// middle, and a smaller one is stretched to cover.
    func testThePictureCoversItsView() throws {
        let frames = try poolFrames()   // 208 x 448 texels
        let view = WallBackdropPictureView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        view.show(frames, animates: false)
        view.layoutIfNeeded()
        XCTAssertEqual(view.picture.frame, CGRect(x: -7, y: 0, width: 416, height: 896))
        view.frame.size = CGSize(width: 832, height: 874)
        view.layoutIfNeeded()
        XCTAssertEqual(view.picture.frame, CGRect(x: 0, y: 0, width: 832, height: 1792))
    }

    // MARK: Light levels

    private func layout(_ ground: WallBackdrop.Ground, darkening: Int = 0) -> Composer.Layout {
        Composer.Layout(points: CGSize(width: 402, height: 874), ground: ground, darkening: darkening)
    }

    /// 2 pt per texel, rounded up to whole brick courses (16 texels) so the
    /// image covers the window: 402 x 875 pt is 201 x 438 texels, composed at
    /// 208 x 448.
    func testLayoutIsTwoPointsPerTexelInWholeCourses() {
        let l = Composer.Layout(points: CGSize(width: 402, height: 875), ground: .wall, darkening: 0)
        XCTAssertEqual(l.width, 208)
        XCTAssertEqual(l.height, 448)
        let exact = Composer.Layout(points: CGSize(width: 384, height: 64), ground: .wall, darkening: 0)
        XCTAssertEqual(exact.width, 192, "a size already on a course is not rounded further")
        XCTAssertEqual(exact.height, 32)
    }

    /// A pool put at a height of the caller's starts on the next whole course
    /// down, stays inside the backdrop, and is ignored on a bare wall.
    func testThePoolStartsOnTheNextCourseBelowWhereItIsPut() {
        func horizon(_ top: CGFloat?, _ ground: WallBackdrop.Ground = .wallAndPool) -> Int {
            Composer.Layout(points: CGSize(width: 402, height: 874), ground: ground,
                            darkening: 0, poolTop: top).horizon
        }
        XCTAssertEqual(horizon(nil), 448 - 448 / 3, "the bottom third")
        XCTAssertEqual(horizon(640), 320)
        XCTAssertEqual(horizon(641), 336)
        XCTAssertEqual(horizon(5000), 448)
        XCTAssertEqual(horizon(640, .wall), 448)
    }

    /// One size cached with its pool at two heights: the nearer pool stands in.
    func testNearestPrefersTheNearerPool() async {
        for order in [[448.0, 640.0], [640.0, 448.0]] {
            let cache = blankCache()
            func at(_ top: CGFloat) -> Composer.Layout {
                Composer.Layout(points: CGSize(width: 402, height: 874), ground: .wallAndPool,
                                darkening: 0, poolTop: top)
            }
            for top in order { _ = await cache.frames(for: at(top)) }
            let want = cache.cached(at(640))?.images.first
            XCTAssertTrue(cache.nearest(to: at(608))?.images.first === want, "cached in the order \(order)")
        }
    }

    private func pool(at top: CGFloat) -> Composer.Layout {
        Composer.Layout(points: CGSize(width: 402, height: 874), ground: .wallAndPool, darkening: 0, poolTop: top)
    }

    /// A cached pool that starts higher than the new layout allows is not
    /// lent: it would be behind what that layout keeps clear of its pool.
    /// With no pool in the new layout, only a bare wall is.
    func testAPoolThatStartsTooHighIsNeverBorrowed() async {
        let cache = blankCache()
        _ = await cache.frames(for: pool(at: 608))
        XCTAssertNil(cache.nearest(to: pool(at: 640)), "its pool starts a course higher")
        XCTAssertNil(cache.nearest(to: pool(at: 704), highestPool: 305), "and above the row it must clear")
        XCTAssertNotNil(cache.nearest(to: pool(at: 704), highestPool: 304), "but just below that row it may")
        XCTAssertNotNil(cache.nearest(to: pool(at: 576)), "a lower pool is in nobody's way")
        XCTAssertNil(cache.nearest(to: layout(.wall)), "no pool is allowed at all")
        _ = await cache.frames(for: pool(at: 5000))
        XCTAssertNil(cache.nearest(to: layout(.wall)), "whatever its height")
        let wall = await cache.frames(for: size(700, .wall))
        XCTAssertTrue(cache.nearest(to: layout(.wall))?.images.first === wall?.images.first)
    }

    /// The same rule for the picture already on screen, and the picture of the
    /// layout asked for last always ends up there.
    func testTheViewEndsWithTheLastLayoutsPictureAndNeverShowsAPoolTooHigh() async throws {
        let cache = blankCache()
        let view = WallBackdropPictureView()
        view.cache = cache
        // The pool's one turn is timed by this clock, not by how long
        // composing these layouts takes.
        var clock = CACurrentMediaTime()
        view.now = { clock }
        func settle(on layout: Composer.Layout) async throws {
            let deadline = Date().addingTimeInterval(10)
            while view.shown != layout, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(view.shown, layout)
            let exact = try XCTUnwrap(cache.cached(layout)?.images.first)
            XCTAssertTrue(view.picture.contents as AnyObject === exact)
        }
        view.want(pool(at: 608), animates: true)
        XCTAssertNil(view.picture.contents, "nothing is cached: the flat page colour")
        try await settle(on: pool(at: 608))
        // Lower, but the row ends above the pool on screen: that one stays.
        view.want(pool(at: 640), poolLimit: 600, animates: true)
        XCTAssertEqual(view.shown, pool(at: 608))
        // The row ends below it: gone at once, not when the next is ready.
        view.want(pool(at: 704), poolLimit: 690, animates: true)
        XCTAssertNil(view.shown)
        XCTAssertNil(view.picture.contents, "a pool behind the row")
        XCTAssertNil(view.picture.animationKeys())
        // Several layouts in one frame, the last with no pool.
        view.want(pool(at: 736), animates: true)
        view.want(layout(.wall), animates: false)
        XCTAssertNil(view.picture.contents)
        try await settle(on: layout(.wall))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(view.shown, layout(.wall), "a layout already passed replaced it")
        // A bare wall may wait for any pool. This one comes after the pool's
        // turn, so it holds still.
        clock += 3 * 3 * WallBackdrop.liquidFrameInterval
        view.want(pool(at: 704), animates: true)
        XCTAssertEqual(view.shown, layout(.wall))
        try await settle(on: pool(at: 704))
        XCTAssertNil(view.picture.animationKeys(), "a pool shown after the turn moved")
    }

    // MARK: Resizing

    /// A continuous resize, an iPad window dragged across its whole range or a
    /// sheet's detent dragged from top to bottom, point by point, asks for one
    /// new layout per 32 pt it crosses, not one per point, and every layout
    /// still covers its size.
    func testAContinuousResizeComposesOncePerBrickCourse() {
        var widths = Swift.Set<Composer.Layout>()
        for w in stride(from: 320.0, through: 1376.0, by: 1.0) {
            let size = CGSize(width: w, height: 1032)
            let l = Composer.Layout(points: size, ground: .wallAndPool, darkening: 0)
            XCTAssertGreaterThanOrEqual(CGFloat(l.width) * 2, size.width)
            XCTAssertLessThan(CGFloat(l.width) * 2 - size.width, 32, "composed no more than a course too wide")
            widths.insert(l)
        }
        XCTAssertEqual(widths.count, 34, "1,057 widths, 320 to 1376 pt, are 34 layouts")
        var heights = Swift.Set<Composer.Layout>()
        for h in stride(from: 200.0, through: 874.0, by: 0.5) {
            heights.insert(Composer.Layout(points: CGSize(width: 402, height: h), ground: .wall, darkening: 0))
        }
        XCTAssertEqual(heights.count, 22, "1,349 detent heights, 200 to 874 pt, are 22 layouts")
    }

    /// A new size is never composed on the main thread: the view's
    /// synchronous read only looks, the composition runs on a detached task,
    /// and a size is composed once however often it is asked for.
    func testANewSizeIsComposedOnceAndOffTheMainThread() async throws {
        let calls = ComposeCalls()
        let blank = WallBackdropTexture(width: 1, height: 1, firstLevel: 0, levelCount: 1, texels: [0xFF00_0000])
        let cache = WallBackdropCache(
            compose: { layout, textures in
                calls.record(onMain: Thread.isMainThread)
                return Composer.compose(layout, textures: textures)
            },
            textures: { WallBackdropTexture.Textures(wall: blank, liquid: [blank, blank, blank]) })
        let l = layout(.wallAndPool)
        XCTAssertNil(cache.cached(l), "reading a size not yet composed must not compose it")
        XCTAssertEqual(calls.onMain, [])
        async let first = cache.frames(for: l)
        async let second = cache.frames(for: l)
        let (a, b) = await (first, second)
        XCTAssertEqual(a?.images.count, 3)
        XCTAssertEqual(b?.images.count, 3)
        XCTAssertEqual(calls.onMain, [false], "composed once, off the main thread")
        XCTAssertNotNil(cache.cached(l))
        _ = await cache.frames(for: l)
        XCTAssertEqual(calls.onMain, [false], "a composed size is not composed again")
    }

    private func blankCache() -> WallBackdropCache {
        let blank = WallBackdropTexture(width: 1, height: 1, firstLevel: 0, levelCount: 1, texels: [0xFF00_0000])
        return WallBackdropCache(textures: { WallBackdropTexture.Textures(wall: blank, liquid: [blank, blank, blank]) })
    }

    /// A fast shrinking drag: the size it stops at is composed first, then
    /// the sizes it passed on the way, whose views have already moved on
    /// (their tasks are cancelled), finish after it. More of them than the
    /// cache holds must neither reach the cache nor evict the size on
    /// screen, and each cancelled caller gets nothing to show.
    func testSizesADragHasPassedNeitherReachTheCacheNorEvictTheOneOnScreen() async {
        let cache = blankCache()
        let final = Composer.Layout(points: CGSize(width: 402, height: 400), ground: .wallAndPool, darkening: 0)
        let shown = await cache.frames(for: final)
        XCTAssertNotNil(shown)
        let passed = (1...(WallBackdropCache.capacity + 1)).map {
            Composer.Layout(points: CGSize(width: 402 + 32 * Double($0), height: 400), ground: .wallAndPool,
                            darkening: 0)
        }
        let late = passed.map { layout in
            let task = Task { await cache.frames(for: layout) }
            task.cancel()
            return task
        }
        for task in late {
            let frames = await task.value
            XCTAssertNil(frames, "a cancelled caller must not be handed frames to show")
        }
        XCTAssertNotNil(cache.cached(final), "the size on screen was evicted by sizes the drag had passed")
        for layout in passed {
            XCTAssertNil(cache.cached(layout), "a size whose every caller was cancelled reached the cache")
        }
    }

    /// The composer itself stops when its task is cancelled, rather than
    /// composing a size nobody waits for in full.
    func testACancelledCompositionStopsEarly() async throws {
        let textures = try XCTUnwrap(WallBackdropTexture.loadSet())
        let l = layout(.wallAndPool)
        let count = await Task.detached { () -> Int in
            withUnsafeCurrentTask { $0?.cancel() }
            return Composer.compose(l, textures: textures).count
        }.value
        XCTAssertEqual(count, 0)
    }

    /// A size not composed yet borrows the nearest cached size with the same
    /// ground and darkening, so a backdrop does not flash the flat page colour.
    func testANewSizeBorrowsTheNearestCachedSize() async {
        let cache = blankCache()
        func layout(_ w: Double, _ ground: WallBackdrop.Ground = .wallAndPool, _ d: Int = 0) -> Composer.Layout {
            Composer.Layout(points: CGSize(width: w, height: 400), ground: ground, darkening: d)
        }
        XCTAssertNil(cache.nearest(to: layout(402)), "an empty cache has nothing to lend")
        _ = await cache.frames(for: layout(300))
        _ = await cache.frames(for: layout(800))
        _ = await cache.frames(for: layout(420, .wall))
        _ = await cache.frames(for: layout(420, .wallAndPool, 2))
        let near = await cache.frames(for: layout(300))
        XCTAssertNotNil(near)
        XCTAssertEqual(cache.nearest(to: layout(402))?.images.first?.width, near?.images.first?.width,
                       "the nearest size with the same ground and darkening stands in")
    }

    private func size(_ width: Double, _ ground: WallBackdrop.Ground = .wallAndPool) -> Composer.Layout {
        Composer.Layout(points: CGSize(width: width, height: 400), ground: ground, darkening: 0)
    }

    /// A read keeps a size: reading size 1 makes it the most recently used,
    /// so a ninth size evicts size 2, the least recently used, and keeps 1.
    func testACacheReadMakesASizeTheMostRecentlyUsed() async {
        let cache = blankCache()
        let sizes = (0..<WallBackdropCache.capacity).map { size(320 + 32 * Double($0)) }
        for l in sizes { _ = await cache.frames(for: l) }
        XCTAssertNotNil(cache.cached(sizes[0]), "read size 1")
        _ = await cache.frames(for: size(320 + 32 * Double(WallBackdropCache.capacity)))
        XCTAssertNil(cache.cached(sizes[1]), "size 2, the least recently used, is evicted")
        XCTAssertNotNil(cache.cached(sizes[0]), "size 1, read last, is kept")
    }

    /// Two views ask for one size and one of them moves on: the other still
    /// gets its frames, they are cached, and the size is composed once.
    func testOneCancelledCallerDoesNotCancelAnotherCallersSize() async {
        let calls = ComposeCalls()
        let gate = DispatchSemaphore(value: 0)
        let blank = WallBackdropTexture(width: 1, height: 1, firstLevel: 0, levelCount: 1, texels: [0xFF00_0000])
        let cache = WallBackdropCache(
            compose: { layout, textures in
                calls.record(onMain: false)
                gate.wait()   // held until both callers wait on this one composition
                return Composer.compose(layout, textures: textures)
            },
            textures: { WallBackdropTexture.Textures(wall: blank, liquid: [blank, blank, blank]) })
        let l = size(402)
        let leaving = Task { await cache.frames(for: l) }
        let staying = Task { await cache.frames(for: l) }
        // Both callers run on the main actor up to their await before the
        // composition, held at the gate, can finish.
        for _ in 0..<100 where calls.onMain.isEmpty { await Task.yield() }
        for _ in 0..<10 { await Task.yield() }
        leaving.cancel()
        gate.signal()
        let left = await leaving.value
        let stayed = await staying.value
        XCTAssertNil(left, "the cancelled caller gets nothing to show")
        XCTAssertEqual(stayed?.images.count, 3, "the caller still waiting gets its frames")
        XCTAssertNotNil(cache.cached(l), "and they are cached")
        XCTAssertEqual(calls.onMain.count, 1, "the size is composed once")
    }

    /// Two cached sizes equally near a new one: the larger stands in, so it
    /// is cropped rather than stretched, whatever order they were cached in.
    func testNearestBreaksATieTowardTheLargerSize() async {
        for order in [[320.0, 512.0], [512.0, 320.0]] {
            let cache = blankCache()
            for w in order { _ = await cache.frames(for: size(w)) }
            // 402 pt is 208 texels; 320 and 512 pt are 160 and 256, 48 either side.
            XCTAssertEqual(cache.nearest(to: size(402))?.images.first?.width, 256,
                           "cached in the order \(order), the smaller stood in")
        }
    }

    /// The composer's per-row, per-column fast path lights every texel as the
    /// rules (`wallLevel`) say.
    func testComposedWallTexelsFollowTheLightRules() throws {
        let textures = try XCTUnwrap(WallBackdropTexture.loadSet())
        for (ground, darkening) in [(WallBackdrop.Ground.wallAndPool, 0), (.wall, 3)] {
            let l = Composer.Layout(points: CGSize(width: 951, height: 669), ground: ground, darkening: darkening)
            let image = try XCTUnwrap(Composer.compose(l, textures: textures).first)
            let texels = try XCTUnwrap(WallBackdropTexture.rgba(of: image))
            for y in 0..<l.horizon {
                for x in 0..<l.width {
                    let want = textures.wall.texel(x: x + Composer.wallOffsetX, y: y,
                                                   level: Composer.wallLevel(x: x, y: y, layout: l))
                    if texels[y * l.width + x] != want {
                        return XCTFail("texel (\(x), \(y)) of \(ground), \(darkening) steps darker, is not lit as the rules say")
                    }
                }
            }
        }
    }

    /// Level 9 at the lamp, darkening in whole courses (16 texels share one
    /// level at the lamp's column) to 21, never lighter than the lamp.
    func testWallDarkensInWholeCoursesFromTheLamp() {
        for ground in [WallBackdrop.Ground.wall, .wallAndPool] {
            let l = layout(ground)
            XCTAssertEqual(Composer.wallLevel(x: l.lampColumn, y: l.lampRow, layout: l), 9)
            var previousCourse: Int?
            for y in 0..<(l.horizon - 1) {
                let level = Composer.wallLevel(x: l.lampColumn, y: y, layout: l)
                XCTAssertTrue((9...21).contains(level), "row \(y) is at level \(level)")
                XCTAssertEqual(level, Composer.wallLevel(x: l.lampColumn, y: y - y % 16, layout: l),
                               "row \(y) is not lit as its course is")
                if y % 16 == 0, let previous = previousCourse, ground == .wall {
                    XCTAssertGreaterThanOrEqual(level, previous, "a course below is never lighter")
                }
                if y % 16 == 0 { previousCourse = level }
            }
            XCTAssertEqual(Composer.wallLevel(x: l.lampColumn, y: l.horizon - 1 - 16 * 6, layout: l), 21,
                           "far from the lamp the wall reaches 21")
        }
    }

    /// Away from the lamp's column the same course is darker, never lighter.
    func testWallDarkensSidewaysFromTheLamp() {
        let l = Composer.Layout(points: CGSize(width: 1032, height: 1376), ground: .wall, darkening: 0)
        let y = l.lampRow
        let levels = stride(from: l.lampColumn, to: l.width, by: 1).map {
            Composer.wallLevel(x: $0, y: y, layout: l)
        }
        XCTAssertEqual(levels.first, 9)
        XCTAssertEqual(levels, levels.sorted(), "the course darkens away from the lamp")
        XCTAssertGreaterThan(levels.last ?? 0, 9)
    }

    /// The caller darkens the whole wall by whole steps, and the pool not at all.
    func testDarkeningIsWholeStepsOnTheWallOnly() {
        let lit = layout(.wallAndPool), dark = layout(.wallAndPool, darkening: 3)
        for y in stride(from: 0, to: lit.horizon, by: 7) {
            for x in stride(from: 0, to: lit.width, by: 13) {
                XCTAssertEqual(Composer.wallLevel(x: x, y: y, layout: dark),
                               Composer.wallLevel(x: x, y: y, layout: lit) + 3)
            }
        }
        XCTAssertEqual(Composer.Layout(width: 10, height: 10, ground: .wall, darkening: 99).darkening,
                       Composer.maxDarkening, "darkening stops where the committed strips stop")
    }

    /// The pool's rows: one level each, 7 at the horizon, 0 at the bottom,
    /// never lighter further away.
    func testPoolIsOneLevelPerRowFromNearToFar() {
        let l = layout(.wallAndPool)
        let rows = (0..<(l.height - l.horizon)).map { Composer.poolRow($0).level }
        XCTAssertEqual(rows.first, 7)
        XCTAssertEqual(rows.last, 0)
        XCTAssertEqual(rows, rows.sorted(by: >))
    }

    /// Every level the composer can ask for is in the committed strips.
    func testEveryLevelDrawnIsInTheStrips() {
        var wall = Swift.Set<Int>()
        for d in 0...Composer.maxDarkening {
            for ground in [WallBackdrop.Ground.wall, .wallAndPool] {
                let l = Composer.Layout(points: CGSize(width: 1032, height: 1376), ground: ground, darkening: d)
                for y in 0..<l.horizon {
                    for x in stride(from: 0, to: l.width, by: 3) {
                        wall.insert(Composer.wallLevel(x: x, y: y, layout: l))
                    }
                }
            }
        }
        let wallStrip = WallBackdropTexture.wallFirstLevel..<(WallBackdropTexture.wallFirstLevel
                                                             + WallBackdropTexture.wallLevelCount)
        XCTAssertTrue(wall.allSatisfy(wallStrip.contains), "levels \(wall.sorted()) outside \(wallStrip)")
        let pool = Swift.Set((0..<700).map { Composer.poolRow($0).level })
        XCTAssertTrue(pool.isSubset(of: Swift.Set(0..<WallBackdropTexture.poolLevelCount)))
    }

    // MARK: The committed strips, as the app loads them

    /// The catalogue's strips load at the sizes the composer slices, and the
    /// composed frames are opaque images of the window's texels: one for a
    /// wall, three for a pool.
    func testStripsLoadAndComposeOneFramePerLiquidFrame() throws {
        let textures = try XCTUnwrap(WallBackdropTexture.loadSet(),
                                     "the Backdrop image sets are missing or not the size the composer slices")
        let wall = Composer.compose(layout(.wall), textures: textures)
        XCTAssertEqual(wall.count, 1)
        let pool = Composer.compose(layout(.wallAndPool), textures: textures)
        XCTAssertEqual(pool.count, 3)
        XCTAssertEqual(pool.first?.width, 208)
        XCTAssertEqual(pool.first?.height, 448)
        let frames = try pool.map { try XCTUnwrap(WallBackdropTexture.rgba(of: $0)) }
        let horizon = layout(.wallAndPool).horizon * 208
        XCTAssertEqual(frames[0][..<horizon], frames[1][..<horizon], "the wall is the same in every frame")
        XCTAssertNotEqual(frames[0][horizon...], frames[1][horizon...], "the liquid moves between frames")
        XCTAssertTrue(frames[0].allSatisfy { $0 >> 24 == 0xFF }, "every texel is opaque")   // RGBA in memory: alpha is the high byte
    }
}

/// Which threads the cache composed on, from whichever thread it ran on.
private final class ComposeCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Bool] = []

    func record(onMain: Bool) { lock.withLock { calls.append(onMain) } }
    var onMain: [Bool] { lock.withLock { calls } }
}
