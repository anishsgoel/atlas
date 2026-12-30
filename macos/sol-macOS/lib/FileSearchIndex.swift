import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1 as Int, to: sqlite3_destructor_type?.self)

struct FileSearchFilter {
  var foldersOnly = false
  var filesOnly = false
  var extensions: [String] = []
}

/// Name index of the user's search folders. Writes happen on one serial queue;
/// searches use their own connection so they never wait for a running scan.
class FileSearchIndex {
  static let shared = FileSearchIndex(
    databasePath: NSSearchPathForDirectoriesInDomains(
      .applicationSupportDirectory, .userDomainMask, true)[0] + "/Sol/files-v2.db")

  static let excludedNames: Set<String> = ["node_modules", "Pods", "DerivedData", "__pycache__"]

  private var writer: OpaquePointer?
  private var reader: OpaquePointer?
  private var roots: [String] = []
  private var generation: Int64 = 0
  private let writeQueue = DispatchQueue(label: "sol.filesearch.write", qos: .utility)
  private let readQueue = DispatchQueue(label: "sol.filesearch.read", qos: .userInitiated)

  init(databasePath: String) {
    try? FileManager.default.createDirectory(
      atPath: (databasePath as NSString).deletingLastPathComponent,
      withIntermediateDirectories: true)
    guard sqlite3_open(databasePath, &writer) == SQLITE_OK else { return }
    sqlite3_busy_timeout(writer, 3000)
    run("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
    run(
      """
      CREATE TABLE IF NOT EXISTS files (
        path TEXT PRIMARY KEY, name TEXT NOT NULL, folded TEXT NOT NULL,
        is_folder INTEGER NOT NULL, size INTEGER NOT NULL, modified REAL NOT NULL,
        generation INTEGER NOT NULL
      ) WITHOUT ROWID;
      """)
    query(writer, "SELECT COALESCE(MAX(generation), 0) FROM files", []) {
      generation = sqlite3_column_int64($0, 0)
    }
    guard sqlite3_open(databasePath, &reader) == SQLITE_OK else { return }
    sqlite3_busy_timeout(reader, 1000)
  }

  deinit {
    sqlite3_close(writer)
    sqlite3_close(reader)
  }

  // MARK: Writing

  /// Rescans the folders and drops everything that is gone. Blocks until done.
  func sync(roots newRoots: [String]) {
    writeQueue.sync {
      roots = newRoots.map(FileSearchIndex.canonical)
      generation += 1
      run("BEGIN")
      for root in roots where scan(root) {
        execute(
          "DELETE FROM files WHERE path >= ? AND path < ? AND generation <> ?",
          [root + "/", root + "0", generation])
      }
      // Rows left behind by folders that are no longer searched.
      let keep = roots.map { _ in "(path >= ? AND path < ?)" }.joined(separator: " OR ")
      let bounds: [Any] = roots.flatMap { [$0 + "/", $0 + "0"] }
      execute("DELETE FROM files" + (roots.isEmpty ? "" : " WHERE NOT (\(keep))"), bounds)
      run("COMMIT")
    }
  }

  /// Brings one path up to date after a file system event.
  func refresh(path: String, recursive: Bool) {
    writeQueue.sync {
      guard let root = roots.first(where: { path == $0 || path.hasPrefix($0 + "/") }) else {
        return
      }
      if path == root {
        if recursive {
          run("BEGIN")
          generation += 1
          if scan(root) {
            execute(
              "DELETE FROM files WHERE path >= ? AND path < ? AND generation <> ?",
              [root + "/", root + "0", generation])
          }
          run("COMMIT")
        }
        return
      }
      guard FileSearchIndex.isIndexable(path, root: root) else { return }

      run("BEGIN")
      if let entry = FileEntry(url: URL(fileURLWithPath: path)) {
        if recursive {
          execute("DELETE FROM files WHERE path >= ? AND path < ?", [path + "/", path + "0"])
          if entry.isFolder { _ = scan(path) }
        }
        insert(entry)
      } else {
        execute(
          "DELETE FROM files WHERE path = ? OR (path >= ? AND path < ?)",
          [path, path + "/", path + "0"])
      }
      run("COMMIT")
    }
  }

  static func canonical(_ path: String) -> String {
    guard let resolved = realpath((path as NSString).expandingTildeInPath, nil) else {
      return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  /// False for anything hidden, excluded, or inside an app or other bundle.
  static func isIndexable(_ path: String, root: String) -> Bool {
    let parts = path.dropFirst(root.count).split(separator: "/").map(String.init)
    if parts.contains(where: { $0.hasPrefix(".") || excludedNames.contains($0) }) { return false }
    var parent = URL(fileURLWithPath: root)
    for part in parts.dropLast() {
      parent.appendPathComponent(part)
      let isPackage = try? parent.resourceValues(forKeys: [.isPackageKey]).isPackage
      if isPackage == true { return false }
    }
    return true
  }

  /// Returns false when the folder can't be read, so its rows are kept.
  private func scan(_ root: String) -> Bool {
    guard (try? FileManager.default.contentsOfDirectory(atPath: root)) != nil,
      let enumerator = FileManager.default.enumerator(
        at: URL(fileURLWithPath: root),
        includingPropertiesForKeys: Array(FileEntry.resourceKeys),
        options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { _, _ in true })
    else { return false }

    while true {
      let more: Bool = autoreleasepool {
        guard let url = enumerator.nextObject() as? URL else { return false }
        if FileSearchIndex.excludedNames.contains(url.lastPathComponent) {
          enumerator.skipDescendants()
        } else if let entry = FileEntry(url: url) {
          insert(entry)
        }
        return true
      }
      if !more { return true }
    }
  }

  private lazy var insertStatement: OpaquePointer? = {
    var statement: OpaquePointer?
    sqlite3_prepare_v2(
      writer, "INSERT OR REPLACE INTO files VALUES (?, ?, ?, ?, ?, ?, ?)", -1, &statement, nil)
    return statement
  }()

  private func insert(_ entry: FileEntry) {
    guard let statement = insertStatement else { return }
    bind(
      statement,
      [
        entry.path, entry.name, FileMatcher.fold(entry.name), Int64(entry.isFolder ? 1 : 0),
        entry.size, entry.modified, generation,
      ])
    sqlite3_step(statement)
    sqlite3_reset(statement)
  }

  // MARK: Searching

  func search(_ text: String, filter: FileSearchFilter = .init(), limit: Int = 200) -> [FileEntry] {
    let tokens = FileMatcher.tokens(text)
    if tokens.isEmpty && filter.extensions.isEmpty { return [] }

    return readQueue.sync {
      var found = candidates(tokens, filter: filter, fuzzy: false)
      if found.count < 40 && !tokens.isEmpty {
        let known = Set(found.map(\.path))
        found += candidates(tokens, filter: filter, fuzzy: true).filter { !known.contains($0.path) }
      }
      found.sort {
        if $0.score != $1.score { return $0.score > $1.score }
        if $0.modified != $1.modified { return $0.modified > $1.modified }
        return $0.path < $1.path
      }
      return Array(found.prefix(limit))
    }
  }

  private func candidates(_ tokens: [String], filter: FileSearchFilter, fuzzy: Bool) -> [FileEntry]
  {
    var conditions: [String] = []
    var values: [Any] = []
    for token in tokens {
      conditions.append((token.contains("/") ? "path" : "folded") + " LIKE ? ESCAPE '\\'")
      let escaped = token.map { "%_\\".contains($0) ? "\\\($0)" : String($0) }
      values.append("%" + escaped.joined(separator: fuzzy ? "%" : "") + "%")
    }
    if filter.foldersOnly { conditions.append("is_folder = 1") }
    if filter.filesOnly { conditions.append("is_folder = 0") }
    if !filter.extensions.isEmpty {
      let matches = filter.extensions.map { _ in "substr(folded, -length(?)) = ?" }
      conditions.append("(" + matches.joined(separator: " OR ") + ")")
      for ext in filter.extensions {
        values += ["." + FileMatcher.fold(ext), "." + FileMatcher.fold(ext)]
      }
    }
    var order = "modified DESC"
    if let first = tokens.first {
      order = "(substr(folded, 1, length(?)) = ?) DESC, length(folded)"
      values += [first, first]
    }
    var results: [FileEntry] = []
    query(
      reader,
      "SELECT path, name, folded, is_folder, size, modified FROM files WHERE "
        + conditions.joined(separator: " AND ") + " ORDER BY \(order) LIMIT 2000", values
    ) { row in
      let path = String(cString: sqlite3_column_text(row, 0))
      let score =
        tokens.isEmpty
        ? 0.5
        : FileMatcher.score(
          foldedName: String(cString: sqlite3_column_text(row, 2)),
          foldedPath: tokens.contains { $0.contains("/") } ? FileMatcher.fold(path) : "",
          tokens: tokens)
      if score > 0 {
        results.append(
          FileEntry(
            path: path, name: String(cString: sqlite3_column_text(row, 1)),
            isFolder: sqlite3_column_int(row, 3) != 0, size: sqlite3_column_int64(row, 4),
            modified: sqlite3_column_double(row, 5), score: score))
      }
    }
    return results
  }

  // MARK: SQLite

  private func run(_ sql: String) {
    sqlite3_exec(writer, sql, nil, nil, nil)
  }

  private func execute(_ sql: String, _ values: [Any]) {
    query(writer, sql, values) { _ in }
  }

  private func query(
    _ db: OpaquePointer?, _ sql: String, _ values: [Any], row: (OpaquePointer) -> Void
  ) {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      NSLog("File index query failed: %s", sqlite3_errmsg(db))
      return
    }
    defer { sqlite3_finalize(statement) }
    bind(statement, values)
    while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
  }

  private func bind(_ statement: OpaquePointer, _ values: [Any]) {
    for (offset, value) in values.enumerated() {
      let index = Int32(offset + 1)
      switch value {
      case let text as String: sqlite3_bind_text(statement, index, text, -1, SQLITE_TRANSIENT)
      case let number as Int64: sqlite3_bind_int64(statement, index, number)
      case let number as Double: sqlite3_bind_double(statement, index, number)
      default: assertionFailure("Unsupported SQLite value")
      }
    }
  }
}
