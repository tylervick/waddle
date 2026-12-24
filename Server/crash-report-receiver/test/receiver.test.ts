// Rules 1, 2, 4 and 5 of issue #753's Definition of done, against the
// receiver with its destination and limiters stubbed.

import { describe, expect, it } from "vitest";
import { LIMITS } from "../src/contract";
import { receive } from "../src/receiver";
import { harness, NOW, post, REPORT, URL_, valid } from "./helpers";

const FIXED_ANSWERS = [
	"Bad request\n",
	"Not found\n",
	"Method not allowed\n",
	"Body too large\n",
	"Too many requests\n",
	"Report not delivered\n",
];

/** `count` bytes of valid JSON: a valid body padded with spaces, which JSON
 * allows after its value. */
function bodyOfSize(count: number): Uint8Array {
	const json = new TextEncoder().encode(JSON.stringify(valid()));
	const body = new Uint8Array(count).fill(0x20);
	body.set(json);
	return body;
}

function streamOf(bytes: Uint8Array, chunk = 4096): ReadableStream<Uint8Array> {
	let offset = 0;
	return new ReadableStream({
		pull(controller) {
			if (offset >= bytes.byteLength) return controller.close();
			controller.enqueue(bytes.slice(offset, offset + chunk));
			offset += chunk;
		},
	});
}

describe("rule 1: a valid body is forwarded once and answered 204", () => {
	it("forwards exactly the name, the note, the report, the received time and the schema", async () => {
		const h = harness();
		const response = await receive(post(valid()), h.deps);

		expect(response.status).toBe(204);
		expect(await response.text()).toBe("");
		expect(response.headers.get("Access-Control-Allow-Origin")).toBeNull();
		expect(h.forwarded).toHaveLength(1);
		// toStrictEqual: one member more or fewer fails.
		expect(h.forwarded[0]).toStrictEqual({
			schema: 1,
			name: "Ada",
			note: "It closed when I opened the map.",
			report: REPORT,
			receivedAt: NOW.toISOString(),
		});
	});

	it("accepts the body as Swift's JSONEncoder writes it", async () => {
		// Foundation orders the members as it likes and escapes "/" as "\/".
		const raw = `{"report":"Waddle crash report\\nApp: 1.8 (392)\\nTermination reason: Library not loaded: \\/ …","note":"","schema":1,"name":"Ada"}`;
		const h = harness();
		const response = await receive(post(raw), h.deps);

		expect(response.status).toBe(204);
		expect(h.forwarded[0]?.report).toBe("Waddle crash report\nApp: 1.8 (392)\nTermination reason: Library not loaded: / …");
		expect(h.forwarded[0]?.note).toBe("");
	});

	it("accepts a Content-Type with a charset", async () => {
		const h = harness();
		const response = await receive(post(valid(), { headers: { "Content-Type": "application/json; charset=utf-8" } }), h.deps);
		expect(response.status).toBe(204);
	});

	it("accepts each member at its limit, and a report that is the first line alone", async () => {
		const tail = "\n" + "x".repeat(LIMITS.maxReportLength - "Waddle crash report\n".length);
		const atLimits = [
			{ ...valid(), name: "n".repeat(80) },
			{ ...valid(), name: "n" },
			{ ...valid(), note: "" },
			{ ...valid(), note: "n".repeat(2000) },
			{ ...valid(), report: "Waddle crash report" + tail },
			{ ...valid(), report: "Waddle crash report" },
		];
		for (const body of atLimits) {
			const h = harness();
			expect((await receive(post(body), h.deps)).status).toBe(204);
			expect(h.forwarded).toHaveLength(1);
		}
		expect(("Waddle crash report" + tail).length).toBe(16000);
	});

	it("counts the name after trimming, and forwards it trimmed", async () => {
		const h = harness();
		const response = await receive(post({ ...valid(), name: `  ${"n".repeat(80)}\n` }), h.deps);
		expect(response.status).toBe(204);
		expect(h.forwarded[0]?.name).toBe("n".repeat(80));
	});

	it("accepts a body of exactly 32 KB", async () => {
		const h = harness();
		const response = await receive(post(null, { raw: bodyOfSize(LIMITS.maxBodyBytes) }), h.deps);
		expect(response.status).toBe(204);
		expect(h.forwarded).toHaveLength(1);
	});
});

