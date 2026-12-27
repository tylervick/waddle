// Waddle's crash report receiver (issue #753): the Worker's entry point.
// It joins the receiver to this deploy's bindings and does nothing else.

import { dailyLimit, dayOf, type DailyCounter } from "./daily-limit";
import { unconfigured } from "./destination";
import { gitHubIssues } from "./github-issue";
import { answer, receive, type Dependencies } from "./receiver";
import { senderKey } from "./sender-key";

export { DailyCounter } from "./daily-limit";

export interface Bindings {
	PER_ADDRESS: RateLimit;
	DAILY: DurableObjectNamespace<DailyCounter>;
	DAILY_REPORT_LIMIT?: string;
	REPORT_GITHUB_REPOSITORY?: string;
	REPORT_GITHUB_TOKEN?: string;
}

/** The app waits 10 seconds for an answer; the destination gets 8 of them. */
const DESTINATION_TIMEOUT_MS = 8000;

export function dependencies(env: Bindings): Dependencies {
	return {
		// The one place the client's address is read. It goes to Cloudflare's
		// rate limiter as a counter's key (an IPv6 address cut to its /64,
		// sender-key.ts) and nowhere else: it is not kept in a variable that
		// outlives this call, forwarded, or logged.
		allowSender: async (request) => {
			const key = senderKey(request.headers.get("CF-Connecting-IP"));
			return (await env.PER_ADDRESS.limit({ key })).success;
		},
		takeDailySlot: (now) => env.DAILY.getByName("forwarded").take(dayOf(now), dailyLimit(env.DAILY_REPORT_LIMIT)),
		destination:
			gitHubIssues({
				repository: env.REPORT_GITHUB_REPOSITORY,
				token: env.REPORT_GITHUB_TOKEN,
				fetch: (input, init) => fetch(input, init),
			}) ?? unconfigured,
		now: () => new Date(),
		destinationTimeoutMs: DESTINATION_TIMEOUT_MS,
	};
}

export default {
	async fetch(request, env): Promise<Response> {
		try {
			return await receive(request, dependencies(env));
		} catch {
			// Not logged, like everything else: an error's message can hold
			// what it was working on.
			return answer(500);
		}
	},
} satisfies ExportedHandler<Bindings>;
