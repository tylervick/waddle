import SwiftUI
import XCTest
@testable import Waddle

/// The menus' backdrop (#707): the liquid's clock, the light levels it draws
/// at, and the committed strips agreeing with what the composer slices.
@MainActor
final class WallBackdropTests: XCTestCase {

    private typealias Composer = WallBackdropComposer

    // MARK: Reduce Motion

    /// With Reduce Motion on the pool shows NUKAGE1 and never changes: the
    /// same frame at every moment across many of the engine's flat periods,
    /// and a schedule that asks for no redraw after the first.
    func testReduceMotionShowsNukage1AndNeverChanges() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for tic in 0..<(8 * 3 * 4) {
            let date = start.addingTimeInterval(Double(tic) / 35)
            XCTAssertEqual(WallBackdrop.liquidFrame(at: date, reduceMotion: true), 0,
                           "tic \(tic): Reduce Motion must hold NUKAGE1")
        }
        XCTAssertFalse(WallBackdrop.liquidAnimates(ground: .wallAndPool, reduceMotion: true))
        let entries = Array(WallBackdrop.LiquidSchedule(animates: false)
            .entries(from: start, mode: .normal).prefix(5))
        XCTAssertEqual(entries, [start], "a still pool schedules one draw and no more")
    }

    /// Without it, the pool shows NUKAGE1, 2 and 3 in turn, each for 8 tics
    /// of 1/35 s, as the engine animates a flat.
    func testLiquidCyclesAtTheEnginesFlatRate() {
        XCTAssertEqual(WallBackdrop.liquidFrameInterval, 8.0 / 35.0, accuracy: 1e-12)
        let period = WallBackdrop.liquidFrameInterval
        let start = Date(timeIntervalSinceReferenceDate: (800_000_000 / period).rounded(.down) * period + period / 2)
        let frames = (0..<6).map {
            WallBackdrop.liquidFrame(at: start.addingTimeInterval(Double($0) * period), reduceMotion: false)
        }
        XCTAssertEqual(Set(frames), [0, 1, 2])
        for (a, b) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(b, (a + 1) % 3, "each frame follows the last: \(frames)")
        }
        XCTAssertTrue(WallBackdrop.liquidAnimates(ground: .wallAndPool, reduceMotion: false))
        XCTAssertFalse(WallBackdrop.liquidAnimates(ground: .wall, reduceMotion: false),
                       "a wall with no pool never redraws")
        let entries = Array(WallBackdrop.LiquidSchedule(animates: true)
            .entries(from: start, mode: .normal).prefix(3))
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[2].timeIntervalSince(entries[1]), period, accuracy: 1e-6)
    }

    // MARK: Light levels

    private func layout(_ ground: WallBackdrop.Ground, darkening: Int = 0) -> Composer.Layout {
        Composer.Layout(points: CGSize(width: 402, height: 874), ground: ground, darkening: darkening)
    }

    /// 2 pt per texel, rounded up to cover the window.
    func testLayoutIsTwoPointsPerTexel() {
        let l = Composer.Layout(points: CGSize(width: 402, height: 875), ground: .wall, darkening: 0)
        XCTAssertEqual(l.width, 201)
        XCTAssertEqual(l.height, 438)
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
        XCTAssertEqual(pool.first?.width, 201)
        XCTAssertEqual(pool.first?.height, 437)
        let frames = try pool.map { try XCTUnwrap(WallBackdropTexture.rgba(of: $0)) }
        let horizon = layout(.wallAndPool).horizon * 201
        XCTAssertEqual(frames[0][..<horizon], frames[1][..<horizon], "the wall is the same in every frame")
        XCTAssertNotEqual(frames[0][horizon...], frames[1][horizon...], "the liquid moves between frames")
        XCTAssertTrue(frames[0].allSatisfy { $0 >> 24 == 0xFF }, "every texel is opaque")   // RGBA in memory: alpha is the high byte
    }
}
