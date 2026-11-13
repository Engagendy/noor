import SwiftUI

/// Finds the hadith's own words (the matn) inside a text that also carries
/// its chain of narration and its source line, so a screen can set them in
/// bold: "عن فلان رضي الله عنه قال: قال رسول الله ﷺ: **…** رواه فلان".
///
/// The text is NEVER changed — this only returns ranges of it. It is a set
/// of rules over how the app's collections are actually written, not an
/// understanding of the hadith, so it is deliberately conservative: when no
/// rule applies it returns nothing and the text is shown exactly as before.
///
///  1. `((…))` — how the athkar collection marks the words to say.
///  2. Quotation marks — how the large collections (which open with the
///     full chain, حدثنا…) mark the Prophet's ﷺ words.
///  3. The chain's end: the first ﷺ followed by قال / يقول / a colon; else
///     the companion's "رضي الله عنه قال:"; else a leading "عن … قال:". The
///     matn then runs to the source line (رواه…, متفق عليه, …).
///
/// Mirrored by `MatnEmphasis.kt` on Android.
public enum MatnEmphasis {
    /// The text as displayed: the bundled collections carry a literal
    /// `<br>` here and there, which is a line break, not hadith text.
    public static func display(_ text: String) -> String {
        guard text.contains("<") else { return text }
        return text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
    }

    /// Ranges of `text` to embolden, in order. Empty when unsure.
    public static func ranges(in text: String) -> [Range<String.Index>] {
        let skeleton = Skeleton(text)
        let s = skeleton.string
        guard !s.isEmpty else { return [] }

        // 1. ((…))
        let marked = s.matches(of: Patterns.marked).compactMap { skeleton.range($0.output.1) }
        if !marked.isEmpty { return marked }

        func quoted() -> [Range<String.Index>]? {
            let marks = s.unicodeScalars.indices.filter { Patterns.quotes.contains(s.unicodeScalars[$0]) }
            guard marks.count >= 2, marks.count.isMultiple(of: 2) else { return nil }
            var result: [Range<String.Index>] = []
            for pair in stride(from: 0, to: marks.count, by: 2) {
                let open = s.unicodeScalars.index(after: marks[pair])
                if open <= marks[pair + 1], let range = skeleton.range(open..<marks[pair + 1]) {
                    result.append(range)
                }
            }
            return result.isEmpty ? nil : result
        }

        // 2. Texts that open with the full chain mark the words themselves.
        let hasFullChain = !s.drop(while: \.isWhitespace).hasPrefix("عن ")
        if hasFullChain, let result = quoted() { return result }

        // 3. Where the chain ends.
        var start: String.Index?
        for salawat in s.matches(of: Patterns.salawat) {
            if !hasFullChain, s.distance(from: s.startIndex, to: salawat.range.lowerBound) > 220 { break }
            if let after = s[salawat.range.upperBound...].prefixMatch(of: Patterns.afterSalawat),
               after.output.contains(where: { !$0.isWhitespace }) {
                start = after.range.upperBound
                break
            }
            if String(s[..<salawat.range.lowerBound]).firstMatch(of: Patterns.saidBeforeSalawat) != nil {
                start = salawat.range.upperBound
                break
            }
        }
        if start == nil {
            if let companion = s.firstMatch(of: Patterns.companion),
               hasFullChain || s.distance(from: s.startIndex, to: companion.range.lowerBound) < 200 {
                start = companion.range.upperBound
            } else if !hasFullChain, let lead = s.prefixMatch(of: Patterns.lead) {
                start = lead.range.upperBound
            }
        }
        guard var start else {
            return hasFullChain ? [] : (quoted() ?? [])
        }
        // "قال الله تعالى:" opening a hadith qudsi belongs to the chain too.
        if let divine = s[start...].prefixMatch(of: Patterns.divineSaying) {
            start = divine.range.upperBound
        }
        var end = s.endIndex
        for source in s[start...].matches(of: Patterns.source)
        where s.distance(from: start, to: source.range.lowerBound) > 10 {
            end = source.range.lowerBound
            break
        }
        return skeleton.range(start..<end).map { [$0] } ?? []
    }

