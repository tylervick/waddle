// The per-address rate limit's key.
//
// An IPv4 address is its own key. An IPv6 address is keyed on its /64
// prefix: one host is normally given a whole /64 and can send each request
// from a fresh address in it, so a limit per full address would never apply
// to it, and some 200 requests would spend the day's reports for everyone
// (review of pull request 757). A key is therefore never more precise than
// the address, and for IPv6 is less so.
//
// The key goes to Cloudflare's rate limiter and nowhere else. Nothing here
// stores or logs it.

/** The first four groups of an IPv6 address, or null when `text` is not
 * one. An IPv4-mapped address (`::ffff:a.b.c.d`) is null too: it is an IPv4
 * sender and is keyed as one. */
function prefix64(text: string): string | null {
	const address = text.split("%")[0]!.toLowerCase();
	if (!address.includes(":")) return null;
	const halves = address.split("::");
	if (halves.length > 2) return null;

	const groups = (part: string): string[] | null => {
		if (part === "") return [];
		const out: string[] = [];
		const pieces = part.split(":");
		for (const [index, piece] of pieces.entries()) {
			const quad = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(piece);
			if (quad !== null) {
				// Dotted form is allowed only as the last 32 bits.
				if (index !== pieces.length - 1) return null;
				const [a, b, c, d] = quad.slice(1).map(Number) as [number, number, number, number];
				if (a > 255 || b > 255 || c > 255 || d > 255) return null;
				out.push(((a << 8) | b).toString(16), ((c << 8) | d).toString(16));
			} else if (/^[0-9a-f]{1,4}$/.test(piece)) {
				out.push(parseInt(piece, 16).toString(16));
			} else {
				return null;
			}
		}
		return out;
	};

	const head = groups(halves[0]!);
	const tail = halves.length === 2 ? groups(halves[1]!) : [];
	if (head === null || tail === null) return null;
	const missing = 8 - head.length - tail.length;
	if (halves.length === 2 ? missing < 1 : missing !== 0) return null;
	const all = [...head, ...Array<string>(missing).fill("0"), ...tail];

	if (all.slice(0, 5).every((group) => group === "0") && all[5] === "ffff") return null;
	return all.slice(0, 4).join(":");
}

/** The dotted IPv4 address inside an IPv4-mapped IPv6 one, or null. */
function mappedIPv4(text: string): string | null {
	return /^::ffff:(\d{1,3}(?:\.\d{1,3}){3})$/i.exec(text)?.[1] ?? null;
}

/**
 * The rate limiter's key for the address in `CF-Connecting-IP`. Senders in
 * one IPv6 /64 share a key; every IPv4 address has its own; a request with
 * no address, or one that cannot be read, shares one key with all the others
 * like it, so an odd header is never a way round the limit.
 */
export function senderKey(address: string | null): string {
	const text = address?.trim() ?? "";
	if (text === "") return "unknown";
	const prefix = prefix64(text);
	if (prefix !== null) return `${prefix}::/64`;
	const mapped = mappedIPv4(text);
	if (mapped !== null) return mapped;
	return /^\d{1,3}(\.\d{1,3}){3}$/.test(text) ? text : "unknown";
}
