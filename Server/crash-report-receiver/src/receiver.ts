// The receiver: one request in, one fixed answer out, and in between at most
// one call to the destination.
//
// What this file must never do, because PRIVACY.md says the service does not
// (issue #753, "What is kept, and what is not"):
//   - read a request header other than Content-Type and Content-Length, or
//     `request.cf`, or hand the request to anything else. The client's
//     address is read once, in index.ts, as the rate limiter's key;
//   - call `console`. Nothing about a request is logged, not even a failure;
//   - put any part of the input in an answer. Each error body is one of the
//     fixed lines below.

import { LIMITS, parseCrashReport } from "./contract";
import type { Destination, ForwardedReport } from "./destination";

export const PATH = "/v1/crash-report";

export interface Dependencies {
	/** False when this sender has used up its requests for the minute. The
	 * request is passed so that the limiter, and nothing else, reads the
	 * address it keys on. */
	allowSender(request: Request): Promise<boolean>;
	/** Takes one of today's forwards; false when none is left. */
	takeDailySlot(now: Date): Promise<boolean>;
	destination: Destination;
	now(): Date;
	/** How long the destination may take before the answer is 502. */
	destinationTimeoutMs: number;
}

const ANSWERS = {
	400: "Bad request\n",
	404: "Not found\n",
	405: "Method not allowed\n",
	413: "Body too large\n",
	429: "Too many requests\n",
	500: "Internal error\n",
	502: "Report not delivered\n",
} as const;

export function answer(status: keyof typeof ANSWERS): Response {
	const headers = new Headers({
		"Content-Type": "text/plain; charset=utf-8",
		"Cache-Control": "no-store",
	});
	if (status === 405) headers.set("Allow", "POST");
	return new Response(ANSWERS[status], { status, headers });
}

export async function receive(request: Request, deps: Dependencies): Promise<Response> {
	if (new URL(request.url).pathname !== PATH) return answer(404);
	if (request.method !== "POST") return answer(405);

	// Before the body is read, so a flood costs one counter lookup each.
	if (!(await deps.allowSender(request))) return answer(429);

	if (!isJSON(request.headers.get("Content-Type"))) return answer(400);
	const body = await readBody(request);
	if (body === "too large") return answer(413);
	if (body === "unreadable") return answer(400);

	const report = parseCrashReport(body);
	if (report === null) return answer(400);

	const now = deps.now();
	if (!(await deps.takeDailySlot(now))) return answer(429);

	const forwarded: ForwardedReport = { ...report, receivedAt: now.toISOString() };
	// 204 only after the destination has accepted the report: the app keeps
	// a report whose send failed and offers it again, so a 204 for one that
	// was dropped would lose it.
	if (!(await delivered(deps, forwarded))) return answer(502);
	return new Response(null, { status: 204, headers: { "Cache-Control": "no-store" } });
}

function isJSON(contentType: string | null): boolean {
	return contentType?.split(";")[0]?.trim().toLowerCase() === "application/json";
}

/** The body, at most `maxBodyBytes` of it. `Content-Length` is believed when
 * it says the body is too large, and not when it says the body is small: the
 * bytes are counted as they arrive, and reading stops at the limit. */
async function readBody(request: Request): Promise<Uint8Array | "too large" | "unreadable"> {
	const declared = request.headers.get("Content-Length");
	if (declared !== null && /^\d+$/.test(declared) && Number(declared) > LIMITS.maxBodyBytes) {
		return "too large";
	}
	if (request.body === null) return "unreadable";

	const reader = request.body.getReader();
	const chunks: Uint8Array[] = [];
	let size = 0;
	try {
		for (;;) {
			const { done, value } = await reader.read();
			if (done) break;
			size += value.byteLength;
			if (size > LIMITS.maxBodyBytes) {
				await reader.cancel().catch(() => {});
				return "too large";
			}
			chunks.push(value);
		}
	} catch {
		return "unreadable";
	}

	const body = new Uint8Array(size);
	let offset = 0;
	for (const chunk of chunks) {
		body.set(chunk, offset);
		offset += chunk.byteLength;
	}
	return body;
}

/** True only when the destination said yes within the time allowed. */
async function delivered(deps: Dependencies, report: ForwardedReport): Promise<boolean> {
	const abort = new AbortController();
	let timer: ReturnType<typeof setTimeout> | undefined;
	const timedOut = new Promise<false>((resolve) => {
		timer = setTimeout(() => resolve(false), deps.destinationTimeoutMs);
	});
	try {
		return (await Promise.race([deps.destination.deliver(report, abort.signal), timedOut])) === true;
	} catch {
		return false;
	} finally {
		clearTimeout(timer);
		abort.abort();
	}
}
