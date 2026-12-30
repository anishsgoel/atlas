import { expect, test } from "bun:test";
import {
	arrangeFolder,
	browseQuery,
	matchRank,
	parseFileQuery,
	rankResults,
	toFileQuery,
} from "./fileQuery";

const home = "/Users/me";
const parse = (query) => parseFileQuery(query, home);
const entry = (name, extra = {}) => ({
	name,
	path: `/x/${name}`,
	isFolder: false,
	size: 0,
	modified: 0,
	created: 0,
	isHidden: false,
	score: 0,
	...extra,
});

test("a leading space becomes a quote", () => {
	expect(toFileQuery(" ")).toBe("'");
	expect(toFileQuery(" report")).toBe("'report");
	expect(toFileQuery("'report")).toBe("'report");
	expect(toFileQuery("~")).toBe("~");
	expect(toFileQuery("report")).toBeNull();
	expect(toFileQuery("")).toBeNull();
});

test("search queries", () => {
	expect(parse("'")).toEqual({ type: "recent" });
	expect(parse("'tax 2025 .pdf")).toEqual({
		type: "search",
		scope: "index",
		text: "tax 2025",
		kind: undefined,
		extensions: ["pdf"],
	});
	expect(parse("'in:hello world")).toMatchObject({
		scope: "contents",
		text: "hello world",
	});
	expect(parse("'tag:red kind:folder")).toMatchObject({
		scope: "tags",
		text: "red",
		kind: "folder",
	});
	expect(parse("'.pdf")).toMatchObject({ text: "", extensions: ["pdf"] });
	expect(parse("'in:")).toEqual({ type: "recent" });
});

test("browse queries", () => {
	const browse = (folder, filter) => ({ type: "browse", folder, filter });
	expect(parse("~")).toEqual(browse(home, ""));
	expect(parse("~/")).toEqual(browse(home, ""));
	expect(parse("~/Doc")).toEqual(browse(home, "Doc"));
	expect(parse("~/My Docs/a b")).toEqual(browse(`${home}/My Docs`, "a b"));
	expect(parse("/")).toEqual(browse("/", ""));
	expect(parse("/App")).toEqual(browse("/", "App"));
	expect(parse("'~/Doc")).toEqual(browse(home, "Doc"));
	expect(browseQuery(home, home)).toBe("~/");
	expect(browseQuery("/", home)).toBe("/");
	expect(browseQuery("/Users/meow", home)).toBe("/Users/meow/");
});

test("matching and sorting", () => {
	expect(matchRank("Résumé.pdf", "resu")).toBe(0);
	expect(matchRank("My Report", "rep")).toBe(1);
	expect(matchRank("unreported", "rep")).toBe(2);
	expect(matchRank("Quarterly", "qtly")).toBe(3);
	expect(matchRank("abc", "xyz")).toBeNull();

	const names = (list) => list.map((item) => item.name);
	const files = [
		entry("b10.txt", { modified: 1 }),
		entry("b2.txt", { modified: 3, size: 9 }),
		entry("zed", { isFolder: true, modified: 2 }),
	];
	expect(names(arrangeFolder(files, "", "name"))).toEqual([
		"zed",
		"b2.txt",
		"b10.txt",
	]);
	expect(names(arrangeFolder(files, "", "modified"))).toEqual([
		"b2.txt",
		"zed",
		"b10.txt",
	]);
	expect(names(arrangeFolder(files, "b1", "name"))).toEqual(["b10.txt"]);
});

test("frequent files move up among similar matches only", () => {
	const files = [
		entry("best", { score: 0.98 }),
		entry("good", { score: 0.75 }),
		entry("used", { score: 0.7 }),
	];
	expect(rankResults(files, { "/x/used": 50 }).map((f) => f.name)).toEqual([
		"best",
		"used",
		"good",
	]);
});
