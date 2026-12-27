// The 30 days a report is kept (the owner's decision, 2026-12-26): which
// issues the hourly run deletes, which it leaves, and that it stops with an
// error (and deletes nothing more) when anything is not as expected.

import { describe, expect, it } from "vitest";
import { MAX_REMOVED_PER_RUN, removeExpired, retentionDays, type RetentionConfig } from "../src/retention";

const NOW = new Date("2026-12-26T12:17:00.000Z");
const DAY = 24 * 60 * 60 * 1000;
const ago = (days: number, extraMs = 0) => new Date(NOW.getTime() - days * DAY - extraMs).toISOString();

interface Listed {
	node_id: string;
	created_at: string;
	labels: unknown[];
	pull_request?: unknown;
	title?: string;
	body?: string;
}

const issue = (id: string, created: string, change: Partial<Listed> = {}): Listed => ({
	node_id: id,
	created_at: created,
	labels: [{ name: "crash-report" }],
	title: "Crash: PLANTED-TITLE",
	body: "PLANTED-BODY",
	...change,
});

interface Sent {
	url: string;
	method: string;
	headers: Record<string, string>;
	redirect: string | undefined;
	body: string;
}

function gitHub(listed: unknown, options: { listStatus?: number; refuse?: (id: string) => Response | undefined } = {}) {
	const sent: Sent[] = [];
	const deleted: string[] = [];
	const config: RetentionConfig = {
		repository: "someone/waddle-crash-reports",
		token: " github_pat_TEST\n",
		days: "30",
		async fetch(url, init) {
			const body = typeof init.body === "string" ? init.body : "";
			sent.push({
				url,
				method: init.method ?? "GET",
				headers: Object.fromEntries(new Headers(init.headers)),
				redirect: init.redirect,
				body,
			});
			if (url.startsWith("https://api.github.com/repos/")) {
				return new Response(typeof listed === "string" ? listed : JSON.stringify(listed), { status: options.listStatus ?? 200 });
			}
			const id = (JSON.parse(body) as { variables: { id: string } }).variables.id;
			const refusal = options.refuse?.(id);
			if (refusal) return refusal;
			deleted.push(id);
			return new Response(JSON.stringify({ data: { deleteIssue: { clientMutationId: null } } }), { status: 200 });
		},
	};
	return { config, sent, deleted };
}

describe("the retention period", () => {
	it.each([
		["30", 30],
		["1", 1],
		["3650", 3650],
	])("reads %j", (configured, days) => {
		expect(retentionDays(configured)).toBe(days);
	});

	it.each([undefined, "", "0", "-1", "30.5", "30d", " 30", "thirty", "3651", "99999", "1e2"])(
		"reads %j as no period at all, never as a short one",
		(configured) => {
			expect(retentionDays(configured)).toBeNull();
		},
	);
});

describe("the hourly run", () => {
	it("deletes the issues created more than 30 days ago and leaves the rest", async () => {
		const { config, sent, deleted } = gitHub([
			issue("I_old90", ago(90)),
			issue("I_old30", ago(30, 1)),
			issue("I_exactly30", ago(30)),
			issue("I_29", ago(29)),
			issue("I_today", ago(0)),
		]);
		await expect(removeExpired(config, NOW)).resolves.toBe(2);
		expect(deleted).toEqual(["I_old90", "I_old30"]);
		expect(sent).toHaveLength(3);
	});

	it("asks for the receiver's label, open and closed, oldest first, in the configured repository", async () => {
		const { config, sent } = gitHub([]);
		await expect(removeExpired(config, NOW)).resolves.toBe(0);
		expect(sent).toHaveLength(1);
		const url = new URL(sent[0]!.url);
		expect(sent[0]!.method).toBe("GET");
		expect(url.origin + url.pathname).toBe("https://api.github.com/repos/someone/waddle-crash-reports/issues");
		expect(Object.fromEntries(url.searchParams)).toEqual({
			labels: "crash-report",
			state: "all",
			sort: "created",
			direction: "asc",
			per_page: String(MAX_REMOVED_PER_RUN),
		});
	});

	it("deletes through GraphQL's deleteIssue, with the token, following no redirect", async () => {
		const { config, sent } = gitHub([issue("I_kwDOexample", ago(31))]);
		await removeExpired(config, NOW);
		const call = sent[1]!;
		expect(call.url).toBe("https://api.github.com/graphql");
		expect(call.method).toBe("POST");
		const body = JSON.parse(call.body) as { query: string; variables: unknown };
		expect(body.query).toMatch(/^mutation\(\$id: ID!\) \{ deleteIssue\(input: \{ issueId: \$id \}\) \{ clientMutationId \} \}$/);
		expect(body.variables).toEqual({ id: "I_kwDOexample" });
		for (const each of sent) {
			expect(each.headers.authorization).toBe("Bearer github_pat_TEST");
			expect(each.redirect).toBe("manual");
		}
		// Nothing of a report goes back out with the deletion.
		expect(JSON.stringify(sent)).not.toMatch(/PLANTED/);
	});

	it("leaves an issue without the label, and a pull request, however old", async () => {
		const { config, deleted } = gitHub([
			issue("I_unlabelled", ago(400), { labels: [] }),
			issue("I_other", ago(400), { labels: [{ name: "bug" }, "crash-reports"] }),
			issue("PR_old", ago(400), { pull_request: {} }),
			issue("I_plain", ago(400), { labels: ["crash-report"] }),
		]);
		await expect(removeExpired(config, NOW)).resolves.toBe(1);
		expect(deleted).toEqual(["I_plain"]);
	});

	it("deletes at most 40 in one run", async () => {
		const many = Array.from({ length: 60 }, (_, index) => issue(`I_${index}`, ago(100 - index)));
		const { config, deleted, sent } = gitHub(many);
		await expect(removeExpired(config, NOW)).resolves.toBe(40);
		expect(deleted).toHaveLength(MAX_REMOVED_PER_RUN);
		expect(deleted[0]).toBe("I_0");
		expect(sent.length).toBeLessThan(50);
	});

	it("keeps a report for the configured number of days", async () => {
		const { config, deleted } = gitHub([issue("I_8", ago(8)), issue("I_6", ago(6))]);
		await removeExpired({ ...config, days: "7" }, NOW);
		expect(deleted).toEqual(["I_8"]);
	});
});

