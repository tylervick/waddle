// Rule 3 of issue #753's Definition of done, and the Worker as it is deployed:
// the real entry point with the bindings wrangler.jsonc declares (Cloudflare's
// rate limiter and the Durable Object, both simulated locally). Only the
// request to GitHub is stubbed, and what it would have sent is what is read.

import { createScheduledController, reset } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import worker, { type Bindings } from "../src/index";
import { REPORT, URL_, valid, watchConsole } from "./helpers";

interface Sent {
	url: string;
	method: string;
	headers: Record<string, string>;
	body: string;
}

let sent: Sent[];
let gitHubStatus: number;

const configured = (change: Partial<Bindings> = {}): Bindings => ({
	...(env as unknown as Bindings),
	REPORT_GITHUB_REPOSITORY: "someone/waddle-crash-reports",
	REPORT_GITHUB_TOKEN: "github_pat_TEST",
	...change,
});

const send = (request: Request, bindings = configured()) =>
	worker.fetch(request as Parameters<typeof worker.fetch>[0], bindings);

function from(address: string, body: unknown = valid()): Request {
	return new Request(URL_, {
		method: "POST",
		headers: { "Content-Type": "application/json", "CF-Connecting-IP": address },
		body: JSON.stringify(body),
	});
}

beforeEach(async () => {
	await reset();
	sent = [];
	gitHubStatus = 201;
	// Everything the Worker sends out goes through the global fetch, so this
	// sees all of it, and nothing leaves the test.
	vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
		const request = new Request(input as RequestInfo, init);
		sent.push({
			url: request.url,
			method: request.method,
			headers: Object.fromEntries(request.headers),
			body: await request.text(),
		});
		return new Response(gitHubStatus === 201 ? "{}" : `{"message":"no"}`, { status: gitHubStatus });
	});
});

afterEach(() => {
	vi.restoreAllMocks();
});

describe("rule 3: nothing about the sender is forwarded or logged", () => {
	const PLANTED = {
		address: "203.0.113.77",
		forwardedFor: "198.51.100.23, 203.0.113.99",
		realAddress: "192.0.2.123",
		userAgent: "PLANTED-USER-AGENT/9.9",
		ray: "8f1c2d3e4f5a6b7c-PLANTED",
		language: "xx-PLANTED",
		cookie: "session=PLANTED-COOKIE",
		header: "PLANTED-OTHER-HEADER",
		country: "PLANTED-COUNTRY",
		city: "PLANTED-CITY",
		asn: 64999,
		organization: "PLANTED-AS-ORGANIZATION",
		fingerprint: "PLANTED-JA4-t13d1516h2",
		colo: "PLANTED-COLO",
		timezone: "Planted/Timezone",
		postalCode: "PLANTED-POSTAL",
		latitude: "12.34567",
		longitude: "-76.54321",
	};

	function planted(): Request {
		return new Request(URL_, {
			method: "POST",
			headers: {
				"Content-Type": "application/json",
				"CF-Connecting-IP": PLANTED.address,
				"X-Forwarded-For": PLANTED.forwardedFor,
				"X-Real-IP": PLANTED.realAddress,
				"True-Client-IP": PLANTED.realAddress,
				"User-Agent": PLANTED.userAgent,
				"CF-Ray": PLANTED.ray,
				"CF-IPCountry": PLANTED.country,
				"Accept-Language": PLANTED.language,
				Cookie: PLANTED.cookie,
				"X-Something-Else": PLANTED.header,
			},
			body: JSON.stringify(valid()),
			cf: {
				country: PLANTED.country,
				city: PLANTED.city,
				asn: PLANTED.asn,
				asOrganization: PLANTED.organization,
				colo: PLANTED.colo,
				timezone: PLANTED.timezone,
				postalCode: PLANTED.postalCode,
				latitude: PLANTED.latitude,
				longitude: PLANTED.longitude,
				tlsClientExtensionsSha1: PLANTED.fingerprint,
				botManagement: { ja4: PLANTED.fingerprint, ja3Hash: PLANTED.fingerprint },
			},
		} as RequestInit);
	}

	it("a request carrying an address, a user agent and a cf object reaches the destination with none of them", async () => {
		const logged = watchConsole();
		const request = planted();
		// The request really does carry them, or this would prove nothing.
		expect(request.headers.get("CF-Connecting-IP")).toBe(PLANTED.address);
		expect(request.headers.get("User-Agent")).toBe(PLANTED.userAgent);
		expect((request.cf as Record<string, unknown>).city).toBe(PLANTED.city);

		const response = await send(request);
		expect(response.status).toBe(204);
		expect(sent).toHaveLength(1);

		const everything = JSON.stringify(sent);
		for (const value of Object.values(PLANTED)) {
			expect(everything).not.toContain(String(value));
		}
		// And nothing of the answer either.
		expect(JSON.stringify([...response.headers])).not.toContain("PLANTED");
		expect(logged()).toEqual([]);
	});

	it("what GitHub is sent is the issue and five fixed headers, and nothing else", async () => {
		await send(planted());
		const { url, method, headers, body } = sent[0]!;

		expect(url).toBe("https://api.github.com/repos/someone/waddle-crash-reports/issues");
		expect(method).toBe("POST");
		expect(headers).toStrictEqual({
			accept: "application/vnd.github+json",
			authorization: "Bearer github_pat_TEST",
			"content-type": "application/json",
			"user-agent": "waddle-crash-report-receiver",
			"x-github-api-version": "2022-11-28",
		});
		const issue = JSON.parse(body) as { title: string; body: string; labels: string[] };
		expect(Object.keys(issue).sort()).toEqual(["body", "labels", "title"]);
		expect(issue.labels).toEqual(["crash-report"]);
		expect(issue.title).toBe("Crash: Exception type: 1 (1.8 (392))");
		expect(issue.body).toContain("> `Ada`");
		expect(issue.body).toContain("> `It closed when I opened the map.`");
		expect(issue.body).toContain(`\`\`\`\n${REPORT}\n\`\`\``);
		expect(issue.body).toMatch(/\nReceived \d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z, schema 1\.\n$/);
	});

	it("nothing is logged for a refused request or a failed forward either", async () => {
		const logged = watchConsole();
		const bad = new Request(URL_, {
			method: "POST",
			headers: { "Content-Type": "application/json", "CF-Connecting-IP": PLANTED.address, "User-Agent": PLANTED.userAgent },
			body: `{"schema":1,"name":"${PLANTED.header}"`,
		});
		expect((await send(bad)).status).toBe(400);

		gitHubStatus = 500;
		expect((await send(planted())).status).toBe(502);

		vi.mocked(globalThis.fetch).mockRejectedValueOnce(new Error(`connect failed for ${PLANTED.address}`));
		expect((await send(planted())).status).toBe(502);

		expect(logged()).toEqual([]);
	});
});

