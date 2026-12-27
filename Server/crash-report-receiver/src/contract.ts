// The request contract, shared with the app (issue #750,
// App/Sources/Diagnostics/CrashReportSender.swift). Change the two together.
//
// Lengths are counted in UTF-16 code units, which is what a JavaScript
// string's `length` is and what the app counts before it sends.

export const LIMITS = {
	schema: 1,
	maxNameLength: 80,
	maxNoteLength: 2000,
	maxReportLength: 16_000,
	maxBodyBytes: 32 * 1024,
} as const;

/** The report's first line, which `CrashReportText.firstLine` writes. */
export const REPORT_FIRST_LINE = "Waddle crash report";

export interface CrashReport {
	schema: 1;
	/** Trimmed. */
	name: string;
	note: string;
	report: string;
}

const MEMBERS = new Set(["schema", "name", "note", "report"]);

/**
 * The report in `body`, or null when the body is anything but exactly what
 * the app sends: JSON text in UTF-8 holding one object with the four members
 * and no other, each of its type and within its limit.
 *
 * An unknown member is refused, not ignored, so the app cannot start sending
 * more without this side being changed on purpose.
 */
export function parseCrashReport(body: Uint8Array): CrashReport | null {
	let value: unknown;
	try {
		value = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body));
	} catch {
		return null;
	}
	if (typeof value !== "object" || value === null || Array.isArray(value)) return null;

	const keys = Object.keys(value);
	if (keys.length !== MEMBERS.size || !keys.every((key) => MEMBERS.has(key))) return null;
	const { schema, name, note, report } = value as Record<string, unknown>;

	if (schema !== LIMITS.schema) return null;
	if (typeof name !== "string" || typeof note !== "string" || typeof report !== "string") return null;
	// A lone surrogate is not text. The app cannot send one, and a
	// destination may refuse it for ever, which the app would see as a
	// report that never sends.
	if (!name.isWellFormed() || !note.isWellFormed() || !report.isWellFormed()) return null;

	const trimmed = name.trim();
	if (trimmed.length < 1 || trimmed.length > LIMITS.maxNameLength) return null;
	if (note.length > LIMITS.maxNoteLength) return null;
	if (report.length < 1 || report.length > LIMITS.maxReportLength) return null;
	if (report !== REPORT_FIRST_LINE && !report.startsWith(`${REPORT_FIRST_LINE}\n`)) return null;

	return { schema: LIMITS.schema, name: trimmed, note, report };
}
