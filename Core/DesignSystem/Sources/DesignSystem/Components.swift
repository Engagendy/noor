import SwiftUI

/// Rub-el-hizb corner motif: two overlapping squares, one rotated 45°.
/// Used on the surah-header ornament frame corners (design 1a/1b).
public struct RubElHizbMark: View {
    var size: CGFloat
    var color: Color

    public init(size: CGFloat = 12, color: Color = NoorColor.accentGold) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        ZStack {
            Rectangle().stroke(color, lineWidth: 1)
            Rectangle().stroke(color, lineWidth: 1).rotationEffect(.degrees(45))
        }
        .frame(width: size * 0.55, height: size * 0.55)
        .frame(width: size, height: size)
        .background(NoorColor.bgPrimary)
    }
}

/// The single surah-header ornament frame — one design, used everywhere
/// (design rule: no per-surah frames).
public struct SurahOrnamentFrame<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .overlay(RoundedRectangle(cornerRadius: 1).stroke(NoorColor.accentGold, lineWidth: 1))
            .overlay(
                RoundedRectangle(cornerRadius: 1)
                    .stroke(NoorColor.accentGold.opacity(0.45), lineWidth: 1)
                    .padding(3)
            )
            .overlay(alignment: .topLeading) { RubElHizbMark().offset(x: -6, y: -6) }
            .overlay(alignment: .topTrailing) { RubElHizbMark().offset(x: 6, y: -6) }
            .overlay(alignment: .bottomLeading) { RubElHizbMark().offset(x: -6, y: 6) }
            .overlay(alignment: .bottomTrailing) { RubElHizbMark().offset(x: 6, y: 6) }
            .padding(6)
    }
}

/// Diamond (rotated square) surah-number badge from the index design (1g).
public struct SurahNumberBadge: View {
    let number: Int

    public init(_ number: Int) {
        self.number = number
    }

    public var body: some View {
        Text("\(number)")
            .font(.noorScaled(12, weight: .semibold).monospacedDigit())
            .foregroundStyle(NoorColor.accentGold)
            .frame(width: 30, height: 30)
            .background(
                Rectangle()
                    .stroke(NoorColor.accentGold.opacity(0.5), lineWidth: 1)
                    .rotationEffect(.degrees(45))
                    .frame(width: 22, height: 22)
            )
    }
}

/// Circled ayah-end marker with an Arabic-Indic numeral (designs 1b–1d).
public struct AyahEndMarker: View {
    let ayah: Int
    var size: CGFloat

    public init(_ ayah: Int, size: CGFloat = 24) {
        self.ayah = ayah
        self.size = size
    }

    public var body: some View {
        Text(verbatim: ayah.arabicIndic)
            .font(.noorScaled(size * 0.5))
            .foregroundStyle(NoorColor.accentGold)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(NoorColor.accentGold, lineWidth: 1.2))
    }
}

public extension Int {
    /// Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩) for ayah markers and Hijri numerals.
    var arabicIndic: String {
        String(String(self).map { char in
            guard let digit = char.wholeNumberValue else { return char }
            return Character(UnicodeScalar(0x0660 + digit)!)
        })
    }
}

/// The brand mihrab arch (app icon / splash geometry).
public struct MihrabShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 11) / 42 * rect.width,
                    y: rect.minY + (y - 6) / 52 * rect.height)
        }
        var path = Path()
        path.move(to: pt(11, 58))
        path.addLine(to: pt(11, 42))
        path.addCurve(to: pt(32, 6), control1: pt(11, 25), control2: pt(20, 13))
        path.addCurve(to: pt(53, 42), control1: pt(44, 13), control2: pt(53, 25))
        path.addLine(to: pt(53, 58))
        path.addLine(to: pt(11, 58))
        return path
    }
}

/// Small brand mark: the mihrab with its lamp.
public struct MihrabLogoMark: View {
    var size: CGFloat
    var archColor: Color
    var lampColor: Color

    public init(size: CGFloat = 36,
                archColor: Color = NoorColor.accentPrimary,
                lampColor: Color = NoorColor.accentGold) {
        self.size = size
        self.archColor = archColor
        self.lampColor = lampColor
    }

    public var body: some View {
        ZStack {
            MihrabShape()
                .stroke(archColor, style: StrokeStyle(lineWidth: size * 0.07, lineJoin: .round))
                .frame(width: size * 0.78, height: size)
            Circle()
                .fill(lampColor)
                .frame(width: size * 0.22, height: size * 0.22)
                .offset(y: -size * 0.12)
        }
    }
}

/// Elevated card treatment used across Today, study reader, and hadith cards.
public struct NoorCardStyle: ViewModifier {
    var cornerRadius: CGFloat

    public func body(content: Content) -> some View {
        content
            .background(NoorColor.bgElevated)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(NoorColor.inkPrimary.opacity(0.07), lineWidth: 1)
            )
    }
}

