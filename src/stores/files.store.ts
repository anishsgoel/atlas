import {
	arrangeFolder,
	browseQuery,
	FILE_SORTS,
	type FileEntry,
	type FileQuery,
	type FileSort,
	parentFolder,
	parseFileQuery,
	rankResults,
	shortenHome,
} from "lib/fileQuery";
import { solNative } from "lib/SolNative";
import {
	comparer,
	type IReactionDisposer,
	makeAutoObservable,
	reaction,
	runInAction,
	toJS,
} from "mobx";
import { Clipboard } from "react-native";
import type { IRootStore } from "store";
import { ItemType, Widget } from "./ui.store";

const HOME = `/Users/${solNative.userName()}`;
const MAX_RECENT = 40;

// "list" shows files. The others borrow the input until they finish.
type Mode = "list" | "actions" | "openWith" | "rename" | "newFolder";

export type FileAction = { id: string; name: string; keys?: string[] };

export type FilesStore = ReturnType<typeof createFilesStore>;

const plural = (paths: string[]) =>
	paths.length === 1
		? `“${paths[0].slice(paths[0].lastIndexOf("/") + 1)}”`
		: `${paths.length} items`;

const matches = (name: string, query: string) =>
	name.toLowerCase().includes(query.trim().toLowerCase());

