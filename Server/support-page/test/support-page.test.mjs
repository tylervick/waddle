// What the support page says, held to the files that make it true. No
// dependencies: `node --test` from Server/support-page.

import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";

const here = (path) => new URL(path, import.meta.url);
const read = (path) => readFileSync(here(path), "utf8");

const page = read("../public/index.html");
const headers = read("../public/_headers");
const deployWorkflow = read("../../../.github/workflows/deploy-support-page.yml");

/** The deploy sets this. A promise that waits for another pull request is
 * skipped until then on a pull request, and stops the deploy, so the page
 * cannot go public with a promise nothing keeps. */
const deploying = process.env.REQUIRE_PROMISES === "1";

/** JSON with comments, as the two wrangler.jsonc files are written. */
const parseJSONC = (text) =>
	JSON.parse(text.split("\n").map((line) => line.replace(/^\s*\/\/.*$/, "").replace(/\s\/\/ .*$/, "")).join("\n"));
const config = parseJSONC(read("../wrangler.jsonc"));
const receiver = parseJSONC(read("../../crash-report-receiver/wrangler.jsonc"));

test("the contact address is the one the app's Send feedback uses", () => {
	const recipient = /static let recipient = "([^"]+)"/.exec(read("../../../App/Sources/Diagnostics/FeedbackRoutes.swift"))?.[1];
	assert.ok(recipient, "FeedbackMail.recipient not found");
	const shown = new Set(page.match(/[\w.+-]+@[\w-]+(?:\.[\w-]+)+/g));
	assert.deepEqual([...shown], [recipient]);
});

test("crash reports are kept as long as the page says", (t) => {
	const said = /How long it is kept<\/h3>\s*<p>(\d+) days\./.exec(page)?.[1];
	assert.ok(said, "the page does not say how many days");
	const configured = receiver.vars.REPORT_RETENTION_DAYS;
	// Until the receiver deletes reports (pull request 762) there is nothing
	// to compare with.
	if (configured === undefined && !deploying) {
		t.skip("the receiver has no REPORT_RETENTION_DAYS yet");
		return;
	}
	assert.equal(said, configured, "the page's days and the receiver's REPORT_RETENTION_DAYS differ");
});

test("testers' TestFlight feedback goes where the page says", (t) => {
	assert.match(page, /are kept in a private GitHub repository/);
	const workflow = read("../../../.github/workflows/testflight-feedback.yml");
	// Until pull request 764 the digest is a public issue in this repository.
	if (/DIGEST_REPO: \$\{\{ github\.repository \}\}/.test(workflow) && !deploying) {
		t.skip("testers' feedback is still posted publicly");
		return;
	}
	assert.match(workflow, /^ +DIGEST_REPO: tylervick\/waddle-crash-reports$/m);
	assert.doesNotMatch(workflow, /issues: write/);
	// The script itself refuses a repository that is not private.
	assert.match(read("../../../Scripts/testflight-feedback-digest.sh"), /--jq \.private/);
});

test("the page loads nothing but its own files, and runs no script", () => {
	assert.doesNotMatch(page, /<(script|iframe|link|object|embed|form)\b/i);
	assert.doesNotMatch(page, /\son\w+=/i);
	const loaded = [...page.matchAll(/\ssrc="([^"]+)"|url\(([^)]+)\)/g)].map((match) => match[1] ?? match[2]);
	assert.ok(loaded.length > 0);
	for (const file of loaded) assert.ok(existsSync(here(`../public/${file}`)), `${file} is not in public/`);
});

test("every link inside the page has a target", () => {
	for (const [, id] of page.matchAll(/href="#([^"]+)"/g)) assert.ok(page.includes(`id="${id}"`), `#${id}`);
});

test("Cloudflare may not rewrite the page, and no script may run", () => {
	assert.match(headers, /^\/\*$/m);
	assert.match(headers, /^ {2}Cache-Control: public,.*\bno-transform$/m);
	const policy = /^ {2}Content-Security-Policy: (.*)$/m.exec(headers)?.[1] ?? "";
	assert.match(policy, /^default-src 'none';/);
	assert.doesNotMatch(policy, /script-src|connect-src/);
});

test("it is static files at waddle.page and nowhere else, with nothing logged", () => {
	assert.equal(config.main, undefined);
	assert.deepEqual(config.assets, { directory: "./public" });
	assert.deepEqual(config.routes, [{ pattern: "waddle.page", custom_domain: true }]);
	assert.equal(config.workers_dev, false);
	assert.equal(config.preview_urls, false);
	assert.deepEqual(config.observability, {
		enabled: false,
		logs: { enabled: false, invocation_logs: false },
		traces: { enabled: false },
	});
	assert.equal(config.logpush, false);
});

test("the deploy starts by hand only, and runs these tests first", () => {
	assert.match(deployWorkflow, /^on:\n {2}workflow_dispatch:\n\n/m);
	assert.equal(deployWorkflow.match(/^["']?on["']?\s*:/gm).length, 1);
	const tests = deployWorkflow.indexOf("run: node --test");
	assert.ok(tests > 0);
	assert.ok(deployWorkflow.indexOf("wrangler deploy --config") > tests);
	assert.match(deployWorkflow, /REQUIRE_PROMISES: "1"/);
});
