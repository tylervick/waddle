import XCTest
@testable import Waddle

/// The profiling seam (issue #246) turns three launch environment variables
/// into engine arguments. `Scripts/profile-session.sh` records the workload
/// it asked for next to every trace, so a request the app reads differently,
/// or half-honours, would attach a number to the wrong conditions.
final class ProfileHarnessTests: XCTestCase {
    func testNoVariablesIsNoRequest() {
        XCTAssertNil(ProfileHarness.request(environment: [:]))
    }

    func testGameAndDemoDefaultToRealTimePlayback() {
        let request = ProfileHarness.request(environment: [
            "WADDLE_PROFILE_GAME": "Freedoom Phase 2",
            "WADDLE_PROFILE_DEMO": "demo1",
        ])
        XCTAssertEqual(request, ProfileHarness.Request(
            gameName: "Freedoom Phase 2",
            engineArguments: ["-playdemo", "demo1", "-nogui"]))
    }

    func testTimedemoModeIsHonoured() {
        let request = ProfileHarness.request(environment: [
            "WADDLE_PROFILE_GAME": "Freedoom Phase 1",
            "WADDLE_PROFILE_DEMO": "DEMO3",
            "WADDLE_PROFILE_MODE": "timedemo",
        ])
        XCTAssertEqual(request?.engineArguments, ["-timedemo", "DEMO3", "-nogui"])
    }

    func testEitherRequiredVariableMissingIsNoRequest() {
        XCTAssertNil(ProfileHarness.request(environment: ["WADDLE_PROFILE_GAME": "Freedoom Phase 2"]))
        XCTAssertNil(ProfileHarness.request(environment: ["WADDLE_PROFILE_DEMO": "demo1"]))
    }

    /// An unknown mode must not fall back to the default: the script would
    /// record one workload while the app played another.
    func testUnknownModeIsNoRequest() {
        XCTAssertNil(ProfileHarness.request(environment: [
            "WADDLE_PROFILE_GAME": "Freedoom Phase 2",
            "WADDLE_PROFILE_DEMO": "demo1",
            "WADDLE_PROFILE_MODE": "fastdemo",
        ]))
    }

    /// The demo value reaches the engine's argv, so only a lump name passes:
    /// not a second flag, not a path, not more than eight characters.
    func testDemoMustBeALumpName() {
        for demo in ["", "-warp", "demo 1", "../x.lmp", "demo12345"] {
            XCTAssertNil(ProfileHarness.request(environment: [
                "WADDLE_PROFILE_GAME": "Freedoom Phase 2",
                "WADDLE_PROFILE_DEMO": demo,
            ]), "accepted \(demo.debugDescription)")
        }
    }

    /// The session report (issue #612): what Scripts/profile-summary.py
    /// reads. A counter the engine reports as -1 never happened, and must
    /// read as null rather than as a time of -1 ns.
    func testReportCarriesTheCountersAndNullsWhatNeverHappened() throws {
        let counters = ProfileHarness.Counters(
            synthNs: 1_500_000_000, framesRendered: 4096 * 900, audioNs: 83_591_836_734,
            sampleRate: 44_100, buffersRendered: 900,
            worstBufferNs: 9_000_000, worstPrefillBufferNs: 31_000_000, underruns: 2, soundFontLoadNs: -1, soundFontLoads: 0,
            runToFirstLevelFrameNs: 2_250_000_000)
        let start = ProfileHarness.SessionStart(
            availableMemory: 3_000_000_000,
            footprint: ProfileHarness.Footprint(current: 80, peak: 90))
        let body = ProfileHarness.report(
            runID: "20261208T000000Z-1", exitCode: 0, counters: counters,
            musicState: "dev=SONiVOX EAS Wavetable", start: start,
            end: ProfileHarness.Footprint(current: 100, peak: 200))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONSerialization.data(withJSONObject: body)) as? [String: Any])
        XCTAssertEqual(json["run"] as? String, "20261208T000000Z-1")
        XCTAssertEqual(json["exit_code"] as? Int, 0)
        XCTAssertEqual(json["music_state"] as? String, "dev=SONiVOX EAS Wavetable")
        XCTAssertEqual(json["run_to_first_level_frame_ns"] as? Int, 2_250_000_000)
        let music = try XCTUnwrap(json["music"] as? [String: Any])
        XCTAssertEqual(music["synth_ns"] as? Int, 1_500_000_000)
        XCTAssertEqual(music["frames_rendered"] as? Int, 4096 * 900)
        XCTAssertEqual(music["audio_ns"] as? Int, 83_591_836_734)
        XCTAssertEqual(music["sample_rate"] as? Int, 44_100)
        XCTAssertEqual(music["buffers_rendered"] as? Int, 900)
        XCTAssertEqual(music["worst_buffer_ns"] as? Int, 9_000_000)
        XCTAssertEqual(music["worst_prefill_buffer_ns"] as? Int, 31_000_000)
        XCTAssertEqual(music["underruns"] as? Int, 2)
        XCTAssertTrue(music["soundfont_load_ns"] is NSNull)
        XCTAssertEqual(music["soundfont_loads"] as? Int, 0)
        let memory = try XCTUnwrap(json["memory"] as? [String: Any])
        XCTAssertEqual(memory["os_proc_available_memory_at_session_start"] as? Int, 3_000_000_000)
        XCTAssertEqual(memory["phys_footprint_at_session_start"] as? Int, 80)
        XCTAssertEqual(memory["phys_footprint_at_session_end"] as? Int, 100)
        XCTAssertEqual(memory["peak_phys_footprint"] as? Int, 200)
    }

    /// Run with nothing: no first level frame, no run label, no footprint.
    func testReportOfASessionThatNeverReachedALevel() throws {
        let counters = ProfileHarness.Counters(soundFontLoadNs: 87_000_000, soundFontLoads: 1)
        let body = ProfileHarness.report(
            runID: nil, exitCode: -1, counters: counters, musicState: "",
            start: ProfileHarness.SessionStart(availableMemory: 0, footprint: nil), end: nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONSerialization.data(withJSONObject: body)) as? [String: Any])
        XCTAssertTrue(json["run"] is NSNull)
        XCTAssertTrue(json["run_to_first_level_frame_ns"] is NSNull)
        XCTAssertEqual((json["music"] as? [String: Any])?["soundfont_load_ns"] as? Int, 87_000_000)
        let memory = try XCTUnwrap(json["memory"] as? [String: Any])
        XCTAssertTrue(memory["peak_phys_footprint"] is NSNull)
        XCTAssertTrue(memory["phys_footprint_at_session_start"] is NSNull)
    }
}
