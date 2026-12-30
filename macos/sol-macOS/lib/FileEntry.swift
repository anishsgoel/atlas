import Foundation

struct FileEntry {
  let path: String
  let name: String
  let isFolder: Bool  // a folder that can be browsed, so not an app or bundle
  let size: Int64
  let modified: Double  // seconds since 1970
  let created: Double
  let isHidden: Bool
  var score: Double = 0

  static let resourceKeys: Set<URLResourceKey> = [
    .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey,
    .contentModificationDateKey, .creationDateKey,
  ]

  init(
    path: String, name: String, isFolder: Bool, size: Int64, modified: Double,
    created: Double = 0, isHidden: Bool = false, score: Double = 0
  ) {
    self.path = path
    self.name = name
    self.isFolder = isFolder
    self.size = size
    self.modified = modified
    self.created = created
    self.isHidden = isHidden
    self.score = score
  }

  /// nil when nothing exists at the url.
  init?(url: URL) {
    guard let values = try? url.resourceValues(forKeys: FileEntry.resourceKeys) else { return nil }
    var folder = values.isDirectory == true && values.isPackage != true
    if values.isSymbolicLink == true {
      let target = try? url.resolvingSymlinksInPath()
        .resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
      folder = target?.isDirectory == true && target?.isPackage != true
    }
    self.init(
      path: url.path,
      name: url.lastPathComponent,
      isFolder: folder,
      size: Int64(values.fileSize ?? 0),
      modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0,
      created: values.creationDate?.timeIntervalSince1970 ?? 0,
      isHidden: values.isHidden ?? false
    )
  }

  var dictionary: [String: Any] {
    [
      "path": path, "name": name, "isFolder": isFolder, "size": size, "modified": modified,
      "created": created, "isHidden": isHidden, "score": score,
    ]
  }
}
