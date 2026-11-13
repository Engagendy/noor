import ContentDB
import DesignSystem
import SwiftUI

/// One fragment of a continuous Quran flow: a word, an ayah-end marker, or
/// a hizb-quarter sign. Words come from splitting the checksummed Tanzil
/// text on spaces — layout only, the text itself is never altered.
public struct QuranFlowItem: Identifiable, Hashable {
    public enum Kind { case word, marker, quarter }
    public let id: Int
    public let surahId: Int
    public let ayah: Int
    public let text: String
    public let kind: Kind
    /// 1-based ordinal of this word within its ayah, counting only tokens
    /// that carry letters — the numbering the Madani layout's word
    /// positions use (the Tanzil text spaces off its pause marks, which
    /// take the preceding word's number). Lets the reading marker sit on
    /// the same line in every mode.
    public var wordIndex: Int = 1
    /// Where this fragment starts inside its ayah's stored text, counted in
    /// Unicode scalars — the coordinate system the bundled tajweed spans use.
    /// Measured against the FULL stored text even when a leading basmala was
    /// stripped for display, so the two always line up. `0` for `.marker` and
    /// `.quarter`, which are not part of the stored text.
    public let scalarStart: Int

    public init(id: Int, surahId: Int, ayah: Int, text: String, kind: Kind,
                scalarStart: Int = 0) {
        self.id = id
        self.surahId = surahId
        self.ayah = ayah
        self.text = text
        self.kind = kind
        self.scalarStart = scalarStart
    }

    /// Reciting/selection key used across the readers.
    public var key: Int { surahId * 1000 + ayah }
}

public enum QuranFlow {
    /// Unicode general category L* — a token with none of these (a pause
    /// mark standing alone) is not a word of its own.
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return false
        }
    }

    /// The numbered words of an ayah body: `tokens` is the text split on
    /// spaces (untouched), `wordAt[n - 1]` the index in `tokens` of word
    /// number `n` — the same numbering `items` gives `wordIndex`, counting
    /// only tokens that carry a letter.
    public static func numberedWords(_ body: String) -> (tokens: [String], wordAt: [Int]) {
        let tokens = body.split(separator: " ").map(String.init)
        let wordAt = tokens.indices.filter { tokens[$0].unicodeScalars.contains(where: isLetter) }
        return (tokens, wordAt)
    }

    /// Builds the flow fragments for a run of verses.
    ///
    /// - Parameters:
    ///   - verses: verses in ayah order (already scoped to a page/surah).
    ///   - basmalaToStrip: when the caller draws its own basmala line, the
    ///     verified DB basmala so the copy stored inside ayah 1's text is
    ///     not rendered twice (see `BasmalaPrefix`). The DB is untouched.
    ///   - isQuarterStart: `surahId * 1000 + ayah` → is a hizb quarter start.
    public static func items(verses: [Verse],
                             basmalaToStrip: String? = nil,
                             isQuarterStart: (Int) -> Bool = { _ in false }) -> [QuranFlowItem] {
        var items: [QuranFlowItem] = []
        var index = 0
        var wordIndex = 0
        func add(_ surahId: Int, _ ayah: Int, _ text: String,
                 _ kind: QuranFlowItem.Kind, _ scalarStart: Int = 0) {
            if kind == .word, text.unicodeScalars.contains(where: Self.isLetter) {
                wordIndex += 1
            }
            var item = QuranFlowItem(id: index, surahId: surahId, ayah: ayah,
                                     text: text, kind: kind,
                                     scalarStart: scalarStart)
            item.wordIndex = max(wordIndex, 1)
            items.append(item)
            index += 1
        }
        for verse in verses {
            wordIndex = 0
            if isQuarterStart(verse.surahId * 1000 + verse.ayah) {
                add(verse.surahId, verse.ayah, "۞", .quarter)
            }
            let body: String
            if verse.ayah == 1, let basmalaToStrip {
                body = BasmalaPrefix.strippingLeadingBasmala(from: verse.text,
                                                            basmala: basmalaToStrip)
            } else {
                body = verse.text
            }
            // The basmala (when stripped) is a prefix of the stored text, so
            // every offset inside `body` sits this many scalars further into
            // the stored ayah that the tajweed spans are indexed against.
            let scalarShift = verse.text.unicodeScalars.count - body.unicodeScalars.count
            let bodyScalars = body.unicodeScalars
            for word in body.split(separator: " ") {
                let offset = bodyScalars.distance(from: bodyScalars.startIndex,
                                                  to: word.startIndex)
                add(verse.surahId, verse.ayah, String(word), .word,
                    offset + scalarShift)
            }
            // No synthetic sajdah sign: the Tanzil text of every sajdah ayah
            // already ends with ۩ (U+06E9), so appending one would double it.
            add(verse.surahId, verse.ayah,
                "\u{2067}﴿\(verse.ayah.arabicIndic)﴾\u{2069}", .marker)
        }
        return items
    }
}