describe("the deployed limits", () => {
	it("the sixth request in a minute from one address is answered 429 and not forwarded; another address's is", async () => {
		for (let i = 0; i < 5; i += 1) {
			expect((await send(from("203.0.113.10"))).status).toBe(204);
		}
		expect((await send(from("203.0.113.10"))).status).toBe(429);
		expect(sent).toHaveLength(5);

		expect((await send(from("203.0.113.11"))).status).toBe(204);
		expect(sent).toHaveLength(6);
	});

	it("addresses in one IPv6 /64 share the limit, and the limiter is given the prefix, never the address", async () => {
		const bindings = configured();
		const keys: string[] = [];
		const real = bindings.PER_ADDRESS;
		bindings.PER_ADDRESS = {
			limit: (options: { key: string }) => {
				keys.push(options.key);
				return real.limit(options);
			},
		} as unknown as RateLimit;

		for (let i = 1; i <= 5; i += 1) {
			expect((await send(from(`2001:db8:753:1:feed:face:0:${i.toString(16)}`), bindings)).status).toBe(204);
		}
		expect((await send(from("2001:db8:753:1::99"), bindings)).status).toBe(429);
		expect(sent).toHaveLength(5);
		expect((await send(from("2001:db8:753:2::1"), bindings)).status).toBe(204);
		expect((await send(from("203.0.113.12"), bindings)).status).toBe(204);

		expect([...new Set(keys)]).toEqual(["2001:db8:753:1::/64", "2001:db8:753:2::/64", "203.0.113.12"]);
		expect(keys.join(" ")).not.toMatch(/feed|face/);
	});

	it("the day's limit holds across addresses, at its configured number", async () => {
		const bindings = configured({ DAILY_REPORT_LIMIT: "3" });
		for (let i = 0; i < 3; i += 1) {
			expect((await send(from(`198.51.100.${i}`), bindings)).status).toBe(204);
		}
		expect((await send(from("198.51.100.200"), bindings)).status).toBe(429);
		expect(sent).toHaveLength(3);
	});

	it("as committed, the day's limit is 200", async () => {
		expect((env as unknown as Bindings).DAILY_REPORT_LIMIT).toBe("200");
		for (let i = 0; i < 200; i += 1) {
			expect((await send(from(`10.${i >> 8}.${i & 255}.1`))).status).toBe(204);
		}
		expect((await send(from("10.9.9.9"))).status).toBe(429);
		expect(sent).toHaveLength(200);
	});

	it("a day's limit that cannot be read forwards nothing", async () => {
		for (const limit of ["", "many", "-1", "1e3", "200 "]) {
			expect((await send(from("203.0.113.20"), configured({ DAILY_REPORT_LIMIT: limit }))).status).toBe(429);
			await reset();
		}
		expect(sent).toHaveLength(0);
	});

	it("a new day starts a new count", async () => {
		vi.useFakeTimers({ toFake: ["Date"] });
		try {
			const bindings = configured({ DAILY_REPORT_LIMIT: "1" });
			vi.setSystemTime(new Date("2026-12-24T23:59:59Z"));
			expect((await send(from("203.0.113.30"), bindings)).status).toBe(204);
			expect((await send(from("203.0.113.31"), bindings)).status).toBe(429);
			vi.setSystemTime(new Date("2026-12-25T00:00:01Z"));
			expect((await send(from("203.0.113.32"), bindings)).status).toBe(204);
		} finally {
			vi.useRealTimers();
		}
	});
});