describe("the hourly run stops, and says so, when", () => {
	it.each([
		["the period is not a number", { days: "soon" }],
		["the period is missing", { days: undefined }],
		["the period is zero", { days: "0" }],
		["the repository is missing", { repository: "" }],
		["the repository is not an owner/name", { repository: "waddle-crash-reports" }],
		["the token is missing", { token: undefined }],
		["the token is blank", { token: "  " }],
	])("%s: nothing is asked of GitHub", async (_, change) => {
		const { config, sent } = gitHub([issue("I_old", ago(90))]);
		await expect(removeExpired({ ...config, ...change }, NOW)).rejects.toThrow("retention is not configured");
		expect(sent).toHaveLength(0);
	});

	it.each([401, 403, 404, 301, 500])("the list is answered %i", async (status) => {
		const { config, deleted } = gitHub([issue("I_old", ago(90))], { listStatus: status === 301 ? 200 : status });
		if (status === 301) {
			const redirecting = { ...config, fetch: async () => new Response(null, { status: 301, headers: { Location: "https://elsewhere.example/" } }) };
			await expect(removeExpired(redirecting, NOW)).rejects.toThrow("retention could not list the reports");
		} else {
			await expect(removeExpired(config, NOW)).rejects.toThrow("retention could not list the reports");
		}
		expect(deleted).toEqual([]);
	});

	it.each([
		["not JSON", "<html>"],
		["not a list", { message: "ok" }],
		["a list of something else", [42]],
		["an issue with no id", [{ created_at: ago(90), labels: [{ name: "crash-report" }] }]],
		["an issue with no date", [{ node_id: "I_x", labels: [{ name: "crash-report" }] }]],
		["an issue with a date that is not one", [issue("I_x", "last year")]],
		["an issue with no labels", [{ node_id: "I_x", created_at: ago(90) }]],
	])("the list is %s: nothing is deleted, not even the entries that could be read", async (_, listed) => {
		const first = Array.isArray(listed) ? [issue("I_readable", ago(90)), ...listed] : listed;
		const { config, deleted } = gitHub(first);
		await expect(removeExpired(config, NOW)).rejects.toThrow("retention could not read the list of reports");
		expect(deleted).toEqual([]);
	});

	it.each([
		["refuses with GraphQL errors", () => new Response(JSON.stringify({ data: { deleteIssue: null }, errors: [{ type: "FORBIDDEN", message: "PLANTED-MESSAGE" }] }), { status: 200 })],
		["answers 200 with no data", () => new Response("{}", { status: 200 })],
		["answers 200 with something that is not JSON", () => new Response("<html>", { status: 200 })],
		["answers 401", () => new Response(`{"message":"Bad credentials"}`, { status: 401 })],
		["answers 502", () => new Response("", { status: 502 })],
	])("GitHub %s: it stops at that issue", async (_, refusal) => {
		const { config, deleted, sent } = gitHub([issue("I_1", ago(90)), issue("I_2", ago(80)), issue("I_3", ago(70))], {
			refuse: (id) => (id === "I_2" ? refusal() : undefined),
		});
		const failure = await removeExpired(config, NOW).then(
			() => null,
			(error: unknown) => error as Error,
		);
		expect(failure?.message).toBe("retention could not delete a report");
		expect(deleted).toEqual(["I_1"]);
		expect(sent).toHaveLength(3);
	});
});
