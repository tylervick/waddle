// How long a report is kept (the owner's decision, 2026-12-26): 30 days,
// then its issue is deleted. Deleted, not closed: a closed issue still holds
// the name, the note and the report, and so does the edit history of one
// whose body was blanked. GitHub's REST API cannot delete an issue; its
// GraphQL API can, for a token whose owner administers the repository.
//
// A cron trigger runs this every hour (wrangler.jsonc). It reads the oldest
// issues carrying the receiver's label and deletes those past the limit.
// Like the rest of the Worker it logs nothing: when a step fails it throws a
// fixed line, and the failed run in Cloudflare's list of cron events is how
// the owner learns of it.

import { LABEL } from "./github-issue";

/** Issues deleted in one run at most. With the request that lists them this
 * stays under the 50 outgoing requests a Worker on the free plan may make,
 * and 24 runs a day remove far more than the daily limit lets in. */
export const MAX_REMOVED_PER_RUN = 40;

const REQUEST_TIMEOUT_MS = 8000;
const DAY_MS = 24 * 60 * 60 * 1000;
const REPOSITORY = /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})\/[A-Za-z0-9._-]{1,100}$/;
const DELETE_ISSUE = "mutation($id: ID!) { deleteIssue(input: { issueId: $id }) { clientMutationId } }";

export interface RetentionConfig {
	/** "owner/name" of the private repository. */
	repository: string | undefined;
	/** The token the receiver files issues with. */
	token: string | undefined;
	/** Days a report is kept, as configured. */
	days: string | undefined;
	fetch(input: string, init: RequestInit): Promise<Response>;
}

/** The configured number of days, or null when it is not a whole number from
 * 1 to 3650: a period that cannot be read must delete nothing. */
export function retentionDays(configured: string | undefined): number | null {
	if (configured === undefined || !/^\d{1,4}$/.test(configured)) return null;
	const days = Number(configured);
	return days >= 1 && days <= 3650 ? days : null;
}

/** Deletes the issues with the receiver's label that were created more than
 * the configured number of days before `now`, oldest first, at most
 * `MAX_REMOVED_PER_RUN`. Resolves with how many it deleted. Rejects when it
 * is not configured, when GitHub cannot be asked, or (after deleting what it
 * could) when a report past its days is still there. */
export async function removeExpired(config: RetentionConfig, now: Date): Promise<number> {
	const { repository } = config;
	const token = config.token?.trim();
	const days = retentionDays(config.days);
	if (repository === undefined || !REPOSITORY.test(repository) || !token || days === null) {
		throw new Error("retention is not configured");
	}
	const cutoff = now.getTime() - days * DAY_MS;

	const call = (url: string, init: RequestInit) =>
		config.fetch(url, {
			...init,
			headers: {
				Accept: "application/vnd.github+json",
				Authorization: `Bearer ${token}`,
				"Content-Type": "application/json",
				"User-Agent": "waddle-crash-report-receiver",
				"X-GitHub-Api-Version": "2022-11-28",
			},
			// As in github-issue.ts: a redirect would carry the token to an
			// address this configuration does not name.
			redirect: "manual",
			signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
		});

	const query = new URLSearchParams({
		labels: LABEL,
		state: "all",
		sort: "created",
		direction: "asc",
		per_page: String(MAX_REMOVED_PER_RUN),
	});
	const listed = await call(`https://api.github.com/repos/${repository}/issues?${query}`, { method: "GET" });
	if (listed.status !== 200) {
		await listed.body?.cancel();
		throw new Error("retention could not list the reports");
	}
	const found = expired(await listed.json().catch(() => null), cutoff);
	if (found === null) throw new Error("retention could not read the list of reports");

	let removed = 0;
	let refused = 0;
	for (const id of found.ids) {
		const response = await call("https://api.github.com/graphql", {
			method: "POST",
			body: JSON.stringify({ query: DELETE_ISSUE, variables: { id } }),
		});
		if (response.status !== 200) {
			// Not an answer about this issue: the token, a rate limit, or
			// GitHub itself. Asking 39 more times would get the same.
			await response.body?.cancel();
			throw new Error("retention could not delete a report");
		}
		// GraphQL answers 200 for a refusal too, with `errors` in the body.
		// The body of this mutation's answer holds nothing of the report.
		// One issue GitHub will not delete must not keep every newer one:
		// it is left, the rest are tried, and the run fails at the end.
		if (deleted(await response.json().catch(() => null))) removed += 1;
		else refused += 1;
	}
	// A run that leaves behind a report past its days fails, whatever else
	// it deleted, so that it shows among the Worker's cron events.
	if (refused > 0) throw new Error("retention could not delete a report");
	if (found.unrecognised > 0) throw new Error("retention was listed an old issue without the label");
	return removed;
}

/** The node ids of the listed issues created before `cutoff` (at most
 * `MAX_REMOVED_PER_RUN`), or null when the list is not what GitHub's API
 * returns. The label is checked again here, so that nothing is deleted on
 * the strength of a query parameter alone, and a pull request is never an
 * answer. `unrecognised` counts the old issues GitHub listed for the label
 * that do not carry it by this reading: they are never deleted, and the run
 * reports them by failing. */
function expired(listed: unknown, cutoff: number): { ids: string[]; unrecognised: number } | null {
	if (!Array.isArray(listed)) return null;
	const ids: string[] = [];
	let unrecognised = 0;
	for (const item of listed as unknown[]) {
		if (typeof item !== "object" || item === null) return null;
		const { node_id: id, created_at: created, labels, pull_request: pull } = item as Record<string, unknown>;
		if (typeof id !== "string" || id === "" || typeof created !== "string" || !Array.isArray(labels)) return null;
		const at = Date.parse(created);
		if (Number.isNaN(at)) return null;
		if (pull !== undefined || at >= cutoff) continue;
		if (labels.some(isTheLabel)) ids.push(id);
		else unrecognised += 1;
	}
	return { ids: ids.slice(0, MAX_REMOVED_PER_RUN), unrecognised };
}

/** Whether a label, as the list gives it (an object with a name, or a bare
 * name), is the receiver's. The whole name, compared without regard to
 * case, as GitHub compares label names: a label renamed `Crash-Report` is
 * still the one the receiver files under, and `crash-report-keep` is not. */
function isTheLabel(label: unknown): boolean {
	const name = typeof label === "object" && label !== null ? (label as { name?: unknown }).name : label;
	return typeof name === "string" && name.toLowerCase() === LABEL.toLowerCase();
}

function deleted(answer: unknown): boolean {
	if (typeof answer !== "object" || answer === null) return false;
	const { data, errors } = answer as { data?: unknown; errors?: unknown };
	if (errors !== undefined && errors !== null) return false;
	return typeof data === "object" && data !== null && typeof (data as { deleteIssue?: unknown }).deleteIssue === "object" && (data as { deleteIssue?: unknown }).deleteIssue !== null;
}