describe("a deploy that is not configured", () => {
	it.each([
		["no repository", { REPORT_GITHUB_REPOSITORY: "" }],
		["no token", { REPORT_GITHUB_TOKEN: undefined }],
	] as [string, Partial<Bindings>][])("with %s answers 502 and calls nothing", async (_, change) => {
		const response = await send(from("203.0.113.40"), configured(change));
		expect(response.status).toBe(502);
		expect(sent).toHaveLength(0);
	});

	it("as committed, wrangler.jsonc names the repository and no token, so a deploy answers 502 until the secret is set", async () => {
		const committed = env as unknown as Bindings;
		expect(committed.REPORT_GITHUB_REPOSITORY).toBe("tylervick/waddle-crash-reports");
		expect(committed.REPORT_GITHUB_TOKEN).toBeUndefined();
		const response = await send(from("203.0.113.41"), committed);
		expect(response.status).toBe(502);
		expect(sent).toHaveLength(0);
	});
});

describe("a failure inside the Worker", () => {
	it("is answered with a fixed 500 and not logged", async () => {
		const logged = watchConsole();
		const broken = configured({
			PER_ADDRESS: {
				limit: async () => {
					throw new Error("PLANTED-FAILURE 203.0.113.50");
				},
			} as unknown as RateLimit,
		});
		const response = await send(from("203.0.113.50"), broken);
		expect(response.status).toBe(500);
		expect(await response.text()).toBe("Internal error\n");
		expect(sent).toHaveLength(0);
		expect(logged()).toEqual([]);
	});
});

describe("the hourly cron trigger", () => {
	const HOUR = new Date("2026-12-26T12:17:00.000Z");
	const run = (bindings: Bindings) =>
		worker.scheduled(createScheduledController({ scheduledTime: HOUR, cron: "17 * * * *" }) as Parameters<typeof worker.scheduled>[0], bindings);

	function listing(...created: string[]): void {
		vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
			const request = new Request(input as RequestInfo, init);
			sent.push({ url: request.url, method: request.method, headers: Object.fromEntries(request.headers), body: await request.text() });
			if (request.method === "GET") {
				return new Response(JSON.stringify(created.map((at, index) => ({ node_id: `I_${index}`, created_at: at, labels: [{ name: "crash-report" }] }))));
			}
			return new Response(JSON.stringify({ data: { deleteIssue: { clientMutationId: null } } }));
		});
	}

	it("deletes the reports older than the 30 days wrangler.jsonc sets, in the repository it names", async () => {
		const logged = watchConsole();
		listing("2026-11-01T00:00:00Z", "2026-11-26T12:16:59Z", "2026-11-26T12:17:00Z", "2026-12-25T00:00:00Z");
		// The deploy's own variables, with only the secret added.
		const deployed = { ...(env as unknown as Bindings), REPORT_GITHUB_TOKEN: "github_pat_TEST" };
		await run(deployed);
		expect(sent.map((each) => each.method)).toEqual(["GET", "POST", "POST"]);
		expect(sent[0]!.url).toContain("https://api.github.com/repos/tylervick/waddle-crash-reports/issues?");
		expect(sent.slice(1).map((each) => (JSON.parse(each.body) as { variables: { id: string } }).variables.id)).toEqual(["I_0", "I_1"]);
		expect(logged()).toEqual([]);
	});

	it("fails, asking nothing of GitHub and logging nothing, while the token is not set", async () => {
		const logged = watchConsole();
		listing("2026-11-01T00:00:00Z");
		await expect(run(env as unknown as Bindings)).rejects.toThrow("retention is not configured");
		expect(sent).toEqual([]);
		expect(logged()).toEqual([]);
	});

	it("fails when GitHub refuses, so the run shows as failed", async () => {
		gitHubStatus = 403;
		await expect(run(configured())).rejects.toThrow("retention could not list the reports");
	});
});
