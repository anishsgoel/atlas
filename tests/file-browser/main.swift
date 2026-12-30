// Run with: tests/file-browser/run.sh
import Foundation

var failures = 0
func check(_ condition: Bool, _ name: String) {
  print((condition ? "ok   " : "FAIL ") + name)
  if !condition { failures += 1 }
}
func fails(_ name: String, _ work: () throws -> Void) {
  do { try work(); check(false, name) } catch { check(true, name) }
}

let fm = FileManager.default
let base = FileSearchIndex.canonical(NSTemporaryDirectory()) + "/sol-files-\(UUID().uuidString)"
let root = base + "/root"
defer { try? fm.removeItem(atPath: base) }
func write(_ path: String, _ text: String = "x") {
  let url = URL(fileURLWithPath: root + "/" + path)
  try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try! text.write(to: url, atomically: false, encoding: .utf8)
}
func read(_ path: String) -> String? { try? String(contentsOfFile: root + "/" + path, encoding: .utf8) }

// Index
for i in 0..<5000 { write("bulk/\(i % 50)/item-\(i).dat") }
write("Docs/Quarterly Report.pdf")
write("Docs/Résumé.docx")
write("Docs/100%_done.txt")
write("zz/last-needle.txt")
write("node_modules/pkg/hiddenmodule.js")
write(".secret/hiddendot.txt")
write("Fake.app/Contents/insidebundle.txt")
write("Fake.app/Contents/Info.plist", "<plist/>")
try! fm.createSymbolicLink(atPath: root + "/loop", withDestinationPath: root)

let index = FileSearchIndex(databasePath: base + "/index.db")
var start = Date()
index.sync(roots: [root])
print(String(format: "     indexed in %.2fs", Date().timeIntervalSince(start)))
func names(_ q: String, _ f: FileSearchFilter = .init()) -> [String] { index.search(q, filter: f).map(\.name) }

check(names("needle") == ["last-needle.txt"], "finds files past the first 1,000")
check(names("report quart").first == "Quarterly Report.pdf", "tokens match in any order")
check(names("resume").first == "Résumé.docx", "ignores accents")
check(names("qrtrpt").first == "Quarterly Report.pdf", "fuzzy match")
check(names("100%_").first == "100%_done.txt" && names("0%_d").count == 1, "wildcards are literal")
check(names("docs/ report") == ["Quarterly Report.pdf"], "path tokens")
check(names("hiddenmodule").isEmpty && names("hiddendot").isEmpty, "skips hidden and node_modules")
check(names("insidebundle").isEmpty && names("fake") == ["Fake.app"], "bundles are leaves")
check(index.search("loop").count == 1, "symlink loops are not followed")
check(names("", .init(extensions: ["pdf"])) == ["Quarterly Report.pdf"], "extension filter")
check(names("docs", .init(foldersOnly: true)) == ["Docs"], "folder filter")
check(names("item").count == 200, "caps results")
start = Date(); _ = names("item-4999")
print(String(format: "     searched in %.0fms", Date().timeIntervalSince(start) * 1000))

try! fm.removeItem(atPath: root + "/zz")
index.sync(roots: [root])
check(names("needle").isEmpty, "rescan drops deleted files")
write("../root2/sibling.txt")
index.sync(roots: [root, base + "/root2"])
check(names("sibling").count == 1, "second folder indexed")
index.sync(roots: [root])
check(names("sibling").isEmpty && names("report").count == 1, "removing a folder keeps similar names")

let watcher = FileSearchIndexer(index: index)
watcher.startWatching(paths: [root])
Thread.sleep(forTimeInterval: 1)
try! fm.moveItem(atPath: root + "/Docs", toPath: root + "/Papers")
write("live.txt")
func eventually(_ test: () -> Bool) -> Bool {
  for _ in 0..<60 { if test() { return true }; Thread.sleep(forTimeInterval: 0.1) }
  return false
}
check(eventually { index.search("quarterly").map(\.path) == [root + "/Papers/Quarterly Report.pdf"] }, "watcher follows folder renames")
check(eventually { names("live") == ["live.txt"] }, "watcher sees new files")
watcher.stopWatching()

// Operations
let ops = FileOperations()
write("a/one.txt", "one"); write("b/one.txt", "other"); write("a/two.txt", "two")
fails("move refuses to overwrite") { _ = try ops.move([root + "/a/two.txt", root + "/a/one.txt"], to: root + "/b") }
check(read("b/one.txt") == "other" && read("a/two.txt") == "two", "a refused move changes nothing")
check(try! ops.copy([root + "/a/one.txt"], to: root + "/b") == [root + "/b/one 2.txt"], "copy picks a free name")
check(try! ops.move([root + "/a/two.txt"], to: root + "/b") == [root + "/b/two.txt"], "move")
_ = try! ops.undo()
check(read("a/two.txt") == "two" && read("b/two.txt") == nil, "undo move")
check(try! ops.undo() == nil, "nothing left to undo")
_ = try! ops.rename(root + "/a/one.txt", to: "ONE.txt")
check(try! fm.contentsOfDirectory(atPath: root + "/a").contains("ONE.txt"), "rename can change case")
fails("rename refuses to overwrite") { _ = try ops.rename(root + "/a/ONE.txt", to: "two.txt") }
fails("rename refuses slashes") { _ = try ops.rename(root + "/a/ONE.txt", to: "../x") }
fails("move into itself fails") { _ = try ops.move([root + "/a"], to: root + "/a") }
check(read("a/two.txt") == "two", "folder survives a move into itself")
_ = try! ops.newFolder(named: "fresh", in: root)
fails("new folder refuses existing") { _ = try ops.newFolder(named: "fresh", in: root) }
check(try! ops.compress([root + "/a/two.txt", root + "/a/ONE.txt"]) == [root + "/a/Archive.zip"], "compress several")
check(try! ops.compress([root + "/a"]) == [root + "/a.zip"], "compress one")
try! ops.trash([root + "/a/two.txt"])
check(read("a/two.txt") == nil, "trash")
_ = try! ops.undo()
check(read("a/two.txt") == "two", "undo trash")
let listed = try! FileOperations.list(root, showHidden: false)
check(listed.first { $0.name == "Papers" }?.isFolder == true && listed.first { $0.name == "Fake.app" }?.isFolder == false, "listing tells folders from bundles")
check(!listed.contains { $0.name == ".secret" } && (try! FileOperations.list(root, showHidden: true)).contains { $0.name == ".secret" }, "hidden files toggle")
check(try! FileOperations.list(root + "/loop", showHidden: false).contains { $0.path == root + "/loop/Papers" }, "lists through symlinks")

check(SpotlightSearch.expression("a\"b c*", scope: .contents) == "kMDItemTextContent == \"a\\\"b*\"cd && kMDItemTextContent == \"c\\**\"cd", "Spotlight queries are escaped")
_ = SpotlightSearch.search("the", scope: .contents, limit: 5)

print(failures == 0 ? "All passed" : "\(failures) failed")
try? fm.removeItem(atPath: base)
exit(failures == 0 ? 0 : 1)
