import Foundation

enum CitationCleanup {
    // Match the bracketed Pandoc syntax supported by the Mac reader.
    private static let citationPattern = #"(?<![\\!])\[[ \t\r\n]*-?@[\p{L}\p{N}_][\p{L}\p{N}_.:#/+?$&%~<>-]*(?:,[^\[\];\r\n]*)?(?:[ \t\r\n]*;[ \t\r\n]*-?@[\p{L}\p{N}_][\p{L}\p{N}_.:#/+?$&%~<>-]*(?:,[^\[\];\r\n]*)?)*[ \t\r\n]*\](?!\()"#

    static func prepare(_ text: String, skippingCitations: Bool) -> String {
        var result = text
        if skippingCitations {
            result = result.replacingOccurrences(
                of: "[ \t]*" + citationPattern,
                with: "",
                options: .regularExpression
            )
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
