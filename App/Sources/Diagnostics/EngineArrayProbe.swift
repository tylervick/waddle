import WoofEngine

/// A test's way to the engine's own `array_delete` (issue #597). The unit-test
/// bundle cannot import `WoofEngine` itself; it reaches the engine through the
/// app, so this is the one line of the app that names the seam. Nothing in
/// the app calls it.
enum EngineArrayProbe {
    /// The engine builds `0, 1, ..., count - 1`, deletes `span` elements
    /// starting at `index` with `M_ArrayDelete`, and reports what is left, in
    /// order. `nil` when the engine refused the arguments.
    static func survivors(ofCount count: Int, deletingAt index: Int, span: Int = 1) -> [Int]? {
        let text = String(cString: WoofIOS_DebugArrayDelete(Int32(count), Int32(index), Int32(span)))
        if text == "bad" { return nil }
        return text.split(separator: ",").map { Int($0)! }
    }
}
