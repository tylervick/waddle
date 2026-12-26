import { vi } from "vitest";
import type { Destination, ForwardedReport } from "../src/destination";
import type { Dependencies } from "../src/receiver";
import { senderKey } from "../src/sender-key";

export const URL_ = "https://reports.example/v1/crash-report";
export const NOW = new Date("2026-12-24T12:34:56.789Z");

/** A report as `CrashReportText` writes one (the app's test fixture). */
export const REPORT = [
	"Waddle crash report",
	"App: 1.8 (392)",
	"iOS: iPhone OS 27.1 (24B83)",
	"Device: iPhone19,4",
	"Exception type: 1",
	"Exception code: 0",
	"Signal: 11",
	"Termination reason: Namespace SIGNAL, Code 11 Segmentation fault: 11",
	"Objective-C exception class: NSRangeException",
	"Period: 2026-12-22 00:00:00 to 2026-12-22 23:59:00",
	"Crashed thread (2 frames):",
	"libsystem_kernel.dylib 0x85b8 9B1E5C2D-7A3F-3E4B-8C6D-0A1B2C3D4E5F",
	"Waddle 0x1a2d3c 5A8C3E1B-9D2F-4C6A-B7E0-1F2A3B4C5D6E",
].join("\n");

export function valid(): { schema: unknown; name: unknown; note: unknown; report: unknown } {
	return { schema: 1, name: "Ada", note: "It closed when I opened the map.", report: REPORT };
}

export function post(body: unknown, init: { headers?: Record<string, string>; raw?: BodyInit } = {}): Request {
	return new Request(URL_, {
		method: "POST",
		headers: { "Content-Type": "application/json", ...init.headers },
		body: init.raw ?? (typeof body === "string" ? body : JSON.stringify(body)),
	});
}

export interface Harness {
	deps: Dependencies;
	/** Every report the destination was handed, in order. */
	forwarded: ForwardedReport[];
	/** How many daily slots were taken. */
	slots: () => number;
}

/** The receiver's dependencies, stubbed: a destination that records and
 * accepts, a per-address limiter with the deployed numbers (5 a minute, keyed
 * as index.ts keys it), and a daily counter of 200. */
export function harness(overrides: Partial<Dependencies> = {}): Harness {
	const forwarded: ForwardedReport[] = [];
	const perAddress = new Map<string, number>();
	const perDay = new Map<string, number>();
	const destination: Destination = {
		deliver: async (report) => {
			forwarded.push(report);
			return true;
		},
	};
	const deps: Dependencies = {
		allowSender: async (request) => {
			const key = senderKey(request.headers.get("CF-Connecting-IP"));
			const count = perAddress.get(key) ?? 0;
			if (count >= 5) return false;
			perAddress.set(key, count + 1);
			return true;
		},
		takeDailySlot: async (now) => {
			const day = now.toISOString().slice(0, 10);
			const count = perDay.get(day) ?? 0;
			if (count >= 200) return false;
			perDay.set(day, count + 1);
			return true;
		},
		destination,
		now: () => NOW,
		destinationTimeoutMs: 1000,
		...overrides,
	};
	return { deps, forwarded, slots: () => [...perDay.values()].reduce((a, b) => a + b, 0) };
}

/** Fails the test that follows if anything is written to the log. */
export function watchConsole(): () => unknown[][] {
	const methods = ["log", "info", "warn", "error", "debug", "trace", "dir", "table"] as const;
	const spies = methods.map((method) => vi.spyOn(console, method).mockImplementation(() => {}));
	return () => spies.flatMap((spy) => spy.mock.calls);
}
