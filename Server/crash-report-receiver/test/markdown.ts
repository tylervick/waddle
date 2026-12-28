// Just enough of CommonMark to say what GitHub would treat as live text in an
// issue body: everything outside fenced code blocks and code spans. Written
// apart from src/github-issue.ts on purpose, from the spec's rules and not
// from what that file emits, so the tests ask "is this text inert?" and not
// "did the renderer do what the renderer does?".

/** The parts of `markdown` that are not code. */
export function liveText(markdown: string): string {
	const live: string[] = [];
	let fence: number | null = null;
	// A line ends at LF, CRLF or a lone CR.
	for (const line of markdown.split(/\r\n|\r|\n/)) {
		if (fence !== null) {
			// Closed by a run of at least as many backticks, alone on a line.
			if (new RegExp(`^ {0,3}\`{${fence},}[ \\t]*$`).test(line)) fence = null;
			continue;
		}
		// Opened by three or more backticks with no backtick after them.
		const opening = /^ {0,3}(`{3,})[^`]*$/.exec(line);
		if (opening) {
			fence = opening[1]!.length;
			continue;
		}
		live.push(withoutCodeSpans(line));
	}
	return live.join("\n");
}

/** The code inside the first fenced block of `markdown`. */
export function firstFencedBlock(markdown: string): string | null {
	const lines = markdown.split(/\r\n|\r|\n/);
	const start = lines.findIndex((line) => /^ {0,3}`{3,}[^`]*$/.test(line));
	if (start < 0) return null;
	const length = /`+/.exec(lines[start]!)![0].length;
	const rest = lines.slice(start + 1);
	const end = rest.findIndex((line) => new RegExp(`^ {0,3}\`{${length},}[ \\t]*$`).test(line));
	return (end < 0 ? rest : rest.slice(0, end)).join("\n");
}

/** A code span opens at a run of N backticks and closes at the next run of
 * exactly N; a run with no partner is literal text. */
function withoutCodeSpans(line: string): string {
	let out = "";
	let i = 0;
	while (i < line.length) {
		if (line[i] !== "`") {
			out += line[i];
			i += 1;
			continue;
		}
		let n = 0;
		while (line[i + n] === "`") n += 1;
		let j = i + n;
		let close = -1;
		while (j < line.length) {
			if (line[j] !== "`") {
				j += 1;
				continue;
			}
			let m = 0;
			while (line[j + m] === "`") m += 1;
			if (m === n) {
				close = j;
				break;
			}
			j += m;
		}
		if (close < 0) {
			out += line.slice(i, i + n);
			i += n;
		} else {
			i = close + n;
		}
	}
	return out;
}
