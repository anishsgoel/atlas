// Drives the real stores with keystrokes, with only the native side faked.
import { afterEach, beforeEach, expect, mock, test } from "bun:test";
import { isObservable } from "mobx";

globalThis.__DEV__ = false;
globalThis.module = {};
const calls = [];
const listeners = {};
const file = (path, isFolder = false) => ({
	path,
	name: path.slice(path.lastIndexOf("/") + 1),
	isFolder,
	size: 1,
	modified: 1,
	created: 1,
	isHidden: false,
	score: 0.8,
});
const folders = {
	"/Users/me": [file("/Users/me/Documents", true), file("/Users/me/a.txt")],
	"/Users/me/Documents": [
		file("/Users/me/Documents/one.pdf"),
		file("/Users/me/Documents/two.pdf"),
	],
};
const fakes = {
	userName: () => "me",
	exists: () => true,
	readFile: () => null,
	writeFile: () => true,
	ls: () => [],
	OSVersion: 27,
	accentColor: "#000000",
	addListener: (name, callback) => {
		listeners[name] = [...(listeners[name] ?? []), callback];
		return { remove() {} };
	},
	hideWindow: () => {
		calls.push(["hideWindow"]);
		for (const callback of listeners.onHide ?? []) callback();
	},
	listFolder: async (path) => folders[path] ?? [],
	searchFiles: async (text, options) => {
		calls.push(["searchFiles", text, options.scope]);
		return [file("/Users/me/report.pdf"), file("/Users/me/Reports", true)];
	},
	describeFiles: async (paths) => paths.map((path) => file(path)),
	changeFiles: async (...args) => {
		calls.push(["changeFiles", ...args]);
		return ["/result"];
	},
	appsForFile: async () => [{ name: "Preview", path: "/Preview.app" }],
	getApplications: async () => [],
	hasFullDiskAccess: async () => false,
	getAccessibilityStatus: async () => true,
	getCalendarAuthorizationStatus: () => "denied",
	getWifiInfo: () => ({}),
	getCalendars: async () => [],
	getEvents: async () => [],
	indexPaths: async (paths) => calls.push(["indexPaths", paths]),
};
// MobX arrays and objects reach Swift as dictionaries and crash it
const nativeErrors = [];
const solNative = new Proxy(fakes, {
	get: (target, name) => {
		const value = target[name] ?? ((...args) => void calls.push([name, ...args]));
		if (typeof value !== "function") return value;
		return (...args) => {
			if (args.some((arg) => isObservable(arg))) nativeErrors.push(name);
			return value(...args);
		};
	},
});
afterEach(() => expect(nativeErrors.splice(0)).toEqual([]));
const component = () => null;
mock.module("lib/SolNative", () => ({ solNative }));
mock.module("../../src/lib/SolNative", () => ({ solNative }));
mock.module("assets", () => ({ Assets: {}, Icons: {} }));
mock.module("@sentry/react-native", () => ({ captureException() {} }));
mock.module("react-native-restart-newarch", () => ({ default: {} }));
// Imports ui.store in a circle, which only works with the app's bundler
mock.module("../../src/stores/systemPreferences", () => ({ systemPreferenceItems: [] }));
mock.module("components/FileIcon", () => ({ FileIcon: component }));
mock.module("components/Key", () => ({ Key: component }));
mock.module("components/SystemPreferencesIcon", () => ({ SystemPreferencesIcon: component }));
mock.module("widgets/settings/general", () => ({ isValidCustomSearchEngineUrl: () => true }));
mock.module("react-native", () => ({
	Appearance: { getColorScheme: () => "dark", addChangeListener: () => ({ remove() {} }) },
	Clipboard: { setString: (text) => calls.push(["setString", text]) },
	Linking: { openURL: async () => {} },
	Platform: { Version: "27.2" },
	Alert: {},
	LogBox: { ignoreLogs() {} },
	Image: component,
	Text: component,
	View: component,
	StyleSheet: { create: (styles) => styles },
}));

const { root } = await import("../../src/store.ts");
const { Widget } = await import("../../src/stores/ui.store.tsx");
const settle = () => new Promise((resolve) => setTimeout(resolve, 5));
await settle();
const startup = [...calls];
const { ui, files, keystroke, clipboard } = root;

const KEYS = { enter: 36, tab: 48, esc: 53, left: 123, right: 124, down: 125, up: 126, c: 8, n: 45, r: 15, z: 6, delete: 51 };
const press = async (name, modifiers = {}) => {
	await keystroke.keyDown({ keyCode: KEYS[name], meta: false, shift: false, alt: false, ...modifiers });
	await settle();
};
const type = async (text) => {
	ui.setQuery(text);
	await settle();
};
const called = (name) => calls.filter((call) => call[0] === name);
const meta = { meta: true };
const alt = { alt: true };

beforeEach(async () => {
	fakes.hideWindow();
	files.clearBuffer();
	ui.setFocus(Widget.SEARCH);
	await type("");
	calls.length = 0;
});

test("first launch registers shortcuts and default folders", () => {
	const hotkeys = startup.find((call) => call[0] === "updateHotkeys");
	expect(hotkeys[1].clipboard_manager).toBe("command+option+v");
	expect(startup.find((call) => call[0] === "indexPaths")[1]).toContain("/Users/me/Documents");
});

test("space opens file search with a quote, deleting it goes back", async () => {
	await type(" ");
	expect(ui.query).toBe("'");
	expect(ui.focusedWidget).toBe(Widget.FILE_SEARCH);
	await type("'report");
	expect(called("searchFiles").at(-1)).toEqual(["searchFiles", "report", "index"]);
	expect(files.files).toHaveLength(2);
	await type("");
	expect(ui.focusedWidget).toBe(Widget.SEARCH);
});

