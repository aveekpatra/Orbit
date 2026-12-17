import Foundation

/// Ranks app names against what was typed: whole name, start of the name, start of a word,
/// initials ("vsc" for Visual Studio Code, camel case included), then anywhere, then in order.
enum FuzzySearch {
    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    static func words(_ s: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for ch in s {
            if !(ch.isLetter || ch.isNumber) {
                if !current.isEmpty { words.append(current); current = "" }
            } else if let p = previous, ch.isUppercase, p.isLowercase {
                if !current.isEmpty { words.append(current) }
                current = String(ch)
            } else if let p = previous, ch.isNumber != p.isNumber, !current.isEmpty, p.isLetter || p.isNumber {
                words.append(current)
                current = String(ch)
            } else {
                current.append(ch)
            }
            previous = ch
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// Higher is better; nil means no match.
    static func score(_ rawQuery: String, _ rawName: String) -> Int? {
        let q = normalize(rawQuery).replacingOccurrences(of: " ", with: "")
        let name = normalize(rawName)
        let compact = name.replacingOccurrences(of: " ", with: "")
        guard !q.isEmpty else { return nil }
        if compact == q { return 1000 }
        if name.hasPrefix(normalize(rawQuery)) || compact.hasPrefix(q) { return 900 - min(compact.count - q.count, 99) }
        let ws = words(rawName).map(normalize)
        if ws.dropFirst().contains(where: { $0.hasPrefix(q) }) { return 800 - min(compact.count, 99) }
        let initials = String(ws.compactMap(\.first))
        if initials.count > 1, initials.hasPrefix(q) { return 760 - min(initials.count - q.count, 50) }
        // Initials of the first words, then a prefix of the next word ("vscod").
        if matchesWordPrefixes(q, ws) { return 720 - min(compact.count, 99) }
        // One or two letters: only starts of names and words, or the letters in a row.
        if q.count == 1 { return nil }
        if let r = compact.range(of: q) {
            return 600 - min(compact.distance(from: compact.startIndex, to: r.lowerBound), 99)
        }
        if q.count >= 3, let gaps = subsequenceGaps(q, compact), gaps <= q.count * 2 { return 300 - min(gaps, 250) }
        return nil
    }

    private static func matchesWordPrefixes(_ q: String, _ ws: [String]) -> Bool {
        func go(_ q: Substring, _ i: Int) -> Bool {
            if q.isEmpty { return true }
            guard i < ws.count else { return false }
            let w = ws[i]
            var n = 1
            while n <= min(q.count, w.count), w.hasPrefix(q.prefix(n)) {
                if go(q.dropFirst(n), i + 1) { return true }
                n += 1
            }
            return false
        }
        return ws.count > 1 && go(Substring(q), 0)
    }

    private static func subsequenceGaps(_ q: String, _ s: String) -> Int? {
        var gaps = 0
        var it = s.makeIterator()
        var started = false
        for qc in q {
            var found = false
            while let c = it.next() {
                if c == qc { found = true; started = true; break }
                if started { gaps += 1 }
            }
            if !found { return nil }
        }
        return gaps
    }
}