export const createFilesStore = (root: IRootStore) => {
	let request = 0;
	const disposers: IReactionDisposer[] = [];

	const store = makeAutoObservable({
		mode: "list" as Mode,
		// What the last load returned, before filtering a browsed folder
		entries: [] as FileEntry[],
		error: null as string | null,
		sort: "name" as FileSort,
		showHidden: false,
		buffer: [] as string[],
		// Files waiting for a destination folder
		pending: null as { operation: "move" | "copy"; paths: string[] } | null,
		targets: [] as string[],
		savedQuery: "",
		savedIndex: 0,
		apps: [] as { name: string; path: string }[],
		reloads: 0,

		get isOpen(): boolean {
			return root.ui.focusedWidget === Widget.FILE_SEARCH;
		},
		get query(): FileQuery {
			return parseFileQuery(
				store.mode === "list" ? root.ui.query : store.savedQuery,
				HOME,
			);
		},
		get folder(): string | null {
			return store.query.type === "browse" ? store.query.folder : null;
		},
		get files(): FileEntry[] {
			const query = store.query;
			if (query.type === "browse") {
				const files = store.pending
					? store.entries.filter((entry) => entry.isFolder)
					: store.entries;
				return arrangeFolder(files, query.filter, store.sort);
			}
			return store.entries;
		},
		get selected(): FileEntry | undefined {
			return store.files[
				store.mode === "list" ? root.ui.selectedIndex : store.savedIndex
			];
		},
		get actions(): FileAction[] {
			const targets = store.targets;
			const single = targets.length === 1;
			const actions: (FileAction | false)[] = [
				{ id: "open", name: "Open", keys: ["⏎"] },
				{ id: "openWith", name: "Open With…" },
				{ id: "reveal", name: "Show in Finder", keys: ["⌘", "⏎"] },
				{ id: "preview", name: "Quick Look", keys: ["⌘", "Y"] },
				{ id: "copyFile", name: "Copy", keys: ["⌘", "C"] },
				{ id: "copyPath", name: "Copy Path", keys: ["⇧", "⌘", "C"] },
				{ id: "pastePath", name: "Paste Path into Front App" },
				{ id: "copyTo", name: "Copy to…" },
				{ id: "moveTo", name: "Move to…" },
				single && { id: "rename", name: "Rename…", keys: ["⌘", "R"] },
				{ id: "duplicate", name: "Duplicate" },
				{ id: "compress", name: "Compress" },
				single && { id: "browse", name: "Show in Its Folder" },
				single && { id: "terminal", name: "Open in Terminal" },
				{ id: "airdrop", name: "AirDrop" },
				{ id: "email", name: "Email" },
				{ id: "info", name: "Get Info" },
				{ id: "trash", name: "Move to Trash…" },
			];
			return actions.filter(
				(action): action is FileAction =>
					!!action && matches(action.name, root.ui.query),
			);
		},
		get visibleApps(): { name: string; path: string }[] {
			return store.apps.filter((app) => matches(app.name, root.ui.query));
		},
		get rowCount(): number {
			if (store.mode === "actions") return store.actions.length;
			if (store.mode === "openWith") return store.visibleApps.length;
			return store.mode === "list" ? store.files.length : 0;
		},

		get placeholder(): string {
			switch (store.mode) {
				case "actions":
					return `Actions for ${plural(store.targets)}`;
				case "openWith":
					return "Open with…";
				case "rename":
					return "New name";
				case "newFolder":
					return "Folder name";
				default:
					return "Search files…";
			}
		},

		shorten: (path: string) => shortenHome(path, HOME),

		load: async () => {
			const query = store.query;
			const current = ++request;
			root.ui.isLoading = true;
			let entries: FileEntry[] = [];
			let error: string | null = null;
			try {
				if (query.type === "browse") {
					entries = await solNative.listFolder(query.folder, store.showHidden);
				} else if (query.type === "recent") {
					const recent = Object.entries(toJS(root.ui.selectionTimestamps))
						.filter(([id]) => id.startsWith("/"))
						.sort((a, b) => b[1] - a[1])
						.slice(0, MAX_RECENT)
						.map(([id]) => id);
					entries = await solNative.describeFiles(recent);
				} else {
					// Without search folders there is no index, so ask Spotlight
					const useSpotlight =
						query.scope === "index" && root.ui.searchFolders.length === 0;
					if (useSpotlight || query.scope !== "index") {
						// Spotlight is slower, so wait for a pause in typing
						await new Promise<void>((resolve) => setTimeout(() => resolve(), 150));
						if (current !== request) return;
					}
					entries = await solNative.searchFiles(query.text, {
						scope: useSpotlight ? "name" : query.scope,
						kind: query.kind,
						extensions: query.extensions,
					});
					entries = rankResults(entries, root.ui.frequencies);
				}
			} catch (e: any) {
				error = e?.message ?? "Could not read this folder";
			}
			// A newer request replaced this one
			if (current !== request) return;
			runInAction(() => {
				store.entries = entries;
				store.error = error;
				root.ui.isLoading = false;
				if (store.mode === "list") store.move(0);
			});
		},

		browse: (folder: string) => {
			root.ui.setQuery(browseQuery(folder, HOME));
		},
		goUp: () => {
			if (store.folder) {
				store.browse(parentFolder(store.folder));
			} else if (store.selected) {
				store.browse(parentFolder(store.selected.path));
			}
		},
		enterFolder: () => {
			if (store.selected?.isFolder) {
				store.remember(store.selected.path);
				store.browse(store.selected.path);
			}
		},
		remember: (path: string) => {
			root.ui.recordItemSelection({
				id: path,
				name: path,
				type: ItemType.FILE,
			});
		},
		move: (step: number) => {
			root.ui.selectedIndex = Math.max(
				0,
				Math.min(store.rowCount - 1, root.ui.selectedIndex + step),
			);
		},

		toggleBuffered: (path: string) => {
			store.buffer = store.buffer.includes(path)
				? store.buffer.filter((item) => item !== path)
				: [...store.buffer, path];
		},
		clearBuffer: () => {
			store.buffer = [];
		},

		borrowInput: (mode: Mode, text = "") => {
			if (store.mode === "list") {
				store.savedQuery = root.ui.query;
				store.savedIndex = root.ui.selectedIndex;
			}
			store.mode = mode;
			root.ui.setQuery(text);
		},
		returnInput: () => {
			if (store.mode === "list") return;
			store.mode = "list";
			root.ui.setQuery(store.savedQuery);
			root.ui.selectedIndex = store.savedIndex;
		},
		showActions: (paths: string[]) => {
			if (paths.length === 0 || store.pending) return;
			store.targets = paths;
			store.borrowInput("actions");
		},

		change: async (
			operation: string,
			paths: string[],
			argument: string,
			done: (result: string[]) => string,
		) => {
			root.ui.isLoading = true;
			try {
				// A MobX array would reach Swift as a dictionary and crash the app
				const result = await solNative.changeFiles(
					operation,
					toJS(paths),
					argument,
				);
				solNative.showToast(`${done(result as string[])} · ⌘Z to undo`, "success");
				runInAction(() => {
					store.buffer = store.buffer.filter((path) => !paths.includes(path));
				});
			} catch (e: any) {
				solNative.showToast(e?.message ?? "Something went wrong", "error");
			} finally {
				runInAction(() => {
					root.ui.isLoading = false;
					// Also after an error, since some files may have changed
					store.reloads += 1;
				});
			}
		},
		undo: async () => {
			try {
				const message = await solNative.changeFiles("undo", [], "");
				solNative.showToast((message as string) ?? "Nothing to undo", "success");
			} catch (e: any) {
				solNative.showToast(e?.message ?? "Could not undo", "error");
			}
			runInAction(() => {
				store.reloads += 1;
			});
		},

		// Hands files to macOS and closes the window
		handOff: (action: string, paths: string[], argument = "") => {
			paths.forEach(store.remember);
			store.buffer = store.buffer.filter((path) => !paths.includes(path));
			solNative.hideWindow();
			solNative.performFileAction(action, toJS(paths), argument);
		},
		open: () => {
			const file = store.selected;
			if (!file) return;
			if (file.isFolder) {
				store.enterFolder();
			} else {
				store.handOff("open", [file.path]);
			}
		},
		copyPaths: (paths: string[]) => {
			Clipboard.setString(paths.join("\n"));
			solNative.showToast("Path copied", "success");
		},
		copyFiles: (paths: string[]) => {
			solNative.performFileAction("copy", paths, "");
			solNative.showToast(`Copied ${plural(paths)}`, "success");
		},
		// Always asks first. There is deliberately no shortcut for this, since
		// command-delete is how people clear what they typed.
		trash: (paths: string[]) => {
			void root.ui.confirm(`Move ${plural(paths)} to the Trash?`, () =>
				store.change(
					"trash",
					paths,
					"",
					() => `Moved ${plural(paths)} to the Trash`,
				),
			);
		},
		pickDestination: (operation: "move" | "copy", paths: string[]) => {
			store.pending = { operation, paths };
			store.browse(parentFolder(paths[0]));
		},
		confirmDestination: () => {
			const { pending, folder } = store;
			if (!pending || !folder) return;
			store.pending = null;
			const verb = pending.operation === "move" ? "Moved" : "Copied";
			void store.change(
				pending.operation,
				pending.paths,
				folder,
				() => `${verb} ${plural(pending.paths)} to ${store.shorten(folder)}`,
			);
		},
		startRename: (path: string) => {
			store.targets = [path];
			store.borrowInput("rename", path.slice(path.lastIndexOf("/") + 1));
		},
		submitName: () => {
			const name = root.ui.query;
			const { mode, folder } = store;
			const target = store.targets[0];
			store.returnInput();
			if (mode === "rename") {
				void store.change("rename", [target], name, () => `Renamed to “${name}”`);
			} else if (folder) {
				void store.change(
					"newFolder",
					[folder],
					name,
					() => `Created “${name}”`,
				);
			}
		},
		runAction: async (id: string) => {
			const paths = toJS(store.targets);
			if (id === "openWith") {
				const apps = await solNative.appsForFile(paths[0]);
				runInAction(() => {
					store.apps = apps;
					store.borrowInput("openWith");
				});
				return;
			}

			store.returnInput();
			switch (id) {
				case "open":
				case "reveal":
				case "airdrop":
				case "email":
				case "info":
					store.handOff(id, paths);
					break;
				case "terminal": {
					const [entry] = await solNative.describeFiles(paths);
					if (entry) {
						store.handOff("terminal", [
							entry.isFolder ? entry.path : parentFolder(entry.path),
						]);
					}
					break;
				}
				case "preview":
					solNative.performFileAction("togglePreview", paths, "");
					break;
				case "copyFile":
					store.copyFiles(paths);
					break;
				case "copyPath":
					store.copyPaths(paths);
					break;
				case "pastePath":
					solNative.pasteToFrontmostApp(paths.join("\n"));
					break;
				case "copyTo":
					store.pickDestination("copy", paths);
					break;
				case "moveTo":
					store.pickDestination("move", paths);
					break;
				case "rename":
					store.startRename(paths[0]);
					break;
				case "browse":
					store.browse(parentFolder(paths[0]));
					break;
				case "duplicate":
					void store.change(
						"duplicate",
						paths,
						"",
						() => `Duplicated ${plural(paths)}`,
					);
					break;
				case "compress":
					void store.change(
						"compress",
						paths,
						"",
						(result) => `Created ${plural(result)}`,
					);
					break;
				case "trash":
					store.trash(paths);
					break;
			}
		},
		submit: () => {
			const index = root.ui.selectedIndex;
			if (store.mode === "actions") {
				const action = store.actions[index];
				if (action) void store.runAction(action.id);
			} else if (store.mode === "openWith") {
				const app = store.visibleApps[index];
				if (app) {
					const paths = toJS(store.targets);
					store.returnInput();
					store.handOff("openWith", paths, app.path);
				}
			} else if (store.mode === "list") {
				store.open();
			} else {
				store.submitName();
			}
		},

		click: (index: number, meta: boolean) => {
			root.ui.selectedIndex = index;
			if (meta && store.mode === "list" && !store.pending && store.selected) {
				store.handOff("reveal", [store.selected.path]);
			} else {
				store.submit();
			}
		},

		/** Returns true when the key was used and nothing else should see it. */
		handleKey: (key: {
			keyCode: number;
			meta: boolean;
			shift: boolean;
			alt?: boolean;
		}): boolean => {
			const { keyCode, meta, shift, alt } = key;
			const inList = store.mode === "list";

			// Leave these modes, or a destination choice, before leaving the browser
			if (keyCode === 53) {
				if (!inList) {
					store.returnInput();
					return true;
				}
				if (store.pending) {
					store.pending = null;
					return true;
				}
				return false;
			}
			if (!inList) {
				if (keyCode === 36) store.submit();
				else if (keyCode === 48 && store.mode === "actions") store.returnInput();
				else if (keyCode === 125) store.move(1);
				else if (keyCode === 126) store.move(-1);
				else return false;
				return true;
			}

			const file = store.selected;
			const { pending } = store;
			switch (keyCode) {
				case 36: // enter
					if (pending) {
						if (meta) store.confirmDestination();
						else store.enterFolder();
					} else if (file && (meta || shift)) {
						store.handOff("reveal", [file.path]);
					} else {
						store.open();
					}
					return true;
				case 124: // right
					if (alt) {
						store.showActions(
							store.buffer.length ? toJS(store.buffer) : file ? [file.path] : [],
						);
					} else if (file?.isFolder) {
						store.enterFolder();
					} else if (file) {
						store.showActions([file.path]);
					}
					return true;
				case 123: // left
					if (alt) store.buffer = store.buffer.slice(0, -1);
					else store.goUp();
					return true;
				case 125: // down
					if (meta) {
						store.enterFolder();
					} else {
						if (alt && file && !store.buffer.includes(file.path)) {
							store.toggleBuffered(file.path);
						}
						store.move(1);
					}
					return true;
				case 126: // up
					if (meta) store.goUp();
					else if (alt) file && store.toggleBuffered(file.path);
					else store.move(-1);
					return true;
				case 48: // tab
					if (file) store.showActions([file.path]);
					return true;
			}

			if (!meta) return false;
			switch (keyCode) {
				case 1: // s
					store.sort =
						FILE_SORTS[(FILE_SORTS.indexOf(store.sort) + 1) % FILE_SORTS.length];
					return true;
				case 47: // .
					if (shift) store.showHidden = !store.showHidden;
					return true;
				case 16: // y
					if (file) {
						solNative.performFileAction("togglePreview", [file.path], "");
					}
					return true;
				case 8: // c
					if (file && shift) store.copyPaths([file.path]);
					else if (file) store.copyFiles([file.path]);
					return true;
				case 6: // z
					void store.undo();
					return true;
				case 15: // r
					if (file && !pending) store.startRename(file.path);
					return true;
				case 45: // n
					if (shift && store.folder) store.borrowInput("newFolder");
					return true;
			}
			return false;
		},

		reset: () => {
			request += 1;
			store.mode = "list";
			store.pending = null;
			store.entries = [];
			store.error = null;
			root.ui.isLoading = false;
		},
		cleanUp: () => {
			for (const dispose of disposers) dispose();
		},
	});

	disposers.push(
		// Folders load at once and are then filtered in memory
		reaction(
			() =>
				store.isOpen && {
					source: store.folder ?? store.query,
					showHidden: store.showHidden,
					reloads: store.reloads,
				},
			(open) => {
				if (open) void store.load();
			},
			{ equals: comparer.structural },
		),
		reaction(
			() => store.isOpen,
			(open) => {
				if (!open) store.reset();
			},
		),
		reaction(
			() => {
				const query = store.query;
				const inList = store.mode === "list";
				return {
					open: store.isOpen,
					left: inList && query.type === "browse" && query.filter === "",
					right: inList,
				};
			},
			({ open, left, right }) =>
				solNative.setFileBrowserKeys(open, left, right),
			{ equals: comparer.structural },
		),
		// Quick Look follows the selection
		reaction(
			() => (store.isOpen ? store.selected?.path : undefined),
			(path) => {
				if (path) solNative.performFileAction("updatePreview", [path], "");
			},
		),
	);

	return store;
};
