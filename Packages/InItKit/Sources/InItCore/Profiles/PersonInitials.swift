import Foundation

/// Up to two letters for an initials picture, taken from the words of a name. Punctuation and symbols are skipped,
/// so "Maya (sample)" is "MS", not "M(".
public enum PersonInitials {
    public static func letters(from name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
            .filter { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }
        let letters = words.prefix(2).compactMap { $0.first(where: { $0.isLetter || $0.isNumber }) }
        return String(letters).uppercased()
    }

    /// The letters, or a question mark when the name has none.
    public static func display(for name: String) -> String {
        let result = letters(from: name)
        return result.isEmpty ? "?" : result
    }
}