/// Read-only continuous Quran flow, laid out word by word right-to-left.
///
/// This is the known-good rendering path: every fragment is its own
/// `Text(verbatim:)` placed by `RTLFlowLayout`, so no bidi run ever spans
/// two fragments and no localisation lookup is ever done on Quranic text.
/// Concatenating runs into one giant `Text` (`Text + Text`) instead is what
/// produced mangled Arabic in the kids reader — never reintroduce it.
public struct QuranFlowText: View {
    public let items: [QuranFlowItem]
    public let fontSize: CGFloat
    /// `surahId * 1000 + ayah` of the ayah being recited, if any.
    public var highlightKey: Int?
    /// Tajweed spans per `surahId * 1000 + ayah`. Empty = colouring off.
    public var tajweed: [Int: [TajweedSpan]]
    /// Report each word's place for the reader's line-by-line marker.
    let reportsMarkerTargets: Bool
    /// Ayat (`surahId * 1000 + ayah`) whose end marker carries a small dot.
    public var markedKeys: Set<Int> = []
    /// When set, a long press on ANY fragment of an ayah reports that
    /// ayah's key — the same per-word hit mapping the main reader's
    /// tappable flow uses (each word knows its own ayah, so no glyph
    /// geometry is ever needed). Nil = read-only, no gesture attached.
    public var onLongPressAyah: ((Int) -> Void)?
    /// Word meanings (the main reader only): which words carry a gloss,
    /// which are under the open card, and the tap that asks for one. With
    /// no tap handler the flow keeps exactly its gesture-free hierarchy.
    var isHinted: ((QuranFlowItem) -> Bool)?
    var activeWords: ActiveWords?
    var onTapWord: ((QuranFlowItem) -> Void)?

    public init(items: [QuranFlowItem], fontSize: CGFloat, highlightKey: Int? = nil,
                tajweed: [Int: [TajweedSpan]] = [:]) {
        self.init(items: items, fontSize: fontSize, highlightKey: highlightKey,
                  tajweed: tajweed, reportsMarkerTargets: false)
    }

    /// Flow with per-ayah long press and end-of-ayah dots (kids reader).
    public init(items: [QuranFlowItem], fontSize: CGFloat, highlightKey: Int? = nil,
                markedKeys: Set<Int>, onLongPressAyah: ((Int) -> Void)?) {
        self.init(items: items, fontSize: fontSize, highlightKey: highlightKey,
                  tajweed: [:], reportsMarkerTargets: false)
        self.markedKeys = markedKeys
        self.onLongPressAyah = onLongPressAyah
    }

    init(items: [QuranFlowItem], fontSize: CGFloat, highlightKey: Int? = nil,
         tajweed: [Int: [TajweedSpan]] = [:], reportsMarkerTargets: Bool,
         isHinted: ((QuranFlowItem) -> Bool)? = nil, activeWords: ActiveWords? = nil,
         onTapWord: ((QuranFlowItem) -> Void)? = nil) {
        self.isHinted = isHinted
        self.activeWords = activeWords
        self.onTapWord = onTapWord
        self.reportsMarkerTargets = reportsMarkerTargets
        self.items = items
        self.fontSize = fontSize
        self.highlightKey = highlightKey
        self.tajweed = tajweed
    }

