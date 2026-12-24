import XCTest
@testable import Waddle

/// Issue #754: where the engine draws its corner minimap, against where the
/// overlay puts MAP by default.
///
/// The two are placed in different units. The minimap is an element of the
/// engine's status bar data (`Engine/woof/base/all-all/sbardef.json` and
/// `sbhuddef.json`), in the picture's 320 x 200 units; MAP is placed by
/// `TouchOverlayLayout` in window points. Nothing in either says where the
/// other is, so this suite computes both for each window the picture fills
/// from the top and holds them apart. As upstream ships it (`"x": 2`) the
/// minimap lands on MAP on every one of them.
///
/// The figures are read from the JSON in the checkout, which is what
/// `woof.pk3` is built from (`Scripts/check-engine-fresh.sh` refuses a
/// stale one).
final class MinimapPlacementTests: XCTestCase {
    /// One `minimap` element: its top-left in the picture's units, measured
    /// from the edge its list is anchored to, and its size.
    struct Element: Equatable {
        var x: CGFloat
        var y: CGFloat
        var width: CGFloat
        var height: CGFloat
    }

    private static let dataDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Engine/woof/base/all-all", isDirectory: true)

    /// Every `minimap` element in `file`, with its place measured from the
    /// picture's top: a status bar's elements are placed from the bar's own
    /// top, which is the picture's height less the bar's (a 32-unit bar
    /// starts at 168, a full-screen one at 0), and a list places its
    /// children from its own origin.
    private func elements(in file: String) throws -> [Element] {
        let data = try Data(contentsOf: Self.dataDirectory.appendingPathComponent(file))
        var found: [Element] = []
        func number(_ body: [String: Any], _ name: String) -> CGFloat {
            CGFloat((body[name] as? NSNumber)?.doubleValue ?? 0)
        }
        func walk(_ value: Any, originY: CGFloat) {
            if let array = value as? [Any] {
                array.forEach { walk($0, originY: originY) }
            } else if let object = value as? [String: Any] {
                // A status bar: the one kind of object with this key.
                let top = object["fullscreenrender"] != nil ? 200 - number(object, "height") : originY
                for (key, child) in object {
                    guard let body = child as? [String: Any] else {
                        walk(child, originY: top)
                        continue
                    }
                    if key == "minimap" {
                        found.append(Element(x: number(body, "x"), y: top + number(body, "y"),
                                             width: number(body, "width"), height: number(body, "height")))
                    }
                    walk(child, originY: key == "list" ? top + number(body, "y") : top)
                }
            }
        }
        walk(try JSONSerialization.jsonObject(with: data), originY: 0)
        return found
    }

    /// Where the engine draws `element` in a window, in points.
    ///
    /// The picture is 200 units tall and, with aspect correction, 240 of the
    /// same units would make it square-pixelled: a unit is `height / 240`
    /// across and `height / 200` down. Elements anchored to the left are
    /// moved out from the middle 4:3 by the engine's wide shift, which with
    /// its default 16:9 anchoring stops at a 16:9 frame (`i_video.c`,
    /// `st_wide_shift`) and snaps to the picture's edge when within a tenth.
    /// Checked against simulator screenshots of 2026-12-24: 229.9 pt computed
    /// and 230 measured on a 956 x 440 window, 113.6 and 114 on a 4:3 picture
    /// 466 pt wide.
    static func frame(of element: Element, inPicture picture: CGRect) -> CGRect {
        let unitX = picture.height / 240
        let unitY = picture.height / 200
        let margin = (picture.width - picture.height * 4 / 3) / 2
        var shift = min(margin, (picture.height * 16 / 9 - picture.height * 4 / 3) / 2)
        if shift > 0.9 * margin { shift = margin }
        return CGRect(x: picture.minX + margin - shift + element.x * unitX,
                      y: picture.minY + element.y * unitY,
                      width: element.width * unitX, height: element.height * unitY)
    }

    private struct Window {
        var name: String
        var size: CGSize
        var insets: UIEdgeInsets
    }