describe("rule 2: each invalid case gets its status and is not forwarded", () => {
	async function refused(request: Request, status: number): Promise<void> {
		const h = harness();
		const response = await receive(request, h.deps);
		expect(response.status).toBe(status);
		expect(FIXED_ANSWERS).toContain(await response.text());
		expect(h.forwarded).toHaveLength(0);
		expect(h.slots()).toBe(0);
	}

	it.each(["GET", "HEAD", "PUT", "PATCH", "DELETE", "OPTIONS"])("%s is answered 405", async (method) => {
		await refused(new Request(URL_, { method }), 405);
	});

	it("names POST in a 405's Allow header and sends no CORS header", async () => {
		const response = await receive(new Request(URL_, { method: "OPTIONS" }), harness().deps);
		expect(response.headers.get("Allow")).toBe("POST");
		expect([...response.headers.keys()].filter((name) => name.startsWith("access-control"))).toEqual([]);
	});

	it.each(["/", "/v1", "/v1/crash-report/", "/v1/crash-reports", "/v2/crash-report", "/V1/CRASH-REPORT"])(
		"a POST to %s is answered 404",
		async (path) => {
			await refused(
				new Request(`https://reports.example${path}`, {
					method: "POST",
					headers: { "Content-Type": "application/json" },
					body: JSON.stringify(valid()),
				}),
				404,
			);
		},
	);

	it("a GET of another path is answered 404", async () => {
		await refused(new Request("https://reports.example/"), 404);
	});

	it.each([
		["nothing", ""],
		["plain text", "hello"],
		["JSON cut short", JSON.stringify(valid()).slice(0, -1)],
		["two values", `${JSON.stringify(valid())}${JSON.stringify(valid())}`],
		["an array", JSON.stringify([valid()])],
		["null", "null"],
		["a string", JSON.stringify(JSON.stringify(valid()))],
		["a number", "1"],
	])("a body that is %s is answered 400", async (_, raw) => {
		await refused(post(raw), 400);
	});

	it("a body that is not UTF-8 is answered 400", async () => {
		const bytes = new TextEncoder().encode(JSON.stringify(valid()));
		bytes[bytes.indexOf(0x41)] = 0xff; // the "A" of "Ada"
		await refused(post(null, { raw: bytes }), 400);
	});

	it.each([["text/plain"], ["application/x-www-form-urlencoded"], ["application/jsonp"], ["text/json"]])(
		"a valid body sent as %s is answered 400",
		async (type) => {
			await refused(post(valid(), { headers: { "Content-Type": type } }), 400);
		},
	);

	it("a valid body with no Content-Type is answered 400", async () => {
		const request = new Request(URL_, { method: "POST", body: new TextEncoder().encode(JSON.stringify(valid())) });
		expect(request.headers.get("Content-Type")).toBeNull();
		await refused(request, 400);
	});

	it.each(["schema", "name", "note", "report"] as const)("a body without %s is answered 400", async (member) => {
		const body: Record<string, unknown> = valid();
		delete body[member];
		await refused(post(body), 400);
	});

	it.each([
		["schema", "1"],
		["schema", 2],
		["schema", 0],
		["schema", 1.5],
		["schema", true],
		["schema", null],
		["schema", [1]],
		["name", 7],
		["name", null],
		["name", ["Ada"]],
		["name", { first: "Ada" }],
		["note", 7],
		["note", null],
		["note", false],
		["note", ["a"]],
		["report", 7],
		["report", null],
		["report", ["Waddle crash report"]],
		["report", { text: "Waddle crash report" }],
	])("a body whose %s is %j is answered 400", async (member, value) => {
		await refused(post({ ...valid(), [member]: value }), 400);
	});

	it.each([
		["a name of 81 characters", { name: "n".repeat(81) }],
		["a name of 81 characters and spaces around it", { name: ` ${"n".repeat(81)} ` }],
		["an empty name", { name: "" }],
		["a name of spaces", { name: " \n\t " }],
		["a note of 2001 characters", { note: "n".repeat(2001) }],
		["a report of 16001 characters", { report: "Waddle crash report\n" + "x".repeat(16001 - 20) }],
		["an empty report", { report: "" }],
	])("%s is answered 400", async (_, change) => {
		if ("report" in change && change.report.length > 0) expect(change.report.length).toBe(16001);
		await refused(post({ ...valid(), ...change }), 400);
	});

	it.each([["device"], ["email"], ["Schema"], ["__proto__"], [""]])(
		"a body with the unknown member %j is answered 400",
		async (member) => {
			const raw = JSON.stringify(valid()).replace(/}$/, `,${JSON.stringify(member)}:"x"}`);
			expect(Object.keys(JSON.parse(raw))).toHaveLength(5);
			await refused(post(raw), 400);
		},
	);

	it.each([
		["another first line", "Some other report\nApp: 1.8 (392)"],
		["the first line in another case", "waddle crash report\nApp: 1.8 (392)"],
		["the first line second", "\nWaddle crash report\nApp: 1.8 (392)"],
		["a space before the first line", " Waddle crash report\nApp: 1.8 (392)"],
		["more on the first line", "Waddle crash report 2\nApp: 1.8 (392)"],
		["the first line ended by a carriage return", "Waddle crash report\r\nApp: 1.8 (392)"],
	])("a report with %s is answered 400", async (_, report) => {
		await refused(post({ ...valid(), report }), 400);
	});

	it("a string holding half a surrogate pair is answered 400", async () => {
		const raw = JSON.stringify(valid()).replace("Ada", "Ada\\ud83d");
		await refused(post(raw), 400);
	});

	it("a body over 32 KB with an honest Content-Length is answered 413", async () => {
		const body = bodyOfSize(LIMITS.maxBodyBytes + 1);
		const request = post(null, { raw: body, headers: { "Content-Length": String(body.byteLength) } });
		expect(request.headers.get("Content-Length")).toBe("32769");
		await refused(request, 413);
	});

	it("a body over 32 KB whose Content-Length understates it is answered 413", async () => {
		// The body is valid JSON all the way through, so only counting the
		// bytes as they arrive can refuse it.
		const request = new Request(URL_, {
			method: "POST",
			headers: { "Content-Type": "application/json", "Content-Length": "100" },
			body: streamOf(bodyOfSize(LIMITS.maxBodyBytes + 1)),
			duplex: "half",
		} as RequestInit);
		expect(request.headers.get("Content-Length")).toBe("100");
		await refused(request, 413);
	});

	it("a body over 32 KB with no Content-Length is answered 413", async () => {
		const request = new Request(URL_, {
			method: "POST",
			headers: { "Content-Type": "application/json" },
			body: streamOf(bodyOfSize(LIMITS.maxBodyBytes + 1)),
			duplex: "half",
		} as RequestInit);
		expect(request.headers.get("Content-Length")).toBeNull();
		await refused(request, 413);
	});

	it("a streamed body of exactly 32 KB is still accepted", async () => {
		const h = harness();
		const request = new Request(URL_, {
			method: "POST",
			headers: { "Content-Type": "application/json" },
			body: streamOf(bodyOfSize(LIMITS.maxBodyBytes)),
			duplex: "half",
		} as RequestInit);
		expect((await receive(request, h.deps)).status).toBe(204);
	});

	it("no error answer echoes the input", async () => {
		const marker = "PLANTED-ECHO-7c1f";
		const requests = [
			post({ ...valid(), [marker]: marker }),
			post(marker),
			post({ ...valid(), name: marker.repeat(20) }),
			new Request(`https://reports.example/${marker}?${marker}`, { method: "POST", body: marker }),
			new Request(`${URL_}?${marker}`, { method: "GET", headers: { "X-Marker": marker } }),
		];
		for (const request of requests) {
			const response = await receive(request, harness().deps);
			expect(response.status).toBeGreaterThanOrEqual(400);
			expect(await response.text()).not.toContain(marker);
			expect(JSON.stringify([...response.headers])).not.toContain(marker);
		}
	});
});

