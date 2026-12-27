// Waddle's crash report receiver (issue #753): the Worker's entry point.
// It joins the receiver, and the hourly removal of old reports, to this
// deploy's bindings and does nothing else.

import { dailyLimit, dayOf, type DailyCounter } from "./daily-limit";
import { unconfigured } from "./destination";
import { gitHubIssues } from "./github-issue";
import { answer, receive, type Dependencies } from "./receiver";
import { removeExpired } from "./retention";
import { senderKey } from "./sender-key";

export { DailyCounter } from "./daily-limit";

export interface Bindings {
	PER_ADDRESS: RateLimit;
	DAILY: DurableObjectNamespace<DailyCounter>;
	DAILY_REPORT_LIMIT?: string;
	REPORT_GITHUB_REPOSITORY?: string;
	REPORT_GITHUB_TOKEN?: string;
	REPORT_RETENTION_DAYS?: string;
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

	// The hourly cron trigger: reports past their 30 days are deleted
	// (retention.ts). A failure is thrown, not caught, so that the run shows
	// as failed among the Worker's cron events; nothing is logged either way.
	async scheduled(controller, env): Promise<void> {
		await removeExpired(
			{
				repository: env.REPORT_GITHUB_REPOSITORY,
				token: env.REPORT_GITHUB_TOKEN,
				days: env.REPORT_RETENTION_DAYS,
				fetch: (input, init) => fetch(input, init),
			},
			new Date(controller.scheduledTime),
		);
	},
} satisfies ExportedHandler<Bindings>;