    /// Windows the picture fills from the top-left, which is where MAP and
    /// the minimap can meet. Upright, and standing half open, the picture is
    /// below or above the row MAP stands in.
    ///
    /// The 956 x 440 row's insets were checked against MAP in
    /// `docs/app-store/screenshots/iphone-6.9/05-ingame.png` (x 77 to 123).
    /// The closed Duo on its side is the tightest: the system keeps its
    /// 84 pt status column on the leading edge there
    /// (`docs/learnings/iphone-duo-simulator-traps.md`), which pushes MAP
    /// that far in. That row is from the learning, not from a capture.
    private static let wideWindows: [Window] = [
        Window(name: "6.9-inch iPhone on its side", size: CGSize(width: 956, height: 440),
               insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        Window(name: "iPhone 18 Pro on its side", size: CGSize(width: 874, height: 402),
               insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        Window(name: "13-inch iPad on its side", size: CGSize(width: 1376, height: 1032),
               insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        Window(name: "11-inch iPad on its side", size: CGSize(width: 1210, height: 834),
               insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        Window(name: "open iPhone Duo, wide", size: CGSize(width: 951, height: 669),
               insets: UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84)),
        Window(name: "closed iPhone Duo on its side", size: CGSize(width: 678, height: 466),
               insets: UIEdgeInsets(top: 0, left: 84, bottom: 20, right: 0)),
    ]

    /// The gap kept between MAP's disc and the minimap.
    private static let clearance: CGFloat = 8
    /// How far in from the window's left edge clears a phone's rounded
    /// corner at the minimap's height.
    private static let cornerClearance: CGFloat = 55

    private func shippedElement() throws -> Element {
        let bar = try elements(in: "sbardef.json")
        let hud = try elements(in: "sbhuddef.json")
        XCTAssertEqual(bar.count, 4, "sbardef.json has four layouts, each with a minimap")
        XCTAssertEqual(hud.count, 1, "sbhuddef.json has one")
        let all = bar + hud
        let first = try XCTUnwrap(all.first)
        XCTAssertTrue(all.allSatisfy { $0 == first }, "the layouts place the minimap differently: \(all)")
        return first
    }

    private func frames(_ element: Element, in window: Window) -> (map: CGRect, minimap: CGRect) {
        let bounds = CGRect(origin: .zero, size: window.size)
        let picture = TouchOverlayLayout.predictedPictureRect(in: bounds)
        let layout = TouchOverlayLayout(bounds: bounds, safeAreaInsets: window.insets, hudReserve: 0,
                                        pictureRect: picture)
        return (layout.frame(for: .automap), Self.frame(of: element, inPicture: picture))
    }

    /// The model above, against the two captures it was checked with.
    func testTheModelMatchesTheCaptures() {
        let element = Element(x: 78, y: 9, width: 72, height: 60)
        let wide = Self.frame(of: element, inPicture: CGRect(x: 0, y: 0, width: 956, height: 440))
        XCTAssertEqual(wide.minX, 230, accuracy: 1)
        XCTAssertEqual(wide.minY, 20, accuracy: 1)
        XCTAssertEqual(wide.width, 132, accuracy: 1)
        let upright = Self.frame(of: element, inPicture: CGRect(x: 0, y: 164.25, width: 466, height: 349.5))
        XCTAssertEqual(upright.minX, 114, accuracy: 1)
        XCTAssertEqual(upright.minY - 164.25, 15.7, accuracy: 1)
    }

    func testTheMinimapIsClearOfMAPInEveryWideWindow() throws {
        let element = try shippedElement()
        for window in Self.wideWindows {
            let (map, minimap) = frames(element, in: window)
            let keptClear = map.insetBy(dx: -Self.clearance, dy: -Self.clearance)
            XCTAssertFalse(keptClear.intersects(minimap),
                           "\(window.name): the minimap \(minimap) is within \(Self.clearance) pt of MAP \(map)")
        }
    }

    func testTheMinimapIsClearOfTheRoundedCorner() throws {
        let element = try shippedElement()
        for window in Self.wideWindows {
            let minimap = frames(element, in: window).minimap
            XCTAssertGreaterThanOrEqual(minimap.minX, Self.cornerClearance, "\(window.name): \(minimap)")
            XCTAssertLessThanOrEqual(minimap.maxX, window.size.width / 2,
                                     "\(window.name): the minimap reaches the middle of the view: \(minimap)")
        }
    }

    /// The suite must be able to fail: upstream's own placement, 2 units in,
    /// lands on MAP in each of these windows.
    func testUpstreamsPlacementLandsOnMAP() throws {
        var upstream = try shippedElement()
        upstream.x = 2
        for window in Self.wideWindows {
            let (map, minimap) = frames(upstream, in: window)
            XCTAssertTrue(map.insetBy(dx: -Self.clearance, dy: -Self.clearance).intersects(minimap),
                          "\(window.name): expected upstream's placement to land on MAP")
        }
    }
}
