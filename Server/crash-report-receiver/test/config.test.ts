// Rule 7 of issue #753's Definition of done, and the settings in
// wrangler.jsonc that PRIVACY.md's "does not store it" rests on. Both files
// are read as text: a deploy reads them, no code here does.

import { describe, expect, it } from "vitest";
import deployWorkflow from "../../../.github/workflows/deploy-crash-receiver.yml?raw";
import wranglerConfig from "../wrangler.jsonc?raw";

/** The lines of a YAML block mapping under the top-level key `key`, without
 * comments and blank lines. */
function topLevelBlock(yaml: string, key: string): string[] {
	const lines = yaml.split("\n");
	const start = lines.findIndex((line) => new RegExp(`^${key}:\\s*(#.*)?$`).test(line));
	if (start < 0) return [];
	const block: string[] = [];
	for (const line of lines.slice(start + 1)) {
		if (/^\S/.test(line) && !line.startsWith("#")) break;
		const text = line.replace(/\s+#.*$/, "").trimEnd();
		if (text.trim() !== "" && !text.trim().startsWith("#")) block.push(text);
	}
	return block;
}

/** JSON with comments, as wrangler.jsonc is written: comments are whole
 * lines or follow a value, and no string in the file holds "//". */
function parseJSONC(text: string): Record<string, unknown> {
	return JSON.parse(
		text
			.split("\n")
			.map((line) => line.replace(/^\s*\/\/.*$/, "").replace(/\s\/\/ .*$/, ""))
			.join("\n"),
	);
}

describe("rule 7: the deploy workflow", () => {
	it("has no trigger but workflow_dispatch", () => {
		// One `on:` key, in block form, holding that one event with nothing
		// under it.
		expect(deployWorkflow.match(/^["']?on["']?\s*:/gm)).toHaveLength(1);
		expect(deployWorkflow).toMatch(/^on:\s*$/m);
		expect(topLevelBlock(deployWorkflow, "on")).toEqual(["  workflow_dispatch:"]);
		for (const event of ["push", "pull_request", "pull_request_target", "schedule", "workflow_call", "workflow_run", "release", "repository_dispatch"]) {
			expect(deployWorkflow).not.toMatch(new RegExp(`^\\s*-?\\s*${event}\\s*:`, "m"));
		}
	});

	it("names its environment on the one job, and deploys in that job only", () => {
		const jobs = topLevelBlock(deployWorkflow, "jobs");
		expect(jobs.filter((line) => /^ {2}\S/.test(line))).toEqual(["  deploy:"]);
		expect(jobs).toContain("    environment: crash-report-receiver");
		expect(jobs.filter((line) => /^\s*environment:/.test(line))).toHaveLength(1);
		expect(jobs.filter((line) => /wrangler deploy/.test(line))).toHaveLength(1);
	});

	it("runs the tests before it deploys", () => {
		const test = deployWorkflow.indexOf("run: npm test");
		const deploy = deployWorkflow.indexOf("npx wrangler deploy");
		expect(test).toBeGreaterThan(0);
		expect(deploy).toBeGreaterThan(test);
	});

	it("reads no secret but the two Cloudflare ones", () => {
		const read = [...deployWorkflow.matchAll(/secrets\.([A-Za-z_]+)/g)].map((match) => match[1]);
		expect([...new Set(read)].sort()).toEqual(["CLOUDFLARE_ACCOUNT_ID", "CLOUDFLARE_API_TOKEN"]);
	});
});

describe("wrangler.jsonc", () => {
	const config = parseJSONC(wranglerConfig);

	it("turns Workers Logs, traces and Logpush off, in so many words", () => {
		expect(config.observability).toStrictEqual({
			enabled: false,
			logs: { enabled: false, invocation_logs: false },
			traces: { enabled: false },
		});
		expect(config.logpush).toBe(false);
		expect(config).not.toHaveProperty("tail_consumers");
		expect(config).not.toHaveProperty("streaming_tail_consumers");
	});

	it("limits one address to 5 requests a minute and a day to 200 reports", () => {
		expect(config.ratelimits).toStrictEqual([{ name: "PER_ADDRESS", namespace_id: "753", simple: { limit: 5, period: 60 } }]);
		expect((config.vars as Record<string, string>).DAILY_REPORT_LIMIT).toBe("200");
	});

	it("binds nothing that could keep a report: one rate limiter and one counter", () => {
		const storage = ["kv_namespaces", "r2_buckets", "d1_databases", "queues", "analytics_engine_datasets", "hyperdrive", "vectorize", "services", "send_email", "pipelines"];
		for (const key of storage) expect(config).not.toHaveProperty(key);
		expect(config.durable_objects).toStrictEqual({ bindings: [{ name: "DAILY", class_name: "DailyCounter" }] });
	});

	it("names the owner's private repository and holds no token", () => {
		expect((config.vars as Record<string, string>).REPORT_GITHUB_REPOSITORY).toBe("tylervick/waddle-crash-reports");
		expect(Object.keys(config.vars as object).sort()).toEqual(["DAILY_REPORT_LIMIT", "REPORT_GITHUB_REPOSITORY", "REPORT_RETENTION_DAYS"]);
		expect(JSON.stringify(config)).not.toMatch(/github_pat_|ghp_|REPORT_GITHUB_TOKEN/);
	});

	it("answers on crash.waddle.page and on no other address", () => {
		expect(config.routes).toStrictEqual([{ pattern: "crash.waddle.page", custom_domain: true }]);
		expect(config.workers_dev).toBe(false);
		expect(config.preview_urls).toBe(false);
		expect(config).not.toHaveProperty("route");
		expect(config).not.toHaveProperty("env");
	});

	it("keeps a report 30 days, and looks for old ones every hour", () => {
		expect((config.vars as Record<string, string>).REPORT_RETENTION_DAYS).toBe("30");
		expect(config.triggers).toStrictEqual({ crons: ["17 * * * *"] });
	});
});

describe("the deploy workflow and wrangler.jsonc together", () => {
	it("the workflow overrides nothing the file sets: no --var, --domain, --route or --name", () => {
		expect(deployWorkflow).not.toMatch(/--(var|domain|domains|route|routes|name|define|triggers|schedule)\b/);
		expect(deployWorkflow).not.toMatch(/\bvars\./);
		expect(deployWorkflow).toMatch(/^\s*npx wrangler deploy\s*$/m);
	});
});
