import Foundation
import WoofEngine
import os

#if DEBUG || WADDLE_PROFILE_HARNESS
/// Profiling seam (issue #246): lets `Scripts/profile-session.sh` launch
/// straight into an engine session playing a demo lump, with nobody touching
/// the phone, so a frame-time trace is of the same workload every run.
///
/// Sessions otherwise start only from a tap (`ShelfView.play`), and every
/// other argument seam is `#if DEBUG` (see `EngineSession.play`), which is
/// the wrong binary to profile. So this one is also compiled in under
/// `WADDLE_PROFILE_HARNESS`, a compilation condition only that script passes,
/// on a Release build it never archives. A shipping build defines neither
/// symbol and carries none of this; `Scripts/test-profile-session.sh` refuses
/// a tree where anything else sets the flag.
///
/// Three launch environment variables, the first two required:
/// - `WADDLE_PROFILE_GAME`: the shelf title to start ("Freedoom Phase 2").
/// - `WADDLE_PROFILE_DEMO`: the demo lump to play ("demo1").
/// - `WADDLE_PROFILE_MODE`: `playdemo` (default; real time, so the 35 Hz tic
///   and the uncapped renderer run as they do for a player) or `timedemo`
///   (one tic per frame, as fast as the device goes).
enum ProfileHarness {
    struct Request: Equatable {
        let gameName: String
        let engineArguments: [String]
    }

    /// The request the launch environment asks for, or nil. Anything
    /// malformed is nil rather than a guess: a profile of the wrong workload
    /// is worse than a launcher that visibly did nothing.
    ///
    /// Requires a nonempty `WADDLE_PROFILE_GAME` and a `WADDLE_PROFILE_DEMO`
    /// of 1–8 ASCII letters, digits, or underscores. `WADDLE_PROFILE_MODE`
    /// defaults to `playdemo` only when absent; otherwise it must be
    /// `playdemo` or `timedemo`. Preserves the game and demo names and includes
    /// `-nogui` in the returned arguments to suppress engine message boxes.
    /// Does not check whether the named game or demo exists.
    static func request(environment: [String: String]) -> Request? {
        guard let game = environment["WADDLE_PROFILE_GAME"], !game.isEmpty,
              let demo = environment["WADDLE_PROFILE_DEMO"], isLumpName(demo)
        else { return nil }
        let mode = environment["WADDLE_PROFILE_MODE"] ?? "playdemo"
        guard mode == "playdemo" || mode == "timedemo" else { return nil }
        // -nogui: -timedemo ends in I_MessageBox, which would wait for a tap.
        return Request(gameName: game, engineArguments: ["-\(mode)", demo, "-nogui"])
    }