public extension View {
    func noorCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(NoorCardStyle(cornerRadius: cornerRadius))
    }
}

// MARK: - Arabic content block

/// Lays out a block of Arabic content (ayah, hadith, dhikr, tafsir…)
/// right-to-left and anchored to the right edge — whatever the UI
/// language. In the English UI SwiftUI's environment is LTR, so a bare
/// `.multilineTextAlignment(.leading)` + `.frame(alignment: .leading)`
/// pins Arabic to the LEFT; forcing the environment to RTL makes every
/// `.leading` inside resolve to the right, which is where Arabic starts.
///
/// - `.leading` (default): right-aligned, full width — body text.
/// - `.center`: centred (basmala, share card, a centred ayah on a card).
///
/// Apply it to the whole Arabic row when a badge (ayah number, play
/// button) accompanies the text: inside the block, the badge's `.leading`
/// slot is the right side. Card chrome (English title, buttons) stays
/// OUTSIDE the block so it follows the interface direction. In the Arabic
/// UI the environment is already RTL and nothing changes.
public struct ArabicBlock: ViewModifier {
    var alignment: TextAlignment

    public func body(content: Content) -> some View {
        content
            .multilineTextAlignment(alignment)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
            .environment(\.layoutDirection, .rightToLeft)
    }
}

public extension View {
    /// See `ArabicBlock`. Right-aligned by default; pass `.center` for
    /// designs that centre the Arabic (basmala, share card).
    func arabicBlock(alignment: TextAlignment = .leading) -> some View {
        modifier(ArabicBlock(alignment: alignment))
    }
}

// MARK: - Islamic geometric ornament (خاتم — the eight-pointed star)

