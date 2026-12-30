// Text rules of the file browser. The input is the only source of truth:
//   'report          search file names (type a second space to start)
//   'in:invoice      search file contents, 'tag:red searches Finder tags
//   'report .pdf     only that extension, kind:folder or kind:file also work
//   ~/Documents/rep  browse a folder and filter it

export type FileEntry = {
	path: string;
	name: string;
	isFolder: boolean;
	size: number;
	modified: number;
	created: number;
	isHidden: boolean;
	score: number;
};

export type FileSort = "name" | "modified" | "size" | "kind";
export const FILE_SORTS: FileSort[] = ["name", "modified", "size", "kind"];

export type FileQuery =
	| { type: "recent" }
	| { type: "browse"; folder: string; filter: string }
	| {
			type: "search";
			scope: "index" | "contents" | "tags";
			text: string;
			kind?: "folder" | "file";
			extensions: string[];
	  };

export const FILE_PREFIX = "'";

/** The file query for something typed into the main bar, or null if it isn't one. */
export function toFileQuery(text: string): string | null {
	if (text.startsWith(" ")) {
		return FILE_PREFIX + text.trimStart();
	}
	return /^['~/]/.test(text) ? text : null;
}

export function parseFileQuery(query: string, home: string): FileQuery {
	const text = query.replace(/^'\s*/, "");

	if (/^[~/]/.test(text)) {
		const path = expandHome(text, home);
		// A bare "~" means the home folder itself
		const split = text === "~" ? path.length : path.lastIndexOf("/");
		return {
			type: "browse",
			folder: path.slice(0, split) || "/",
			filter: path.slice(split + 1),
		};
	}

	let scope: "index" | "contents" | "tags" = "index";
	let rest = text;
	const prefix = /^(in|tags?):\s*/i.exec(text);
	if (prefix) {
		scope = prefix[1].toLowerCase() === "in" ? "contents" : "tags";
		rest = text.slice(prefix[0].length);
	}

	let kind: "folder" | "file" | undefined;
	const extensions: string[] = [];
	const words = rest.split(/\s+/).filter((word) => {
		const kindMatch = /^kind:(folder|file)$/i.exec(word);
		if (kindMatch) {
			kind = kindMatch[1].toLowerCase() as "folder" | "file";
			return false;
		}
		const extension = /^(?:\.|ext:)([a-z0-9]+)$/i.exec(word);
		if (extension) {
			extensions.push(extension[1].toLowerCase());
			return false;
		}
		return word !== "";
	});

	if (words.length === 0 && extensions.length === 0) {
		return { type: "recent" };
	}
	return { type: "search", scope, text: words.join(" "), kind, extensions };
}

export function expandHome(path: string, home: string) {
	return path === "~" || path.startsWith("~/") ? home + path.slice(1) : path;
}

export function shortenHome(path: string, home: string) {
	return path === home || path.startsWith(`${home}/`)
		? `~${path.slice(home.length)}`
		: path;
}

export function parentFolder(path: string) {
	return path.slice(0, path.lastIndexOf("/")) || "/";
}

/** Input text that browses `folder`. */
export function browseQuery(folder: string, home: string) {
	const short = shortenHome(folder, home);
	return short.endsWith("/") ? short : `${short}/`;
}

const fold = (text: string) =>
	text
		.normalize("NFD")
		.replace(/[\u0300-\u036f]/g, "")
		.toLowerCase();

/** 0 is the best match, null is no match. */
export function matchRank(name: string, filter: string): number | null {
	const text = fold(name);
	const words = fold(filter).split(/\s+/).filter(Boolean);
	if (text.startsWith(words.join(" "))) return 0;
	if (words.every((word) => text.includes(word))) {
		return words.every((word) =>
			text.split(/[^\p{L}\p{N}]+/u).some((part) => part.startsWith(word)),
		)
			? 1
			: 2;
	}
	let position = 0;
	for (const character of words.join("")) {
		position = text.indexOf(character, position) + 1;
		if (position === 0) return null;
	}
	return 3;
}

const extensionOf = (name: string) =>
	name.lastIndexOf(".") > 0 ? name.slice(name.lastIndexOf(".") + 1) : "";

export function arrangeFolder(
	entries: FileEntry[],
	filter: string,
	sort: FileSort,
): FileEntry[] {
	const byName = (a: FileEntry, b: FileEntry) =>
		a.name.localeCompare(b.name, undefined, {
			numeric: true,
			sensitivity: "base",
		});
	const compare = (a: FileEntry, b: FileEntry) => {
		if (sort === "modified") return b.modified - a.modified || byName(a, b);
		if (a.isFolder !== b.isFolder) return a.isFolder ? -1 : 1;
		if (sort === "size") return b.size - a.size || byName(a, b);
		if (sort === "kind") {
			return (
				extensionOf(a.name).localeCompare(extensionOf(b.name)) || byName(a, b)
			);
		}
		return byName(a, b);
	};

	return entries
		.map((entry) => ({ entry, rank: filter ? matchRank(entry.name, filter) : 0 }))
		.filter((item) => item.rank !== null)
		.sort(
			(a, b) =>
				(a.rank as number) - (b.rank as number) || compare(a.entry, b.entry),
		)
		.map((item) => item.entry);
}

/** Files opened often move up, but never past a clearly better name match. */
export function rankResults(
	entries: FileEntry[],
	openCounts: Record<string, number>,
): FileEntry[] {
	const score = (entry: FileEntry) =>
		entry.score + Math.min(openCounts[entry.path] ?? 0, 5) * 0.03;
	return [...entries].sort((a, b) => score(b) - score(a));
}