test("normal searches stay normal", async () => {
	await type("safari");
	expect(ui.focusedWidget).toBe(Widget.SEARCH);
	expect(called("searchFiles")).toHaveLength(0);
});

test("browse in and out of folders", async () => {
	await type("~/");
	expect(files.files.map((f) => f.name)).toEqual(["Documents", "a.txt"]);
	await press("enter");
	expect(ui.query).toBe("~/Documents/");
	expect(files.files).toHaveLength(2);
	await press("left");
	expect(ui.query).toBe("~/");
	await press("down", meta);
	expect(ui.query).toBe("~/Documents/");
	await press("enter");
	expect(called("performFileAction").at(-1)).toEqual(["performFileAction", "open", ["/Users/me/Documents/one.pdf"], ""]);
	expect(ui.query).toBe("");
	expect(ui.focusedWidget).toBe(Widget.SEARCH);
});

test("esc backs out one step at a time", async () => {
	await type("~/Documents/");
	await press("down");
	await press("tab");
	expect(files.mode).toBe("actions");
	await press("esc");
	expect([files.mode, ui.query, ui.selectedIndex]).toEqual(["list", "~/Documents/", 1]);
	await press("esc");
	expect([ui.focusedWidget, ui.query]).toEqual([Widget.SEARCH, ""]);
});

test("rename", async () => {
	await type("~/Documents/");
	await press("r", meta);
	expect(ui.query).toBe("one.pdf");
	await type(" ~new.pdf");
	await press("enter");
	expect(called("changeFiles")).toEqual([["changeFiles", "rename", ["/Users/me/Documents/one.pdf"], " ~new.pdf"]]);
	expect(ui.query).toBe("~/Documents/");
});

test("collect files, then move them", async () => {
	await type("~/Documents/");
	await press("down", alt);
	await press("down", alt);
	expect(files.buffer).toHaveLength(2);
	await press("right", alt);
	await type("move to");
	expect(files.actions[0].id).toBe("moveTo");
	await press("enter");
	expect(files.pending.paths).toHaveLength(2);
	await press("left");
	expect(files.files.map((f) => f.name)).toEqual(["Documents"]);
	await press("enter", meta);
	expect(called("changeFiles")).toEqual([
		["changeFiles", "move", ["/Users/me/Documents/one.pdf", "/Users/me/Documents/two.pdf"], "/Users/me"],
	]);
	expect(files.buffer).toHaveLength(0);
});

test("the selection stays in range when files disappear", async () => {
	await type("~/Documents/");
	await press("down");
	const original = folders["/Users/me/Documents"];
	folders["/Users/me/Documents"] = original.slice(0, 1);
	await press("z", meta);
	folders["/Users/me/Documents"] = original;
	expect(files.selected.name).toBe("one.pdf");
});

test("clicking opens, command-clicking reveals in Finder", async () => {
	await type("~/Documents/");
	files.click(1, true);
	await type("~/Documents/");
	files.click(1, false);
	await type("~/");
	files.click(0, true);
	expect(called("performFileAction").filter((call) => call[1] !== "updatePreview")).toEqual([
		["performFileAction", "reveal", ["/Users/me/Documents/two.pdf"], ""],
		["performFileAction", "open", ["/Users/me/Documents/two.pdf"], ""],
		["performFileAction", "reveal", ["/Users/me/Documents"], ""],
	]);
});

test("command-enter shows files and folders in Finder", async () => {
	for (const [query, path] of [["~/Documents/", "/Users/me/Documents/one.pdf"], ["~/", "/Users/me/Documents"]]) {
		await type(query);
		await press("enter", meta);
		expect(called("performFileAction").at(-1)).toEqual(["performFileAction", "reveal", [path], ""]);
	}
});

test("command-delete never touches files, and trashing can be cancelled", async () => {
	await type("'report");
	await press("delete", meta);
	await press("tab");
	await type("trash");
	await press("enter");
	await press("esc");
	expect(ui.confirmDialogShown).toBe(false);
	expect(called("changeFiles")).toHaveLength(0);
});

test("open with, trash, new folder and undo", async () => {
	await type("~/Documents/");
	await press("tab");
	await type("open with");
	await press("enter");
	expect(files.visibleApps).toHaveLength(1);
	await press("enter");
	expect(called("performFileAction").at(-1)).toEqual(["performFileAction", "openWith", ["/Users/me/Documents/one.pdf"], "/Preview.app"]);

	await type("~/Documents/");
	await press("tab");
	await type("trash");
	await press("enter");
	expect(called("changeFiles")).toHaveLength(0);
	expect(ui.confirmDialogShown).toBe(true);
	await press("enter");
	await press("n", { meta: true, shift: true });
	await type("New");
	await press("enter");
	await press("z", meta);
	expect(called("changeFiles").map((call) => call[1])).toEqual(["trash", "newFolder", "undo"]);
});

test("a slow older search can't replace newer results", async () => {
	const original = fakes.searchFiles;
	fakes.searchFiles = async (text) => {
		await new Promise((resolve) => setTimeout(resolve, text === "a" ? 40 : 1));
		return [file(`/${text}`)];
	};
	ui.setQuery("'a");
	ui.setQuery("'ab");
	await new Promise((resolve) => setTimeout(resolve, 60));
	fakes.searchFiles = original;
	expect(files.files.map((f) => f.name)).toEqual(["ab"]);
});

test("clipboard deletes the item you see while filtering", async () => {
	for (const text of ["alpha", "banana", "cherry"]) {
		clipboard.onTextCopied({ text, bundle: null });
		await settle();
	}
	ui.showClipboardManager();
	await type("alpha");
	await press("delete", { shift: true });
	expect(clipboard.items.map((item) => item.text)).toEqual(["cherry", "banana"]);
});
