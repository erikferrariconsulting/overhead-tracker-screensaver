import Foundation

/// Metadata needs text extraction, not a WebKit-backed attributed-string renderer.
public enum HTMLPlainText {
    public static func decode(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "copy": "©"]
        guard let pattern = try? NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);") else { return text }
        // Reverse replacement preserves offsets. Decode exactly once so escaped
        // literal markup remains visible instead of becoming interpreted HTML.
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: text), let keyRange = Range(match.range(at: 1), in: text) else { continue }
            let key = String(text[keyRange])
            let replacement: String?
            if key.hasPrefix("#x"), let code = UInt32(key.dropFirst(2), radix: 16), let scalar = UnicodeScalar(code) { replacement = String(scalar) }
            else if key.hasPrefix("#"), let code = UInt32(key.dropFirst()), let scalar = UnicodeScalar(code) { replacement = String(scalar) }
            else { replacement = entities[key] }
            if let replacement { text.replaceSubrange(range, with: replacement) }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