    /// `text` with its matn in `weight`. Returns nil when there is nothing
    /// to embolden, so the caller keeps its plain `Text(verbatim:)`.
    public static func attributed(_ text: String, size: CGFloat,
                                  weight: Font.Weight = .bold) -> AttributedString? {
        let found = ranges(in: text)
        guard !found.isEmpty else { return nil }
        var result = AttributedString(text)
        for range in found {
            guard let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].font = .noorScaled(size, weight: weight)
        }
        return result
    }

    // MARK: Internals

    /// The text without its diacritics (and with the alef forms unified),
    /// for matching only, with a way back to the original's indices.
    private struct Skeleton {
        let original: String
        let string: String
        /// Original scalar index of every scalar kept in `string`.
        private let origins: [String.UnicodeScalarView.Index]

        init(_ text: String) {
            original = text
            var kept = String.UnicodeScalarView()
            var origins: [String.UnicodeScalarView.Index] = []
            for index in text.unicodeScalars.indices {
                let scalar = text.unicodeScalars[index]
                if Self.isDropped(scalar) { continue }
                switch scalar.value {
                case 0x0623, 0x0625, 0x0622, 0x0671: kept.append("\u{0627}")
                case 0x0649: kept.append("\u{064A}")
                default: kept.append(scalar)
                }
                origins.append(index)
            }
            string = String(kept)
            self.origins = origins
        }

        static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x064B...0x065F, 0x0670, 0x0640, 0x061C, 0x06D6...0x06DC,
                 0x200E, 0x200F, 0x202A...0x202E:
                return true
            default:
                return false
            }
        }

        /// A skeleton range → the original's, trimmed of the punctuation
        /// and space around it and extended over the last letter's marks.
        func range(_ range: Range<String.Index>) -> Range<String.Index>? {
            let scalars = string.unicodeScalars
            var low = scalars.distance(from: scalars.startIndex, to: range.lowerBound)
            var high = scalars.distance(from: scalars.startIndex, to: range.upperBound)
            let all = Array(scalars)
            while low < high, all[low].properties.isWhitespace || ".،,:".unicodeScalars.contains(all[low]) {
                low += 1
            }
            while high > low, all[high - 1].properties.isWhitespace
                    || "([،,".unicodeScalars.contains(all[high - 1]) {
                high -= 1
            }
            guard high > low else { return nil }
            let source = original.unicodeScalars
            var end = source.index(after: origins[high - 1])
            while end < source.endIndex, Self.isDropped(source[end]) {
                end = source.index(after: end)
            }
            return origins[low]..<end
        }

        func range(_ substring: Substring) -> Range<String.Index>? {
            range(substring.startIndex..<substring.endIndex)
        }
    }

    /// Patterns over the SKELETON (no diacritics, alef forms unified).
    private enum Patterns {
        static let quotes: Set<Unicode.Scalar> = ["\"", "«", "»", "“", "”"]
        static let marked = try! Regex(#"\(\(([\s\S]+?)\)\)"#, as: (Substring, Substring).self)
        static let salawat = try! Regex(
            #"صلي\s+الله\s+عليه\s+و\s*سلم|ﷺ|عليه\s+الصلاه\s+والسلام"#, as: Substring.self)
        private static let verb = #"(?:انه\s+)?(?:ف|و)?(?:قال|يقول)(?!\w)"#
        private static let fromHisLord =
            #"(?:فيما\s+(?:يرويه|يروي|يحكيه|يحكي)\s+عن\s+ربه(?:\s+(?:عز\s+وجل|تبارك\s+وتعالي))?\s*[،,]?\s*)?"#
        static let afterSalawat = try! Regex(
            #"\s*[،,]?\s*"# + fromHisLord + "(?:" + verb + #"\s*[:：]?|[:：])\s*"#, as: Substring.self)
        static let saidBeforeSalawat = try! Regex(
            #"قال\s*[:：]?\s*(?:رسول\s+الله|النبي)\s*[،,]?\s*$"#, as: Substring.self)
        static let companion = try! Regex(
            #"رضي\s+الله\s+(?:تعالي\s+)?عن(?:ه|ها|هما|هم)(?!\w)\s*[،,]?\s*(?:ايضا\s*[،,]?\s*)?(?:(?:انه\s+)?(?:قال|يقول)(?!\w)\s*[:：]?|[:：])?\s*"#, as: Substring.self)
        static let lead = try! Regex(#"\s*عن\s[^:：]{2,60}?\sقال\s*[:：]\s*"#, as: Substring.self)
        static let divineSaying = try! Regex(
            #"[\s.]*(?:ف|و)?(?:قال|يقول)\s+الله(?:\s+(?:تعالي|عز\s+وجل|تبارك\s+وتعالي))?\s*[:：]?\s*"#, as: Substring.self)
        static let source = try! Regex(
            #"\[?\s*(?:رواه|متفق\s+عليه|اخرجه|حديث\s+حسن|حديث\s+صحيح)"#, as: Substring.self)
    }
}

/// A hadith or dhikr in full, with its own words in bold where they can be
/// told apart from the chain (see `MatnEmphasis`); otherwise plain.
public struct MatnText: View {
    private let text: String
    private let size: CGFloat

    public init(_ text: String, size: CGFloat) {
        self.text = MatnEmphasis.display(text)
        self.size = size
    }

    public var body: some View {
        if let attributed = MatnEmphasis.attributed(text, size: size) {
            Text(attributed).font(.noorScaled(size))
        } else {
            Text(verbatim: text).font(.noorScaled(size))
        }
    }
}
