#if DEBUG
import UIKit
import WoofEngine

/// The probe behind a-capture-on-the-screenshot-notification-gets-the-game-frame.md
/// (issue 687). Not part of the app: to run it, copy it into App/Sources, call
/// `CaptureProbe.shared.start(window: window)` at the end of
/// `OverlayPresenter.tryInstall`, regenerate the project and launch with
/// WADDLE_PROBE_CAPTURE=1. Results land in Documents/capture-probe/.
@MainActor
final class CaptureProbe: NSObject {
    static let shared = CaptureProbe()
    private var link: CADisplayLink?
    private let label = UILabel()
    private var ticks = 0
    private weak var window: UIWindow?
    private var token: NSObjectProtocol?
    private var shots = 0
    private var dir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("capture-probe", isDirectory: true)
    }

    func start(window: UIWindow) {
        guard ProcessInfo.processInfo.environment["WADDLE_PROBE_CAPTURE"] != nil, link == nil else { return }
        self.window = window
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        label.font = .monospacedSystemFont(ofSize: 22, weight: .bold)
        label.textColor = .yellow
        label.backgroundColor = .black
        label.frame = CGRect(x: 120, y: 60, width: 420, height: 30)
        window.addSubview(label)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        token = NotificationCenter.default.addObserver(
            forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { CaptureProbe.shared.capture(tag: "notif") }
        }
        log("start window=\(window.bounds.size) class=\(type(of: window)) layer=\(type(of: window.rootViewController?.view.layer ?? window.layer)) main=\(Thread.isMainThread)")
        for delay in [6.0, 12.0] {
            let t = Timer(timeInterval: delay, repeats: false) { _ in
                MainActor.assumeIsolated { CaptureProbe.shared.capture(tag: "timer") }
            }
            RunLoop.main.add(t, forMode: .common)
        }
    }

    @objc private func tick() {
        ticks += 1
        label.text = "t=\(ticks) \(lt())"
    }

    private func lt() -> String {
        let s = String(cString: WoofIOS_DebugGameState())
        return s.split(separator: " ").last.map(String.init) ?? "?"
    }

    private func log(_ line: String) {
        let url = dir.appendingPathComponent("results.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
        NSLog("CAPTUREPROBE %@", line)
    }

    private func capture(tag: String) {
        guard let window else { return }
        shots += 1
        let t0 = ticks, lt0 = lt(), c0 = CACurrentMediaTime()
        log("\(tag)#\(shots) begin t=\(t0) \(lt0) gs=\(String(cString: WoofIOS_DebugGameState())) main=\(Thread.isMainThread) mode=\(RunLoop.current.currentMode?.rawValue ?? "nil")")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let modes: [(String, (UIGraphicsImageRendererContext) -> Bool)] = [
            ("dh-noupdate", { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }),
            ("dh-update", { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }),
            ("layer-render", { ctx in window.layer.render(in: ctx.cgContext); return true }),
        ]
        do {
            let a = CACurrentMediaTime()
            let native = UIGraphicsImageRenderer(bounds: window.bounds)
            let image = native.image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
            let drawMs = (CACurrentMediaTime() - a) * 1000
            let b = CACurrentMediaTime()
            let data = image.pngData()
            let pngMs = (CACurrentMediaTime() - b) * 1000
            try? data?.write(to: dir.appendingPathComponent("\(tag)\(shots)-native.png"))
            log("  native-noupdate draw_ms=\(String(format: "%.1f", drawMs)) png_ms=\(String(format: "%.1f", pngMs)) px=\(image.cgImage?.width ?? 0)x\(image.cgImage?.height ?? 0) bytes=\(data?.count ?? 0) t_after=\(ticks)")
        }
        for (name, draw) in modes {
            var ok = false
            let a = CACurrentMediaTime()
            let image = renderer.image { ok = draw($0) }
            let ms = (CACurrentMediaTime() - a) * 1000
            let file = "\(tag)\(shots)-\(name).png"
            try? image.pngData()?.write(to: dir.appendingPathComponent(file))
            log("  \(name) ok=\(ok) ms=\(String(format: "%.1f", ms)) \(stats(image)) file=\(file) t_after=\(ticks) \(lt())")
        }
        log("\(tag)#\(shots) end t=\(ticks) \(lt()) total_ms=\(String(format: "%.1f", (CACurrentMediaTime() - c0) * 1000))")
    }

    /// Mean brightness and share of non-black pixels in the middle half of
    /// the image, where the game picture is and no button or label is.
    private func stats(_ image: UIImage) -> String {
        guard let cg = image.cgImage else { return "noimage" }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return "noctx" }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0, lit = 0, n = 0
        var seen = Set<UInt32>()
        for y in stride(from: h / 4, to: h * 3 / 4, by: 2) {
            for x in stride(from: w / 4, to: w * 3 / 4, by: 2) {
                let i = (y * w + x) * 4
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                sum += (r + g + b) / 3
                if max(r, g, b) > 16 { lit += 1 }
                n += 1
                if seen.count < 5000 { seen.insert(UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)) }
            }
        }
        return "size=\(w)x\(h) centre_mean=\(n > 0 ? sum / n : -1) centre_lit=\(n > 0 ? lit * 100 / n : -1)% colours=\(seen.count)"
    }
}
#endif
