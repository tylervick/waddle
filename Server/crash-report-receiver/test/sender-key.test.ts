// The per-address limit's key (review of pull request 757, finding 1): one
// IPv6 /64 is one sender, an IPv4 address is itself.

import { describe, expect, it } from "vitest";
import { receive } from "../src/receiver";
import { senderKey } from "../src/sender-key";
import { harness, post, valid } from "./helpers";

describe("the rate limiter's key", () => {
	it.each([
		["203.0.113.7", "203.0.113.7"],
		["0.0.0.0", "0.0.0.0"],
		[" 203.0.113.7 ", "203.0.113.7"],
	])("an IPv4 address %j is its own key", (address, key) => {
		expect(senderKey(address)).toBe(key);
	});

	it.each([
		["2001:db8:1:2:3:4:5:6"],
		["2001:db8:1:2::"],
		["2001:db8:1:2::1"],
		["2001:0db8:0001:0002:ffff:ffff:ffff:ffff"],
		["2001:DB8:1:2:AbCd::9"],
		["2001:db8:1:2:0:0:192.0.2.1"],
		["2001:db8:1:2::1%eth0"],
	])("%s is keyed on its /64", (address) => {
		expect(senderKey(address)).toBe("2001:db8:1:2::/64");
	});

	it.each([
		["2001:db8:1:3::1", "2001:db8:1:3::/64"],
		["2001:db8::1", "2001:db8:0:0::/64"],
		["::1", "0:0:0:0::/64"],
		["fe80::1:2:3:4", "fe80:0:0:0::/64"],
		["1:2:3:4:5:6:7::", "1:2:3:4::/64"],
	])("%s is in another /64: %s", (address, key) => {
		expect(senderKey(address)).toBe(key);
	});

	it("a key never holds the host half of an IPv6 address", () => {
		expect(senderKey("2001:db8:1:2:dead:beef:cafe:f00d")).not.toMatch(/dead|beef|cafe|f00d/);
	});

	it.each([["::ffff:203.0.113.7"], ["::FFFF:203.0.113.7"]])("the IPv4-mapped %s is keyed as its IPv4 address", (address) => {
		expect(senderKey(address)).toBe("203.0.113.7");
	});

	it.each([
		[null],
		[""],
		["  "],
		["not an address"],
		["1.2.3"],
		["1:2:3:4:5:6:7"],
		["1:2:3:4:5:6:7:8:9"],
		["1::2::3"],
		["1:2:3:4:5:6:7:8::"],
		["12345::1"],
		["g::1"],
		["2001:db8::1.2.3.4:5"],
		["2001:db8::1.2.3.999"],
		["203.0.113.7, 198.51.100.1"],
	])("%j shares the one key of everything unreadable", (address) => {
		expect(senderKey(address)).toBe("unknown");
	});
});

describe("the per-address limit and IPv6", () => {
	const from = (address: string) => post(valid(), { headers: { "CF-Connecting-IP": address } });

	it("a host that sends each request from a new address in its /64 is still one sender", async () => {
		const h = harness();
		for (let i = 1; i <= 5; i += 1) {
			expect((await receive(from(`2001:db8:aa:bb::${i.toString(16)}`), h.deps)).status).toBe(204);
		}
		const sixth = await receive(from("2001:db8:aa:bb:1234:5678:9abc:def0"), h.deps);
		expect(sixth.status).toBe(429);
		expect(h.forwarded).toHaveLength(5);

		// The /64 next door is someone else.
		expect((await receive(from("2001:db8:aa:bc::1"), h.deps)).status).toBe(204);
		expect(h.forwarded).toHaveLength(6);
	});

	it("so it cannot spend the day's reports: 200 addresses in one /64 forward 5", async () => {
		const h = harness();
		let refused = 0;
		for (let i = 0; i < 200; i += 1) {
			const response = await receive(from(`2001:db8:cc:dd::${(i + 1).toString(16)}`), h.deps);
			if (response.status === 429) refused += 1;
		}
		expect(h.forwarded).toHaveLength(5);
		expect(refused).toBe(195);
		expect(h.slots()).toBe(5);
		expect((await receive(from("198.51.100.9"), h.deps)).status).toBe(204);
	});
});
