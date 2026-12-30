import Foundation

@objc public class FileSearchIndexObjC: NSObject {
  @objc static let shared = FileSearchIndexObjC()

  /// Syncs the index with these folders and watches them. Blocks until done.
  @objc(indexPathsWith:)
  func indexPaths(paths: [String]) {
    // Watch first, so changes made during the scan are not missed.
    FileSearchIndexer.shared.startWatching(paths: paths)
    FileSearchIndex.shared.sync(roots: paths)
  }
}
