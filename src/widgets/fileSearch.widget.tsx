import { LegendList, type LegendListRef } from "@legendapp/list/react-native";
import clsx from "clsx";
import { FileIcon } from "components/FileIcon";
import { Key } from "components/Key";
import { LoadingBar } from "components/LoadingBar";
import { type FileEntry, parentFolder } from "lib/fileQuery";
import { DateTime } from "luxon";
import { observer } from "mobx-react-lite";
import prettyBytes from "pretty-bytes";
import { type FC, type ReactNode, useEffect, useRef } from "react";
import { StyleSheet, Text, TouchableOpacity, View } from "react-native";
import { useStore } from "store";
import type { FileAction } from "stores/files.store";

type App = { name: string; path: string };
type Row = FileEntry | FileAction | App;

const Hint: FC<{ label: string; keys: string[]; primary?: boolean }> = ({
	label,
	keys,
	primary,
}) => (
	<View className="flex-row items-center gap-1 ml-3">
		<Text className="text-xs darker-text mr-1">{label}</Text>
		{keys.map((key) => (
			<Key key={key} symbol={key} primary={primary} />
		))}
	</View>
);

const RowFrame: FC<{ index: number; children: ReactNode }> = observer(
	({ index, children }) => {
		const store = useStore();
		return (
			<TouchableOpacity
				onPress={(event) =>
					store.files.click(
						index,
						!!(event.nativeEvent as { metaKey?: boolean }).metaKey,
					)
				}
			>
				<View
					className={clsx("flex-row items-center px-3 h-11 rounded-xl gap-3", {
						"bg-accent": index === store.ui.selectedIndex,
					})}
				>
					{children}
				</View>
			</TouchableOpacity>
		);
	},
);

const FileRow = observer(({ file, index }: { file: FileEntry; index: number }) => {
	const store = useStore();
	const { files } = store;
	const isActive = index === store.ui.selectedIndex;
	const isBuffered = files.buffer.includes(file.path);
	const details = [
		!file.isFolder && file.size > 0 ? prettyBytes(file.size) : null,
		file.modified > 0
			? DateTime.fromSeconds(file.modified).toLocaleString(DateTime.DATE_MED)
			: null,
	].filter(Boolean);

	return (
		<RowFrame index={index}>
			<FileIcon url={file.path} className="w-6 h-6" />
			<View className="flex-1">
				<Text
					numberOfLines={1}
					className={clsx("text", {
						"text-white": isActive,
						"opacity-60": file.isHidden,
					})}
				>
					{file.name}
				</Text>
				{files.folder == null && (
					<Text
						numberOfLines={1}
						ellipsizeMode="middle"
						className={clsx("text-xxs darker-text", {
							"text-white dark:text-neutral-200": isActive,
						})}
					>
						{files.shorten(parentFolder(file.path))}
					</Text>
				)}
			</View>
			<Text
				className={clsx("text-xs darker-text", {
					"text-white dark:text-neutral-200": isActive,
				})}
			>
				{details.join("  ·  ")}
			</Text>
			{isBuffered && <Text className="text-xs">✓</Text>}
			{file.isFolder && <Text className="darker-text">›</Text>}
		</RowFrame>
	);
});

const renderRow = ({ item, index }: { item: Row; index: number }) => {
	if ("isFolder" in item) {
		return <FileRow file={item} index={index} />;
	}
	if ("path" in item) {
		return (
			<RowFrame index={index}>
				<FileIcon url={item.path} className="w-6 h-6" />
				<Text className="text flex-1">{item.name}</Text>
			</RowFrame>
		);
	}
	return (
		<RowFrame index={index}>
			<Text className="text flex-1">{item.name}</Text>
			{item.keys?.map((key) => (
				<Key key={key} symbol={key} />
			))}
		</RowFrame>
	);
};

const Footer = observer(() => {
	const { files } = useStore();
	if (files.pending) {
		const verb = files.pending.operation === "move" ? "Move" : "Copy";
		return (
			<>
				<Hint label="Cancel" keys={["esc"]} />
				<Hint label="Open folder" keys={["⏎"]} />
				<Hint label={`${verb} here`} keys={["⌘", "⏎"]} primary />
			</>
		);
	}
	if (files.mode === "rename" || files.mode === "newFolder") {
		return (
			<>
				<Hint label="Cancel" keys={["esc"]} />
				<Hint label="Save" keys={["⏎"]} primary />
			</>
		);
	}
	if (files.mode !== "list") {
		return (
			<>
				<Hint label="Back" keys={["esc"]} />
				<Hint label="Choose" keys={["⏎"]} primary />
			</>
		);
	}
	return (
		<>
			{files.buffer.length > 0 && (
				<Hint label={`${files.buffer.length} collected`} keys={["⌥", "→"]} />
			)}
			<Hint label="Quick Look" keys={["⌘", "Y"]} />
			<Hint label="Actions" keys={["⇥"]} />
			<Hint label="Show in Finder" keys={["⌘", "⏎"]} />
			<Hint label="Open" keys={["⏎"]} primary />
		</>
	);
});

export const FileBrowser: FC = observer(() => {
	const store = useStore();
	const { files } = store;
	const { selectedIndex } = store.ui;
	const listRef = useRef<LegendListRef | null>(null);

	const rows: Row[] =
		files.mode === "actions"
			? files.actions
			: files.mode === "openWith"
				? files.visibleApps
				: files.mode === "list"
					? files.files
					: [];

	useEffect(() => {
		if (selectedIndex < rows.length) {
			listRef.current?.scrollToIndex({ index: selectedIndex, viewOffset: 80 });
		}
	}, [rows.length, selectedIndex]);

	let empty = "No files found";
	if (files.error) empty = files.error;
	else if (files.mode === "rename") empty = "Type a new name";
	else if (files.mode === "newFolder") empty = "Name the new folder";
	else if (store.ui.isLoading) empty = "";
	else if (files.query.type === "recent") {
		empty = "Type to search files, or ~ to browse your home folder";
	}

	return (
		<View className="flex-1">
			<LoadingBar />
			<LegendList
				// Row layouts differ per mode, so don't recycle across them
				key={files.mode}
				ref={listRef}
				data={rows}
				// Rows read the selection and buffer themselves
				keyExtractor={(item: Row) => ("path" in item ? item.path : item.id)}
				renderItem={renderRow}
				style={STYLES.list}
				contentContainerStyle={STYLES.content}
				showsVerticalScrollIndicator={false}
				maintainVisibleContentPosition={false}
				ListEmptyComponent={
					<View className="flex-1 items-center justify-center p-6">
						<Text className="darker-text text-sm text-center">{empty}</Text>
					</View>
				}
			/>
			<View className="py-2 px-4 flex-row items-center subBg border-t border-color">
				<Text
					numberOfLines={1}
					ellipsizeMode="middle"
					className="text-xs darker-text flex-1"
				>
					{files.folder != null
						? `${files.shorten(files.folder)}  ·  by ${files.sort}`
						: ""}
				</Text>
				<Footer />
			</View>
		</View>
	);
});

const STYLES = StyleSheet.create({
	list: { flex: 1 },
	content: { flexGrow: 1, paddingHorizontal: 8, paddingVertical: 6 },
});
