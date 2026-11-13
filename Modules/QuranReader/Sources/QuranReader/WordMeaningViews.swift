import ContentDB
import DesignSystem
import SwiftUI

/// Printed word ↔ text word numbers.
///
/// The page layout numbers the glyph groups it prints, and in a handful of
/// ayat one group holds two words of the text (8:6, 13:37, 37:130 at the
/// time of writing). Everywhere else the two numberings are identical, so
/// this is an identity map except for those ayat, which it discovers from
/// the bundled data rather than listing.
@MainActor
final class PrintedWordMap {
    private var merged: Set<Int>?
    /// Per affected ayah: printed position → the text words it covers.
    private var spans: [Int: [Int: ClosedRange<Int>]] = [:]

    private func spans(_ layout: PageLayoutDatabase, surahId: Int, ayah: Int) -> [Int: ClosedRange<Int>]? {
        let key = surahId * 1000 + ayah
        if merged == nil { merged = (try? layout.ayatWithMergedWords()) ?? [] }
        guard merged?.contains(key) == true else { return nil }
        if let cached = spans[key] { return cached }
        var map: [Int: ClosedRange<Int>] = [:]
        var next = 1
        for word in (try? layout.words(surahId: surahId, ayah: ayah)) ?? [] {
            let count = max(QuranFlow.numberedWords(word.text).wordAt.count, 1)
            map[word.position] = next...(next + count - 1)
            next += count
        }
        spans[key] = map
        return map
    }

    /// The text word numbers a printed position covers.
    func textWords(_ layout: PageLayoutDatabase?, surahId: Int, ayah: Int, position: Int) -> ClosedRange<Int> {
        guard let layout, let map = spans(layout, surahId: surahId, ayah: ayah) else {
            return position...position
        }
        return map[position] ?? position...position
    }

    /// The printed positions that cover any of `words` (text numbering).
    func positions(_ layout: PageLayoutDatabase?, surahId: Int, ayah: Int, covering words: Set<Int>) -> Set<Int> {
        guard let layout, let map = spans(layout, surahId: surahId, ayah: ayah) else { return words }
        return Set(map.filter { !words.isDisjoint(with: $0.value) }.keys)
    }
}

/// The words of one ayah a meaning card is open for.
struct ActiveWords: Equatable {
    /// `surahId * 1000 + ayah`.
    let key: Int
    let words: ClosedRange<Int>

    func contains(key: Int, word: Int) -> Bool {
        self.key == key && words.contains(word)
    }
}

/// What the reader's meaning card shows for one tapped word (or the phrase
/// it belongs to).
struct WordCard: Equatable {
    let surahId: Int
    let ayah: Int
    let words: ClosedRange<Int>
    /// The covered words, VERBATIM from the bundled DB text of the ayah —
    /// never the edition's own spelling, never rebuilt.
    let title: String
    /// The غريب القرآن gloss (Arabic), when the edition has one.
    let meaning: String?
    /// The bundled English word gloss, for a non-Arabic interface.
    let gloss: String?

    var active: ActiveWords { ActiveWords(key: surahId * 1000 + ayah, words: words) }
}

/// The decoration a flow word gets when word meanings are on: a faint
/// dotted underline where the edition has a gloss, and a soft wash on the
/// words the open card is about.
struct WordMeaningDecor: ViewModifier {
    let hinted: Bool
    let active: Bool

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(active ? NoorColor.accentGold.opacity(0.26) : Color.clear)
                    .padding(.horizontal, -2)
            )
            .overlay(alignment: .bottom) {
                if hinted {
                    Line()
                        .stroke(NoorColor.accentGold.opacity(active ? 0.95 : 0.6),
                                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [0.5, 3.5]))
                        .frame(height: 1.2)
                        .offset(y: 3)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + 1, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.midY))
            return path
        }
    }
}

/// One word's meaning, floating over the bottom of the page. Not a sheet on
/// purpose: the page stays readable and tappable behind it, so the next word
/// is one tap away and only ever one meaning is on screen.
struct WordMeaningCard: View {
    let card: WordCard
    /// The interface's own direction (the reader content is forced RTL).
    let direction: LayoutDirection
    /// Step to the previous / next glossed word of the same ayah. Nil at
    /// either end; both nil hides the pair.
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    let onTafsir: () -> Void
    let onClose: () -> Void

    /// `chevron.backward` / `.forward` mirror with the interface direction:
    /// forward points left in Arabic, right in English.
    private func stepButton(_ symbol: String, label: LocalizedStringKey,
                            action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(action == nil ? NoorColor.inkSecondary.opacity(0.35)
                                               : NoorColor.accentPrimary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(NoorColor.bgPrimary))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .accessibilityLabel(label)
    }

    private var glossBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let meaning = card.meaning {
                Text(verbatim: meaning)
                    .font(.noorScaled(17))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .lineSpacing(7)
                    .arabicBlock()
                    .textSelection(.enabled)
            }
            if let gloss = card.gloss {
                Text(verbatim: gloss)
                    .font(NoorFont.translation)
                    .foregroundStyle(card.meaning == nil ? NoorColor.inkPrimary : NoorColor.inkSecondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: card.title)
                    .font(NoorFont.quran(size: 24))
                    .foregroundStyle(NoorColor.accentPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .rightToLeft)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(NoorColor.bgPrimary))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            // Short glosses size the card; a long one scrolls inside it
            // instead of covering the page.
            ViewThatFits(in: .vertical) {
                glossBody
                ScrollView { glossBody }
            }
            .frame(maxHeight: 190)
            HStack(spacing: 8) {
                if card.meaning != nil {
                    // The edition's own name, as the tafsir picker shows it.
                    Text(verbatim: "الميسر في الغريب")
                        .font(.noorScaled(12))
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                Spacer(minLength: 8)
                if onPrevious != nil || onNext != nil {
                    stepButton("chevron.backward", label: "Previous word", action: onPrevious)
                    stepButton("chevron.forward", label: "Next word", action: onNext)
                }
                Button(action: onTafsir) {
                    Label("Tafsir", systemImage: "book")
                        .font(.noorScaled(13, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(NoorColor.bgElevated)
                .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(NoorColor.accentGold.opacity(0.35), lineWidth: 0.8)
        )
        .frame(maxWidth: 560)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .environment(\.layoutDirection, direction)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Word meaning")
    }
}

#Preview("Word meaning card — AR RTL") {
    // Non-Quranic placeholder Arabic only — real words come from the DB.
    WordMeaningCard(
        card: WordCard(surahId: 1, ayah: 1, words: 1...1, title: "كلمة تجريبية",
                       meaning: "شرح تجريبي قصير للمعاينة فقط.", gloss: nil),
        direction: .rightToLeft, onTafsir: {}, onClose: {})
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
        .padding(.vertical, 40)
        .background(NoorColor.bgPrimary)
}

#Preview("Word meaning card — EN LTR") {
    WordMeaningCard(
        card: WordCard(surahId: 1, ayah: 1, words: 1...2, title: "كلمة تجريبية",
                       meaning: "شرح تجريبي قصير للمعاينة فقط.", gloss: "a sample gloss"),
        direction: .leftToRight, onTafsir: {}, onClose: {})
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
        .padding(.vertical, 40)
        .background(NoorColor.bgPrimary)
}
