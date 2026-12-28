// Where a report goes. One module implements this (github-issue.ts); another
// destination is another small file and one line in index.ts.

/** Everything that is forwarded. There is no other member, and no way for a
 * destination to see the request: it is handed this and nothing else. */
export interface ForwardedReport {
	schema: 1;
	name: string;
	note: string;
	report: string;
	/** When the Worker received it, ISO 8601, UTC. */
	receivedAt: string;
}

export interface Destination {
	/**
	 * True only once the destination has accepted the report. False, or a
	 * rejection, for anything else. `signal` aborts when the receiver has
	 * stopped waiting.
	 */
	deliver(report: ForwardedReport, signal: AbortSignal): Promise<boolean>;
}

/** The destination of a deploy whose configuration is missing: nothing is
 * accepted, so nothing is answered 204. */
export const unconfigured: Destination = {
	deliver: async () => false,
};