describe("rule 4: the rate limits", () => {
	const from = (address: string) => post(valid(), { headers: { "CF-Connecting-IP": address } });

	it("the sixth request in a minute from one address is answered 429 and not forwarded; another address's is forwarded", async () => {
		const h = harness();
		for (let i = 0; i < 5; i += 1) {
			expect((await receive(from("203.0.113.7"), h.deps)).status).toBe(204);
		}
		expect(h.forwarded).toHaveLength(5);

		const sixth = await receive(from("203.0.113.7"), h.deps);
		expect(sixth.status).toBe(429);
		expect(await sixth.text()).toBe("Too many requests\n");
		expect(h.forwarded).toHaveLength(5);

		expect((await receive(from("203.0.113.8"), h.deps)).status).toBe(204);
		expect(h.forwarded).toHaveLength(6);
	});

	it("a refused request counts toward its sender's limit, and its body is not read", async () => {
		const h = harness();
		for (let i = 0; i < 5; i += 1) {
			expect((await receive(post("not json", { headers: { "CF-Connecting-IP": "203.0.113.9" } }), h.deps)).status).toBe(400);
		}
		const sixth = from("203.0.113.9");
		expect((await receive(sixth, h.deps)).status).toBe(429);
		expect(sixth.bodyUsed).toBe(false);
		expect(h.forwarded).toHaveLength(0);
	});

	it("the 201st report of a day is answered 429 and not forwarded, whatever address it comes from", async () => {
		const h = harness();
		for (let i = 0; i < 200; i += 1) {
			expect((await receive(from(`198.51.100.${i}`), h.deps)).status).toBe(204);
		}
		expect(h.forwarded).toHaveLength(200);

		const next = await receive(from("192.0.2.1"), h.deps);
		expect(next.status).toBe(429);
		expect(h.forwarded).toHaveLength(200);
	});

	it("an invalid request takes none of the day's reports", async () => {
		const h = harness();
		expect((await receive(post({ ...valid(), extra: 1 }), h.deps)).status).toBe(400);
		expect(h.slots()).toBe(0);
	});
});

