import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig({
	plugins: [
		cloudflareTest({
			wrangler: { configPath: "./wrangler.jsonc" },
			// No test reaches Cloudflare: every binding here is simulated.
			remoteBindings: false,
		}),
	],
	test: {
		include: ["test/**/*.test.ts"],
	},
});