    public var body: some View {
        RTLFlowLayout(horizontalSpacing: fontSize * 0.3,
                      verticalSpacing: fontSize * NoorMetrics.quranLineSpacingFactor) {
            ForEach(items) { item in
                QuranFlowWord(item: item,
                              font: NoorFont.quran(size: item.kind == .word
                                                   ? fontSize : fontSize * 0.62),
                              isReciting: highlightKey == item.key,
                              spans: tajweed[item.key] ?? [])
                    .markerTarget(item.key, word: item.wordIndex,
                                  enabled: reportsMarkerTargets && item.kind == .word)
                    .overlay(alignment: .top) {
                        if item.kind == .marker, markedKeys.contains(item.key) {
                            Circle()
                                .fill(NoorColor.accentPrimary)
                                .frame(width: 7, height: 7)
                                .offset(y: -6)
                                .accessibilityHidden(true)
                        }
                    }
                    .modifier(AyahLongPress(key: item.key, action: onLongPressAyah))
                    .modifier(WordMeaningTap(
                        item: item,
                        hinted: item.kind == .word && (isHinted?(item) ?? false),
                        active: item.kind == .word
                            && (activeWords?.contains(key: item.key, word: item.wordIndex) ?? false),
                        action: onTapWord))
            }
        }
        // Positions are computed right-to-left by the layout itself.
        .environment(\.layoutDirection, .leftToRight)
        .frame(maxWidth: .infinity)
    }
}

/// Attaches the per-ayah long press only when there is an action, so the
/// read-only flows keep exactly their previous (gesture-free) hierarchy.
private struct AyahLongPress: ViewModifier {
    let key: Int
    let action: ((Int) -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content
                // The inter-word gap belongs to the word too, so a press
                // between two words of one ayah still lands on it.
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.6) { action(key) }
        } else {
            content
        }
    }
}

/// Attaches the word-meaning hint and tap only when the reader asked for
/// them, so every other flow (the kids reader, share cards) is unchanged.
private struct WordMeaningTap: ViewModifier {
    let item: QuranFlowItem
    let hinted: Bool
    let active: Bool
    let action: ((QuranFlowItem) -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content
                .modifier(WordMeaningDecor(hinted: hinted, active: active))
                .contentShape(Rectangle())
                .onTapGesture { action(item) }
        } else {
            content
        }
    }
}

/// One fragment of the flow, tinted.
///
/// Both flow renderers (`QuranFlowText` and the reader's tappable copy) go
/// through this so the two can never drift apart on colouring. When there is
/// nothing to tint it renders exactly the previous `Text(verbatim:)`; only
/// when tajweed spans actually cover the word does it build an
/// `AttributedString`, which keeps the whole word in ONE `Text` so shaping and
/// the bidi run stay intact.
struct QuranFlowWord: View {
    let item: QuranFlowItem
    /// Resolved by the call site: the two flow renderers size the hizb-quarter
    /// sign differently and that predates this view, so neither is changed.
    let font: Font
    let isReciting: Bool
    let spans: [TajweedSpan]

    /// The recitation highlight deliberately wins over tajweed: knowing which
    /// ayah is being played matters more than the rules while audio runs.
    private var plainColor: Color {
        guard item.kind == .word else { return NoorColor.accentGold }
        return isReciting ? NoorColor.accentPrimary : NoorColor.inkPrimary
    }

    private var covering: [TajweedSpan] {
        guard item.kind == .word, !isReciting, !spans.isEmpty else { return [] }
        return TajweedColoring.spans(spans,
                                     overlapping: item.scalarStart,
                                     length: item.text.unicodeScalars.count)
    }

    var body: some View {
        let covering = covering
        if covering.isEmpty {
            Text(verbatim: item.text)
                .font(font)
                .foregroundStyle(plainColor)
        } else {
            Text(TajweedColoring.attributed(word: item.text,
                                            scalarStart: item.scalarStart,
                                            spans: covering,
                                            base: plainColor))
                .font(font)
        }
    }
}

/// Wrapping layout that fills rows from the RIGHT edge (mushaf order).
public struct RTLFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 10

    public init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 10) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                             cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                y += rowHeight + verticalSpacing
                x = 0
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                              subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.width, x > 0 {
                y += rowHeight + verticalSpacing
                x = 0
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: bounds.maxX - x - size.width, y: bounds.minY + y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
