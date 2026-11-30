import Foundation

enum TextSimilarity {
    /// Normalizes OCR text for deduplication and caching.
    static func normalize(_ text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed
    }

    /// Lowercased alphanumeric-focused fingerprint for similarity comparison.
    static func comparisonKey(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let filtered = text.lowercased().unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(filtered))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns a normalized similarity ratio in [0.0, 1.0] using Levenshtein distance.
    static func similarityRatio(_ a: String, _ b: String) -> Double {
        let s1 = Array(comparisonKey(a))
        let s2 = Array(comparisonKey(b))

        if s1.isEmpty && s2.isEmpty { return 1.0 }
        if s1.isEmpty || s2.isEmpty { return 0.0 }
        if s1 == s2 { return 1.0 }

        // Cap length for predictable O(m*n) cost on very long OCR blocks
        let maxLen = 280
        let lhs = s1.count > maxLen ? Array(s1.prefix(maxLen)) : s1
        let rhs = s2.count > maxLen ? Array(s2.prefix(maxLen)) : s2

        let m = lhs.count
        let n = rhs.count
        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }

        let distance = prev[n]
        let longest = max(m, n)
        return max(0.0, 1.0 - (Double(distance) / Double(longest)))
    }

    /// Filters out common short game HUD artifacts (e.g. "99", "HP", "00:12", "FPS 60").
    static func isLikelyHUDNoise(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if letters.count < 2 {
            return true
        }

        // Ignore ultra-short 2-3 char uppercase HUD tags like HP, MP, LV, XP, FPS
        let upperHUDTags: Set<String> = ["HP", "MP", "SP", "XP", "LV", "LVL", "FPS", "MS", "PING", "AUTO", "SKIP"]
        let upper = trimmed.uppercased()
        if upperHUDTags.contains(upper) {
            return true
        }

        // Ignore lines that are mostly digits/symbols (like "HP 1240/1500" or "01:24")
        let nonSpaceCount = trimmed.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        if nonSpaceCount > 0 && Double(letters.count) / Double(nonSpaceCount) < 0.35 && letters.count < 4 {
            return true
        }

        return false
    }
}
