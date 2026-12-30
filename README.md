<div align="center">
  <img src="macos/sol-macOS/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="128" alt="Atlas icon: a globe on a dark tile" />
  <h1>Atlas</h1>
  <p><strong>A keyboard launcher for macOS with a full file browser built in.</strong></p>
  <p>
    <a href="https://github.com/anishsgoel/atlas/actions/workflows/tests.yml"><img src="https://github.com/anishsgoel/atlas/actions/workflows/tests.yml/badge.svg?branch=main" alt="Test status" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14 or later" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-black" alt="MIT license" /></a>
  </p>
</div>

Atlas finds, previews and organizes files without leaving the keyboard. It is a personal fork of [Sol](https://github.com/ospfranco/sol) by Oscar Franco, which provides the launcher it is built on.

## What Atlas adds to Sol

- **File browser.** Search by name with typo tolerance, search by contents or Finder tag, or walk through folders with the arrow keys.
- **File actions.** Quick Look, Open With, rename, move, copy, duplicate, AirDrop and more, for one file or several.
- **Careful by design.** Nothing is ever overwritten, the last change can be undone, and moving to the Trash always asks first.
- **Its own file index.** A SQLite index that follows changes on disk and stays on your Mac.
- **Granola command.** Start a new [Granola](https://www.granola.ai) meeting note from the launcher.
- **Fixes.** Shortcuts work from the first launch, and clipboard history skips items that password managers mark as private.
- **Less in the background.** Sol's automatic updates and crash reporting are removed.

From Sol, it also has app search, clipboard history, window management, calendar, a calculator, an emoji picker, a scratchpad, translation and custom scripts.

## Using it

Open Atlas with `⌥Space` (you can change this in Settings), then press `Space` again to search files. A `'` appears; delete it to go back.

| Type | To |
| --- | --- |
| `'report` | search names in your search folders (Spotlight if there are none) |
| `'report .pdf`, `kind:folder` | narrow by extension or kind |
| `'in:invoice`, `'tag:red` | search file contents or Finder tags |
| `~/` or `/` | browse folders, then type to filter |

<details>
<summary><strong>File browser shortcuts</strong></summary>

| Key | Does |
| --- | --- |
| `⏎` | open a file or enter a folder |
| `⌘⏎` or `⌘` click | show in Finder |
| `→`, `←` | enter a folder or show a file's actions, go up |
| `⌘↓`, `⌘↑` | enter a folder, go up |
| `⇥` | all actions, including Move to Trash, which asks first |
| `⌥↑`, `⌥↓` | collect a file, collect and move down |
| `⌥→`, `⌥←` | act on collected files, drop the last one |
| `⌘Y` | Quick Look |
| `⌘C`, `⇧⌘C` | copy file, copy path |
| `⌘R`, `⇧⌘N` | rename, new folder |
| `⌘Z` | undo the last file change |
| `⌘S`, `⇧⌘.` | change sorting, show hidden files |

</details>

Elsewhere, `⌥⌘V` opens clipboard history, `⇧⌘Space` opens the scratchpad, and `⌃⌥` with an arrow key snaps the current window.

## Install

Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/anishsgoel/atlas/main/scripts/get.sh | sh
```

It needs a Mac with Apple silicon (M1 or later) and macOS 14 or later. [The script](scripts/get.sh) downloads the latest release, checks its signature and puts Atlas in `/Applications`. Run it again to update. Atlas is not notarized by Apple, so a copy of `Atlas.zip` downloaded in a browser will be blocked the first time you open it.

Window management and pasting need Accessibility access, under System Settings → Privacy & Security.

## Build it

You need macOS 14 or later, Xcode with an Apple Development certificate (a free Apple ID works), Node, [Bun](https://bun.sh) and CocoaPods.

```sh
git clone https://github.com/anishsgoel/atlas.git
cd atlas
scripts/install.sh
```

The script builds and signs Atlas, installs it in `/Applications` and opens it.

Settings are kept in `~/.config/sol`, the same place Sol uses, so don't run both at once.

## How it works

The interface is React Native for macOS with MobX. The file features are written in Swift.

| Part | Where |
| --- | --- |
| Reading what you type | [`src/lib/fileQuery.ts`](src/lib/fileQuery.ts) |
| File browser state and keys | [`src/stores/files.store.ts`](src/stores/files.store.ts) |
| File index and change tracking | [`FileSearchIndex.swift`](macos/sol-macOS/lib/FileSearchIndex.swift), [`FileSearchIndexer.swift`](macos/sol-macOS/lib/FileSearchIndexer.swift) |
| Matching and ranking | [`FileMatcher.swift`](macos/sol-macOS/lib/FileMatcher.swift) |
| Contents and tag search | [`SpotlightSearch.swift`](macos/sol-macOS/lib/SpotlightSearch.swift) |
| Move, copy, rename, undo | [`FileOperations.swift`](macos/sol-macOS/lib/FileOperations.swift) |

Run the tests with:

```sh
bun test src tests
tests/file-browser/run.sh
```

## Status

A personal project in active development. Next up is searching the text inside screenshots and PDFs.

## Credits and license

Atlas is built on [Sol](https://github.com/ospfranco/sol), © 2024 Oscar Franco. If you want a finished launcher with downloads and updates, use Sol. Both are under the [MIT License](LICENSE).