describe("rule 5: a destination that fails or times out yields 502, never 204", () => {
	it("a destination that refuses", async () => {
		const h = harness({ destination: { deliver: async () => false } });
		const response = await receive(post(valid()), h.deps);
		expect(response.status).toBe(502);
		expect(await response.text()).toBe("Report not delivered\n");
	});

	it("a destination that refuses only after a while: the answer waits for it", async () => {
		let asked = false;
		const h = harness({
			destination: {
				deliver: async () => {
					asked = true;
					await new Promise((resolve) => setTimeout(resolve, 30));
					return false;
				},
			},
		});
		const response = await receive(post(valid()), h.deps);
		expect(asked).toBe(true);
		expect(response.status).toBe(502);
	});

	it("a destination that throws", async () => {
		const h = harness({
			destination: {
				deliver: async () => {
					throw new Error("connection reset");
				},
			},
		});
		expect((await receive(post(valid()), h.deps)).status).toBe(502);
	});

	it("a destination that answers something other than yes", async () => {
		const h = harness({ destination: { deliver: async () => "ok" as unknown as boolean } });
		expect((await receive(post(valid()), h.deps)).status).toBe(502);
	});

	it("a destination that never answers: 502 at the timeout, and it is told to stop", async () => {
		let signal: AbortSignal | undefined;
		const h = harness({
			destinationTimeoutMs: 20,
			destination: {
				deliver: (_, s) => {
					signal = s;
					return new Promise<boolean>(() => {});
				},
			},
		});
		const response = await receive(post(valid()), h.deps);
		expect(response.status).toBe(502);
		expect(signal?.aborted).toBe(true);
	});

	it("a destination that accepts after the timeout is still a 502", async () => {
		const h = harness({
			destinationTimeoutMs: 10,
			destination: {
				deliver: async () => {
					await new Promise((resolve) => setTimeout(resolve, 60));
					return true;
				},
			},
		});
		expect((await receive(post(valid()), h.deps)).status).toBe(502);
	});
});
