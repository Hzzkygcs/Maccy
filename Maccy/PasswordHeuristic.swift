import Foundation

// iOS gives no hint about which application a Universal Clipboard copy came from or
// whether it is sensitive, so all we can do is guess from the shape of the text.
enum PasswordHeuristic {
  private static let lengthRange = 8...128
  private static let minimumCharacterClasses = 3

  private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

  static func looksLikePassword(_ string: String) -> Bool {
    // Printable ASCII without spaces. This also keeps text in languages
    // that don't separate words with spaces from being ignored.
    guard lengthRange.contains(string.utf8.count),
          string.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else {
      return false
    }

    let characterClasses = [
      string.contains(where: \.isLowercase),
      string.contains(where: \.isUppercase),
      string.contains(where: \.isNumber),
      string.contains(where: { !$0.isLetter && !$0.isNumber })
    ]

    return characterClasses.filter({ $0 }).count >= minimumCharacterClasses && !isLink(string)
  }

  // Web and email addresses.
  private static func isLink(_ string: String) -> Bool {
    let range = NSRange(string.startIndex..., in: string)
    return linkDetector?.firstMatch(in: string, range: range)?.range == range
  }
}