    /// A WAD lump name: 1-8 ASCII letters, digits or underscores. Keeps the
    /// seam from being a way to hand the engine an arbitrary argument.
    private static func isLumpName(_ name: String) -> Bool {
        (1...8).contains(name.utf8.count) && name.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A)
                || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x5F
        }
    }

    /// True once this launch has started its one profiled session.
    @MainActor static var started = false

    /// True once this launch's scan of `Documents/` for loose files has
    /// finished (`WaddleApp.runAdoption`). The profiled session starts after
    /// it, never beside it: the app bundles no game (#505), so
    /// `Scripts/profile-session.sh` puts its Freedoom IWAD in `Documents/`,
    /// and the scan is what turns that file into the game to start. A scan
    /// still hashing 28 MB under the first frames would also be in the trace.
    @MainActor static var adoptionFinished = false

    /// Posted when `adoptionFinished` becomes true.
    static let adoptionDidFinish = Notification.Name("profileHarnessAdoptionDidFinish")

    // MARK: - Session report (issue #612)

    /// Where the profiled session's report is written, for
    /// `Scripts/profile-session.sh` to copy beside the run's trace. Caches,
    /// not `Documents/`: that is the Files app's view and the adoption scan's.
    static var reportURL: URL {
        URL.cachesDirectory.appendingPathComponent("profile-session.json")
    }

    /// The launch environment variable naming this run. The script checks the
    /// report it copies carries the run it launched, so a report left behind
    /// by an earlier launch is never read as this one's.
    static let runVariable = "WADDLE_PROFILE_RUN"

    /// The process's memory as the kernel's ledger counts it: the
    /// footprint Jetsam judges, now and at its peak over the process's life.
    struct Footprint: Equatable {
        let current: UInt64
        let peak: UInt64

        static func now() -> Footprint? {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            return Footprint(current: info.phys_footprint,
                             peak: UInt64(max(0, info.ledger_phys_footprint_peak)))
        }
    }

    /// What is read just before `WoofIOS_Run`.
    struct SessionStart {
        let availableMemory: UInt64
        let footprint: Footprint?

        static func now() -> SessionStart {
            SessionStart(availableMemory: UInt64(os_proc_available_memory()),
                         footprint: Footprint.now())
        }
    }

    /// The engine's cost counters for one session (`WoofIOS_SessionCounters`;
    /// times in nanoseconds, -1 for what never happened).
    struct Counters: Equatable {
        var synthNs: UInt64 = 0
        var framesRendered: UInt64 = 0
        var audioNs: UInt64 = 0
        var sampleRate: Int32 = 0
        var buffersRendered: UInt64 = 0
        var worstBufferNs: UInt64 = 0
        var worstPrefillBufferNs: UInt64 = 0
        var underruns: UInt64 = 0
        var soundFontLoadNs: Int64 = -1
        var soundFontLoads: Int32 = 0
        var runToFirstLevelFrameNs: Int64 = -1

        static func ofLastSession() -> Counters {
            var c = WoofIOS_SessionCounters()
            WoofIOS_GetSessionCounters(&c)
            return Counters(synthNs: c.synth_ns, framesRendered: c.frames_rendered,
                            audioNs: c.audio_ns, sampleRate: c.sample_rate,
                            buffersRendered: c.buffers_rendered, worstBufferNs: c.worst_buffer_ns,
                            worstPrefillBufferNs: c.worst_prefill_buffer_ns,
                            underruns: c.underruns, soundFontLoadNs: c.soundfont_load_ns,
                            soundFontLoads: c.soundfont_loads,
                            runToFirstLevelFrameNs: c.run_to_first_level_frame_ns)
        }
    }

    /// The report for one profiled session: the engine's cost counters
    /// (`WoofIOS_GetSessionCounters`), what played (`WoofIOS_DebugMusicState`)
    /// and memory at the session's start and end. A counter the engine
    /// reports as -1 (never happened) is null. `os_proc_available_memory` is
    /// 0 on a simulator, which has no per-app limit.
    static func report(runID: String?, exitCode: Int32, counters: Counters,
                       musicState: String, start: SessionStart, end: Footprint?) -> [String: Any] {
        func optional(_ value: Int64) -> Any { value < 0 ? NSNull() : NSNumber(value: value) }
        func footprint(_ value: Footprint?, _ key: KeyPath<Footprint, UInt64>) -> Any {
            value.map { NSNumber(value: $0[keyPath: key]) } ?? NSNull()
        }
        return [
            "run": runID.map { $0 as Any } ?? NSNull(),
            "exit_code": NSNumber(value: exitCode),
            "music_state": musicState,
            "music": [
                "synth_ns": NSNumber(value: counters.synthNs),
                "frames_rendered": NSNumber(value: counters.framesRendered),
                "audio_ns": NSNumber(value: counters.audioNs),
                "sample_rate": NSNumber(value: counters.sampleRate),
                "buffers_rendered": NSNumber(value: counters.buffersRendered),
                // Steady state (refills while the song plays): what B2 reads.
                "worst_buffer_ns": NSNumber(value: counters.worstBufferNs),
                // The fills at each song's start, before the source plays.
                "worst_prefill_buffer_ns": NSNumber(value: counters.worstPrefillBufferNs),
                "underruns": NSNumber(value: counters.underruns),
                "soundfont_load_ns": optional(counters.soundFontLoadNs),
                "soundfont_loads": NSNumber(value: counters.soundFontLoads),
            ] as [String: Any],
            "run_to_first_level_frame_ns": optional(counters.runToFirstLevelFrameNs),
            "memory": [
                "os_proc_available_memory_at_session_start": NSNumber(value: start.availableMemory),
                "phys_footprint_at_session_start": footprint(start.footprint, \.current),
                "phys_footprint_at_session_end": footprint(end, \.current),
                // The kernel keeps one peak per process: it covers launch
                // too, which comes in below the session's own.
                "peak_phys_footprint": footprint(end, \.peak),
            ] as [String: Any],
        ]
    }

    /// Writes the report of the session that just ended to `reportURL`.
    /// Best effort: a report that cannot be written leaves the script to
    /// record the run as having none, which it says.
    static func writeReport(start: SessionStart, exitCode: Int32) {
        let body = report(runID: ProcessInfo.processInfo.environment[runVariable],
                          exitCode: exitCode, counters: .ofLastSession(),
                          musicState: String(cString: WoofIOS_DebugMusicState()),
                          start: start, end: Footprint.now())
        guard let data = try? JSONSerialization.data(
            withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(
            at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: reportURL, options: .atomic)
    }
}
#endif
