import CoreServices
import Foundation

/// Searches that need Spotlight's own index: file contents and Finder tags.
enum SpotlightSearch {
  enum Scope: String {
    case name, contents, tags
  }

  static func expression(_ text: String, scope: Scope) -> String? {
    let words = text.split(whereSeparator: { $0.isWhitespace }).map { word in
      word.reduce(into: "") { $0 += "\"\\*?'".contains($1) ? "\\\($1)" : String($1) }
    }
    guard !words.isEmpty else { return nil }
    return words.map { word in
      switch scope {
      case .name: return "kMDItemFSName == \"*\(word)*\"cd"
      case .contents: return "kMDItemTextContent == \"\(word)*\"cd"
      case .tags: return "kMDItemUserTags == \"\(word)*\"cd"
      }
    }.joined(separator: " && ")
  }

  /// Blocks while Spotlight gathers, so call it off the main thread.
  static func search(
    _ text: String, scope: Scope, in folder: String = NSHomeDirectory(), limit: Int = 200
  ) -> [FileEntry] {
    guard let expression = expression(text, scope: scope),
      let query = MDQueryCreate(kCFAllocatorDefault, expression as CFString, nil, nil)
    else { return [] }
    MDQuerySetSearchScope(query, [folder] as CFArray, 0)
    MDQuerySetMaxCount(query, limit * 3)
    guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }

    var results: [FileEntry] = []
    for index in 0..<MDQueryGetResultCount(query) {
      guard let pointer = MDQueryGetResultAtIndex(query, index) else { continue }
      let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
      guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
        var entry = FileEntry(url: URL(fileURLWithPath: path))
      else { continue }
      entry.score = 0.5
      if scope == .name {
        entry.score = FileMatcher.score(
          foldedName: FileMatcher.fold(entry.name), foldedPath: "",
          tokens: FileMatcher.tokens(text))
      }
      results.append(entry)
    }
    results.sort { ($0.score, $0.modified) > ($1.score, $1.modified) }
    return Array(results.prefix(limit))
  }
}
