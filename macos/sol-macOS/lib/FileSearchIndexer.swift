import CoreServices
import Foundation

/// Watches the search folders and keeps the index current.
class FileSearchIndexer {
  static let shared = FileSearchIndexer(index: .shared)

  private let index: FileSearchIndex
  private var eventStream: FSEventStreamRef?
  private let queue = DispatchQueue(label: "sol.filesearch.events", qos: .utility)

  init(index: FileSearchIndex) {
    self.index = index
  }

  deinit { stopWatching() }

  func startWatching(paths: [String]) {
    stopWatching()
    guard !paths.isEmpty else { return }

    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil, release: nil, copyDescription: nil)

    guard
      let stream = FSEventStreamCreate(
        kCFAllocatorDefault,
        { _, info, count, eventPaths, eventFlags, _ in
          guard let info else { return }
          let indexer = Unmanaged<FileSearchIndexer>.fromOpaque(info).takeUnretainedValue()
          let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray
          guard let paths = paths as? [String] else { return }
          let flags = Array(UnsafeBufferPointer(start: eventFlags, count: count))
          indexer.handle(paths: paths, flags: flags)
        },
        &context,
        paths.map(FileSearchIndex.canonical) as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        0.5,
        FSEventStreamCreateFlags(
          kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagUseCFTypes))
    else { return }

    eventStream = stream
    FSEventStreamSetDispatchQueue(stream, queue)
    FSEventStreamStart(stream)
  }

  func stopWatching() {
    guard let stream = eventStream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    eventStream = nil
  }

  private func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
    // A renamed or new folder brings contents that get no events of their own.
    let structural =
      kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemCreated
      | kFSEventStreamEventFlagMustScanSubDirs
    var pending: [String: Bool] = [:]
    for (path, flag) in zip(paths, flags) {
      pending[path] = (pending[path] ?? false) || Int(flag) & structural != 0
    }
    for (path, recursive) in pending {
      index.refresh(path: path, recursive: recursive)
    }
  }
}
