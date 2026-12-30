import Foundation

/// Pure name matching shared by the index. Every whitespace separated token of
/// the query has to match; tokens containing "/" match against the whole path.
enum FileMatcher {
  static func fold(_ text: String) -> String {
    text.precomposedStringWithCanonicalMapping
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }

  static func tokens(_ query: String) -> [String] {
    fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
  }

  /// Returns 0 when there is no match, otherwise a value in 0...1.
  static func score(foldedName name: String, foldedPath path: String, tokens: [String]) -> Double {
    guard !tokens.isEmpty else { return 0 }
    let whole = tokens.joined(separator: " ")
    let stem = (name as NSString).deletingPathExtension
    if name == whole || stem == whole { return 1 }

    var total = 0.0
    for token in tokens {
      let value = tokenScore(token.contains("/") ? path : name, token)
      if value == 0 { return 0 }
      total += value
    }
    var result = total / Double(tokens.count)
    if name.hasPrefix(whole) { result = max(result, 0.92) }
    // Prefer names the query covers more of.
    let coverage = min(1, Double(whole.count) / Double(max(name.count, 1)))
    return result * 0.92 + coverage * 0.06
  }

  private static func tokenScore(_ text: String, _ token: String) -> Double {
    if text.hasPrefix(token) { return 0.9 }
    var search = text.startIndex..<text.endIndex
    var contains = false
    while let range = text.range(of: token, options: .literal, range: search) {
      contains = true
      let before = text[text.index(before: range.lowerBound)]
      if !before.isLetter && !before.isNumber { return 0.8 }
      search = text.index(after: range.lowerBound)..<text.endIndex
    }
    if contains { return 0.6 }
    return subsequenceScore(text, token)
  }

  private static func subsequenceScore(_ text: String, _ token: String) -> Double {
    // One or two scattered letters match nearly everything.
    guard token.count >= 3 else { return 0 }
    var remaining = token[...]
    var first: Int?
    var last = 0
    for (offset, character) in text.enumerated() where character == remaining.first {
      first = first ?? offset
      last = offset
      remaining = remaining.dropFirst()
      if remaining.isEmpty { break }
    }
    guard remaining.isEmpty, let start = first else { return 0 }
    let density = Double(token.count) / Double(last - start + 1)
    return density < 0.3 ? 0 : 0.2 + 0.25 * density
  }
}
