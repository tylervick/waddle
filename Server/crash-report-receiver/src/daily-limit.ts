// The count of reports forwarded today: the second, global limit, which
// protects the destination from a flood that comes from many addresses.
//
// A Durable Object because the count has to be one number checked and raised
// in one step wherever the request landed. It stores a date and a number, and
// is never told anything about a report or its sender.

import { DurableObject } from "cloudflare:workers";

interface Stored {
	day: string;
	count: number;
}

export class DailyCounter extends DurableObject {
	/** Takes one of `day`'s `limit` slots. False when they are gone. A slot
	 * is not given back when the forward then fails: while the destination
	 * is refusing, the limit is also what stops this Worker from knocking on
	 * it without end. */
	async take(day: string, limit: number): Promise<boolean> {
		const stored = await this.ctx.storage.get<Stored>("forwarded");
		const count = stored?.day === day ? stored.count : 0;
		if (count >= limit) return false;
		await this.ctx.storage.put<Stored>("forwarded", { day, count: count + 1 });
		return true;
	}
}

/** The UTC date a moment falls on, which names the day being counted. */
export function dayOf(now: Date): string {
	return now.toISOString().slice(0, 10);
}

/** The configured limit, or 0 (nothing is forwarded) when it is not a whole
 * number: a limit that cannot be read must not become no limit. */
export function dailyLimit(configured: string | undefined): number {
	return configured !== undefined && /^\d{1,9}$/.test(configured) ? Number(configured) : 0;
}