/// One eight-pointed star (two overlapping rotated squares), the khatam
/// of classical Islamic geometry and mushaf illumination.
public struct EightPointStar: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.6
        for i in 0..<16 {
            let angle = CGFloat(i) * .pi / 8 - .pi / 2
            let radius = i.isMultiple(of: 2) ? outer : inner
            let point = CGPoint(x: center.x + cos(angle) * radius,
                                y: center.y + sin(angle) * radius)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// A quiet tiled star-lattice for card/surface backgrounds. Meant to sit
/// at very low opacity — ornament, never noise. Not for behind Quran text.
public struct IslamicLattice: View {
    let tint: Color
    let tile: CGFloat
    let lineWidth: CGFloat

    public init(tint: Color, tile: CGFloat = 56, lineWidth: CGFloat = 1) {
        self.tint = tint
        self.tile = tile
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas { context, size in
            let columns = Int(size.width / tile) + 2
            let rows = Int(size.height / tile) + 2
            for row in 0..<rows {
                for column in 0..<columns {
                    // Offset alternate rows for the classic star-and-cross rhythm.
                    let offsetX = row.isMultiple(of: 2) ? 0 : tile / 2
                    let origin = CGPoint(x: CGFloat(column) * tile - tile / 2 + offsetX,
                                         y: CGFloat(row) * tile - tile / 2)
                    let rect = CGRect(origin: origin, size: CGSize(width: tile * 0.82, height: tile * 0.82))
                    let star = EightPointStar().path(in: rect)
                    context.stroke(star, with: .color(tint), lineWidth: lineWidth)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Search snippets

/// A window of text with the matched run emphasised — the shared way every
/// search screen (Quran ayat, athkar) shows *why* a row matched.
///
/// The three parts are slices of one original string, so concatenating them
/// as `Text` runs keeps a single bidi paragraph: Arabic still shapes and
/// orders correctly, and the ellipses land on the visual outside.
public struct HighlightedSnippet: View {
    let before: String
    let match: String
    let after: String
    var truncatedStart = false
    var truncatedEnd = false
    var font: Font = .system(size: 15)
    var tint: Color = NoorColor.accentPrimary

    public init(before: String, match: String, after: String,
                truncatedStart: Bool = false, truncatedEnd: Bool = false,
                font: Font = .system(size: 15), tint: Color = NoorColor.accentPrimary) {
        self.before = before
        self.match = match
        self.after = after
        self.truncatedStart = truncatedStart
        self.truncatedEnd = truncatedEnd
        self.font = font
        self.tint = tint
    }

    /// Plain reading of the whole snippet, for the accessibility label.
    private var spoken: String {
        (truncatedStart ? "… " : "") + before + match + after + (truncatedEnd ? " …" : "")
    }

    public var body: some View {
        (Text(verbatim: truncatedStart ? "…" + before : before)
            + Text(verbatim: match).bold().foregroundStyle(tint)
            + Text(verbatim: truncatedEnd ? after + "…" : after))
            .font(font)
            .foregroundStyle(NoorColor.inkPrimary)
            .accessibilityLabel(Text(verbatim: spoken))
    }
}

// MARK: - Search field

/// The app's in-content search field — the same one the Quran index draws,
/// lifted out so the Learn area (hub, matn readers, tafsir/غريب القرآن)
/// does not redraw it three more times.
///
/// The placeholder is an overlaid `Text`, NOT `TextField`'s own prompt: the
/// system prompt anchors to the process language and ignores the RTL
/// environment, so in the Arabic interface it rendered left-to-right.
/// Alignment is `.leading` everywhere — it is already direction-aware, and
/// `isArabicUI ? .trailing : .leading` flips twice.
public struct NoorSearchField: View {
    @Binding private var text: String
    private let placeholder: Text
    private let autoFocus: Bool
    private let onSubmit: (() -> Void)?
    @FocusState private var focused: Bool

    /// `autoFocus` raises the keyboard when the field appears (a dedicated
    /// search screen); `onSubmit` fires on the keyboard's search key.
    public init(text: Binding<String>, placeholder: Text,
                autoFocus: Bool = false, onSubmit: (() -> Void)? = nil) {
        _text = text
        self.placeholder = placeholder
        self.autoFocus = autoFocus
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(NoorColor.inkSecondary)
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit { onSubmit?() }
                .task { if autoFocus { focused = true } }
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if text.isEmpty {
                        placeholder
                            .foregroundStyle(NoorColor.inkSecondary.opacity(0.8))
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(Text("Search"))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.bgElevated))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(NoorColor.inkPrimary.opacity(0.08), lineWidth: 1))
    }
}

/// One search result: the matching window with the term emphasised over the
/// reference it came from. Shared by every "search inside this content"
/// screen (matn readers, tafsir, غريب القرآن, the Learn hub) so a result
/// looks the same wherever it is found.
///
/// It takes the snippet's three slices rather than `ArabicSearch.Snippet`
/// because DesignSystem is a leaf module and must not pull in ContentDB
/// (GRDB + the bundled databases). Each feature module adds the one-line
/// convenience initialiser over its own import of ContentDB.
public struct SearchResultRow: View {
    private let before: String
    private let match: String
    private let after: String
    private let truncatedStart: Bool
    private let truncatedEnd: Bool
    private let reference: String
    private let isArabic: Bool
    private let font: Font

    public init(before: String, match: String, after: String,
                truncatedStart: Bool = false, truncatedEnd: Bool = false,
                reference: String, isArabic: Bool = true,
                font: Font = .noorScaled(16)) {
        self.before = before
        self.match = match
        self.after = after
        self.truncatedStart = truncatedStart
        self.truncatedEnd = truncatedEnd
        self.reference = reference
        self.isArabic = isArabic
        self.font = font
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            snippetView
            Text(verbatim: reference)
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
        }
        // `.leading` only: it is already direction-aware, so `isArabicUI ?
        // .trailing : .leading` would flip twice.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var snippetView: some View {
        let highlighted = HighlightedSnippet(
            before: before, match: match, after: after,
            truncatedStart: truncatedStart, truncatedEnd: truncatedEnd,
            font: font)
            .lineLimit(3)
        if isArabic {
            highlighted.arabicBlock()
        } else {
            highlighted
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

// MARK: - Readable measure on a big screen

/// Caps a reading column (or a one-column list) at a comfortable measure
/// when the window is regular width, and centres it. A 13-inch iPad is
/// nearly 1400pt wide: text set edge to edge there is a phone layout
/// stretched, not an iPad layout. Compact widths are untouched, so the
/// phone keeps exactly the layout it had.
public struct NoorReadableWidth: ViewModifier {
    let limit: CGFloat
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isRegular: Bool { sizeClass == .regular }
    #else
    private var isRegular: Bool { true }
    #endif

    public func body(content: Content) -> some View {
        content
            .frame(maxWidth: isRegular ? limit : .infinity)
            // Re-expand so the capped column sits in the MIDDLE of the
            // window, and carry the app background across the margins it
            // leaves (the window's own is not the reading surface).
            .frame(maxWidth: .infinity)
            .background(NoorColor.bgPrimary)
    }
}

public extension View {
    /// See `NoorReadableWidth`.
    func noorReadableWidth(_ limit: CGFloat = 820) -> some View {
        modifier(NoorReadableWidth(limit: limit))
    }
}


/// A slim, non-blocking "continue where you stopped" bar a screen shows at
/// its top edge. Tapping the body jumps; the trailing X dismisses it. Both
/// targets are 44pt; the title wraps with Dynamic Type.
public struct ResumeBanner: View {
    let title: Text
    let detail: String
    let onContinue: () -> Void
    let onDismiss: () -> Void

    public init(title: Text, detail: String,
                onContinue: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.onContinue = onContinue
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 0) {
            Button(action: onContinue) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.forward.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        title
                            .font(.noorScaled(14, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                            .multilineTextAlignment(.leading)
                        Text(verbatim: detail)
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("resume.banner.continue")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NoorColor.inkSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.accentPrimary.opacity(0.1)))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }
}
