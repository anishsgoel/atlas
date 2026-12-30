import Foundation

struct FileOperationError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

/// File changes made from the file browser. Nothing here overwrites an existing
/// file, and the most recent change can be undone.
final class FileOperations {
  static let shared = FileOperations()

  private enum Undo {
    case moved([(from: URL, to: URL)])
    case created([URL])
  }

  private let manager = FileManager.default
  private let lock = NSLock()
  private var lastChange: Undo?

  static func list(_ path: String, showHidden: Bool) throws -> [FileEntry] {
    try FileManager.default.contentsOfDirectory(
      at: URL(fileURLWithPath: path).resolvingSymlinksInPath(),
      includingPropertiesForKeys: Array(FileEntry.resourceKeys),
      options: showHidden ? [] : [.skipsHiddenFiles]
    ).compactMap { url in
      // Keep the path the user browsed through, even across symlinks.
      FileEntry(url: URL(fileURLWithPath: path).appendingPathComponent(url.lastPathComponent))
    }
  }

  /// "Report.pdf" -> "Report 2.pdf" when the first name is taken.
  func availableURL(_ url: URL) -> URL {
    guard exists(url) else { return url }
    let ext = url.pathExtension
    let stem = url.deletingPathExtension().lastPathComponent
    var number = 2
    while true {
      let name = "\(stem) \(number)" + (ext.isEmpty ? "" : ".\(ext)")
      let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
      if !exists(candidate) { return candidate }
      number += 1
    }
  }

  func move(_ paths: [String], to folder: String) throws -> [String] {
    let folder = URL(fileURLWithPath: folder)
    return try relocate(
      paths.map { path in
        let source = URL(fileURLWithPath: path)
        return (source, folder.appendingPathComponent(source.lastPathComponent))
      })
  }

  func rename(_ path: String, to name: String) throws -> [String] {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    try validate(name)
    let source = URL(fileURLWithPath: path)
    return try relocate([(source, source.deletingLastPathComponent().appendingPathComponent(name))])
  }

  func copy(_ paths: [String], to folder: String) throws -> [String] {
    try create { created in
      for path in paths {
        let source = URL(fileURLWithPath: path)
        let target = self.availableURL(
          URL(fileURLWithPath: folder).appendingPathComponent(source.lastPathComponent))
        try self.manager.copyItem(at: source, to: target)
        created.append(target)
      }
    }
  }

  func duplicate(_ paths: [String]) throws -> [String] {
    try create { created in
      for path in paths {
        let source = URL(fileURLWithPath: path)
        let target = self.availableURL(source)
        try self.manager.copyItem(at: source, to: target)
        created.append(target)
      }
    }
  }

  func newFolder(named name: String, in folder: String) throws -> [String] {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    try validate(name)
    return try create { created in
      let target = URL(fileURLWithPath: folder).appendingPathComponent(name)
      try self.manager.createDirectory(at: target, withIntermediateDirectories: false)
      created.append(target)
    }
  }

  func trash(_ paths: [String]) throws {
    var moved: [(from: URL, to: URL)] = []
    defer { if !moved.isEmpty { remember(.moved(moved)) } }
    for path in paths {
      let source = URL(fileURLWithPath: path)
      var result: NSURL?
      try manager.trashItem(at: source, resultingItemURL: &result)
      if let result { moved.append((source, result as URL)) }
    }
  }

  func compress(_ paths: [String]) throws -> [String] {
    let sources = paths.map { URL(fileURLWithPath: $0) }
    guard let first = sources.first else { return [] }
    let folder = first.deletingLastPathComponent()
    guard sources.allSatisfy({ $0.deletingLastPathComponent().path == folder.path }) else {
      throw FileOperationError("Files have to be in the same folder to compress them together")
    }
    let single = sources.count == 1
    let target = availableURL(
      folder.appendingPathComponent((single ? first.lastPathComponent : "Archive") + ".zip"))
    return try create { created in
      let process = Process()
      process.currentDirectoryURL = folder
      if single {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, target.path]
      } else {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-ryq", target.path] + sources.map { "./" + $0.lastPathComponent }
      }
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else {
        try? self.manager.removeItem(at: target)
        throw FileOperationError("Could not create the archive")
      }
      created.append(target)
    }
  }

  /// Returns a description of what was undone, or nil when there is nothing to undo.
  func undo() throws -> String? {
    lock.lock()
    let change = lastChange
    lastChange = nil
    lock.unlock()
    switch change {
    case .none:
      return nil
    case .moved(let items):
      for (index, item) in items.reversed().enumerated() {
        do {
          try manager.moveItem(at: item.to, to: item.from)
        } catch {
          // Keep what is left, so undo can be tried again.
          remember(.moved(Array(items.dropLast(index))))
          throw error
        }
      }
      return "Restored \(FileOperations.describe(items.map(\.from)))"
    case .created(let urls):
      for url in urls where exists(url) {
        try manager.trashItem(at: url, resultingItemURL: nil)
      }
      return "Moved \(FileOperations.describe(urls)) to the Trash"
    }
  }

  static func describe(_ urls: [URL]) -> String {
    urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items"
  }

  // MARK: Helpers

  private func relocate(_ items: [(from: URL, to: URL)]) throws -> [String] {
    // Check everything first so a conflict doesn't leave the job half done.
    guard Set(items.map { $0.to.path.lowercased() }).count == items.count else {
      throw FileOperationError("Two of these files have the same name")
    }
    for item in items where exists(item.to) && !isSameFile(item.from, item.to) {
      throw FileOperationError("“\(item.to.lastPathComponent)” already exists there")
    }
    var moved: [(from: URL, to: URL)] = []
    defer { if !moved.isEmpty { remember(.moved(moved)) } }
    for item in items where item.from.path != item.to.path {
      try manager.moveItem(at: item.from, to: item.to)
      moved.append(item)
    }
    return items.map(\.to.path)
  }

  private func create(_ work: (inout [URL]) throws -> Void) throws -> [String] {
    var created: [URL] = []
    defer { if !created.isEmpty { remember(.created(created)) } }
    try work(&created)
    return created.map(\.path)
  }

  private func validate(_ name: String) throws {
    if name.isEmpty || name == "." || name == ".." || name.contains("/") {
      throw FileOperationError("That name can't be used")
    }
  }

  /// Also true for broken symlinks, which fileExists would miss.
  private func exists(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0
  }

  private func isSameFile(_ a: URL, _ b: URL) -> Bool {
    // Same folder entry with different capitalisation, not a hard link.
    a.path.lowercased() == b.path.lowercased()
      && (try? manager.attributesOfItem(atPath: a.path)[.systemFileNumber] as? Int)
        == (try? manager.attributesOfItem(atPath: b.path)[.systemFileNumber] as? Int)
  }

  private func remember(_ change: Undo) {
    lock.lock()
    lastChange = change
    lock.unlock()
  }
}
