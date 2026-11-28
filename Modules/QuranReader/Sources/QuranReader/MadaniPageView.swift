import ContentDB
import DesignSystem
import CoreText
import SwiftUI

/// Pixel-faithful Madani page: the page's QCF v1 font renders each line's
/// glyphs exactly as printed in the mushaf.
struct MadaniPageView: View {
    let page: Int
    let layout: PageLayoutDatabase?
    let fontStore: PageFontStore
    /// Arabic surah name for injected header lines.
    var surahName: (Int) -> String = { _ in "" }
    /// Basmala text (from the verified DB) for injected basmala lines.
    var basmala: String?
    /// surah*1000+ayah to softly highlight (arrival from search/bookmarks).
    var highlightKey: Int?
    /// User highlights, surah*1000+ayah → colour index 1...4. Drawn through
    /// the same per-line wash as `highlightKey` (which always wins).
    var markHighlights: [Int: Int] = [:]
    /// Plain tap on the page (chrome toggle / close panels).
    var onTap: (() -> Void)?
    /// Printed line the reading marker sits on, when it is on THIS page.
    var markerLine: Int?
    /// A marker exists somewhere — the parked ribbon on other pages then
    /// takes the reader back to it on tap.
    var hasMarker = false
    /// The ribbon was dropped on (or VoiceOver-adjusted to) this line. Nil
    /// hides the ribbon altogether.
    var onPlaceMarker: ((PageLine) -> Void)?
    /// Tap on the parked ribbon of a page that does not hold the marker.
    var onJumpToMarker: (() -> Void)?
    /// VoiceOver label of an ayah on this page ("Al-Baqarah, ayah 5").
    var ayahTitle: (PageLine.Ref) -> String = { String(localized: "Ayah \($0.ayah)") }
    /// VoiceOver value of an ayah: its verified text from the bundled DB
    /// (the page-font glyph codes are not readable text). Never generated.
    var ayahText: (PageLine.Ref) -> String? = { _ in nil }
    /// Surah name read by VoiceOver on a surah's header row.
    var surahDisplayName: (Int) -> String = { _ in "" }
    /// Word meanings: the word numbers of an ayah (surah, ayah) that carry a
    /// gloss. Nil = the feature is off and the page is drawn untouched.
    var glossedWords: ((Int, Int) -> Set<Int>)?
    /// Words under the open meaning card.
    var activeWords: ActiveWords?
    /// A printed word was tapped. True when the reader showed its meaning;
    /// otherwise the tap falls through to `onTap` as before.
    var onTapWord: ((PageLine.WordRef) -> Bool)?
    /// Long-pressing a line reports exactly the ayat on that line.
    var onLongPressLine: (([PageLine.Ref]) -> Void)?

    /// How one line is fitted to the column: the scale its glyphs are drawn
    /// at and the gap shared out between its words. ONE implementation for
    /// drawing and for resolving a tap, so the two can never disagree.
    private static func lineFit(total: CGFloat, count: Int, width: CGFloat,
                                pageScale: CGFloat) -> (scale: CGFloat, gap: CGFloat) {
        let target = width * columnFill
        // The page's shared scale already fits every line; the second
        // branch is a float-rounding safety net so a line can never clip.
        let scale = total * pageScale > target ? target / total : pageScale
        let justify = total * scale >= width * 0.55
        let slack = max(target - total * scale, 0)
        let gap = justify && count > 1 ? slack / CGFloat(count - 1) : 0
        return (scale, gap)
    }

    /// Which glyph group of `line` sits under `x` (in the row's own space).
    private func wordIndex(_ line: PageLine, atX x: CGFloat, rowWidth: CGFloat,
                           fontSize: CGFloat, width: CGFloat, pageScale: CGFloat) -> Int? {
        let words = lineWords(line)
        guard words.count == line.wordRefs.count else { return nil }
        let outlines = GlyphMetrics.outlines(words, page: page, size: fontSize)
        let total = outlines.reduce(0) { $0 + $1.advance }
        guard total > 0 else { return nil }
        let fit = Self.lineFit(total: total, count: words.count, width: width, pageScale: pageScale)
        let blockWidth = total * fit.scale + fit.gap * CGFloat(max(words.count - 1, 0))
        var right = (rowWidth + blockWidth) / 2           // right edge, RTL
        for (index, outline) in outlines.enumerated() {
            let left = right - outline.advance * fit.scale
            if x >= left - fit.gap / 2, x <= right + fit.gap / 2 { return index }
            right = left - fit.gap
        }
        return nil
    }

    /// Per glyph group of a line: does it carry a gloss, is it under the card.
    private func wordMarks(_ line: PageLine, count: Int) -> [(hinted: Bool, active: Bool)] {
        guard glossedWords != nil || activeWords != nil, count == line.wordRefs.count else { return [] }
        return line.wordRefs.map { ref in
            guard ref.isWord else { return (false, false) }
            let hinted = glossedWords?(ref.surahId, ref.ayah).contains(ref.position) ?? false
            let active = activeWords?.contains(key: ref.surahId * 1000 + ref.ayah,
                                               word: ref.position) ?? false
            return (hinted, active)
        }
    }

    /// VoiceOver: which ayat this printed line carries (the QCF glyph
    /// codes themselves are not readable text).
    private func lineLabel(_ line: PageLine) -> String {
        guard let first = line.ayahRefs.first else { return "" }
        let last = line.ayahRefs.last ?? first
        return first.ayah == last.ayah
            ? String(localized: "Ayah \(first.ayah)")
            : String(localized: "Ayahs \(first.ayah) to \(last.ayah)")
    }

    /// One printed line, justified edge to edge like the Madani print.
    ///
    /// Drawing the line as a single run renders it at the font's natural
    /// advance, so a line that happens to be narrower than the column floats
    /// short and centered (visible from page 354 onward). Instead each word is
    /// placed by us and the slack is shared between the gaps — the same
    /// algorithm the Android reader uses, so both platforms match the print.
    /// Short closing lines stay centered rather than being stretched apart.
    ///
    /// `width` is the page's column (see `columnWidth` in `body`), which is
    /// narrower than the screen when the page is height-bound; both the
    /// justification target and the 55 % centring threshold are measured
    /// against it, and the line is centred in the row, so a narrow page
    /// sits as a centred block like the print's frame.
    ///
    /// `pageScale` is the ONE scale the whole page prints at (see
    /// `GlyphMetrics.pageScale`). Sizing each line on its own made a surah's
    /// short closing line — which never needs shrinking — tower over the
    /// full-width lines that did (pages 595, 602). In the printed mushaf every
    /// glyph on a page shares one size; only the gaps between words change.
    @ViewBuilder
    private func justifiedLine(_ line: PageLine,
                               fontSize: CGFloat,
                               width: CGFloat,
                               pageScale: CGFloat,
                               pageInk: (top: CGFloat, bottom: CGFloat)) -> some View {
        let fontName = PageFontStore.fontName(page: page)
        let words = lineWords(line)
        let total = GlyphMetrics.total(words, page: page, size: fontSize)
        if total <= 0 {
            // Could not measure: fall back to the single run, which SwiftUI
            // shrinks to fit. Unjustified but never overflowing.
            Text(verbatim: "\u{2067}" + lineGlyphs(line) + "\u{2069}")
                // fixedSize, NOT size: `Font.custom(_:size:)` scales with the
                // user's Dynamic Type setting, so the text drawn is larger
                // than the size measured against and the line overflows. A
                // mushaf page is a fixed 15-row grid already sized to the
                // screen, so it must not scale a second time.
                .font(.custom(fontName, fixedSize: fontSize * pageScale))
                .foregroundStyle(NoorColor.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        } else {
            let fit = Self.lineFit(total: total, count: words.count, width: width, pageScale: pageScale)
            let scale = fit.scale
            let gap = fit.gap
            let marks = wordMarks(line, count: words.count)
            // Drawn as glyph outlines, not Text views: a QCF glyph can reach
            // past its own advance (the final letter of الرحمن on page 1), and
            // both Text and its Compose counterpart clip that overhang.
            // Outlines fill wherever the ink is, and Dynamic Type never
            // enters into it.
            let outlines = GlyphMetrics.outlines(words, page: page, size: fontSize)
            Canvas { context, canvasSize in
                let blockWidth = total * scale + gap * CGFloat(max(words.count - 1, 0))
                var x = (canvasSize.width + blockWidth) / 2           // right edge, RTL
                // Baseline from the page's INK extent, not the font's nominal
                // ascent/descent: QCF marks that ride high (the maddah over
                // ٱلٓمٓ, the superscript marks on the basmala line) reach above
                // the ascent, and a Canvas clips to its own bounds, so they
                // came out sliced flat. Measured page-wide, so every row keeps
                // the same baseline instead of jittering per line.
                let baseline = (canvasSize.height - (pageInk.top + pageInk.bottom) * scale) / 2
                    + pageInk.top * scale
                for (index, word) in outlines.enumerated() {
                    x -= word.advance * scale
                    // Word meanings: decoration only, drawn UNDER the glyphs —
                    // the printed outlines themselves are never altered.
                    if marks.indices.contains(index) {
                        let mark = marks[index]
                        let wordWidth = word.advance * scale
                        if mark.active {
                            let pad = min(gap, 6) / 2
                            let wash = CGRect(x: x - pad, y: 2, width: wordWidth + pad * 2,
                                              height: max(canvasSize.height - 4, 0))
                            context.fill(Path(roundedRect: wash, cornerRadius: 5),
                                         with: .color(NoorColor.accentGold.opacity(0.26)))
                        }
                        if mark.hinted {
                            var underline = Path()
                            underline.move(to: CGPoint(x: x + 2, y: canvasSize.height - 2))
                            underline.addLine(to: CGPoint(x: x + wordWidth - 2, y: canvasSize.height - 2))
                            context.stroke(underline,
                                           with: .color(NoorColor.accentGold.opacity(mark.active ? 0.95 : 0.6)),
                                           style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [0.5, 3.5]))
                        }
                    }
                    // Font units are y-up; the canvas is y-down.
                    let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: x, ty: baseline)
                    context.fill(Path(word.path).applying(transform), with: .color(NoorColor.inkPrimary))
                    x -= gap
                }
            }
        }
    }

    /// v1 fonts consume the v1 codes; v2 fonts the v2 codes — always from
    /// the SAME observed variant the font name uses, never mixed.
    private func lineGlyphs(_ line: PageLine) -> String {
        if fontVariant == "v1" { return line.glyphs }
        return line.glyphsV2.isEmpty ? line.glyphs : line.glyphsV2
    }

    /// The per-word split of `lineGlyphs`, under the very same variant rule.
    /// Falls back to the whole line as one word so a page can never blank out.
    private func lineWords(_ line: PageLine) -> [String] {
        if fontVariant == "v1" {
            return line.words.isEmpty ? [line.glyphs] : line.words
        }
        if line.glyphsV2.isEmpty {
            return line.words.isEmpty ? [line.glyphs] : line.words
        }
        return line.wordsV2.isEmpty ? [line.glyphsV2] : line.wordsV2
    }

    /// Line the ribbon is being dragged over (live preview), else nil.
    @State private var dragLine: Int?
    /// The line the ribbon shows on: the drag preview, else the marker.
    private var ribbonLine: Int? { dragLine ?? markerLine }

    /// Soft gold wash of the marked line; the recitation wash wins.
    private func lineFill(_ line: PageLine) -> Color {
        if isHighlighted(line) { return NoorColor.stateReciting }
        if !markHighlights.isEmpty,
           let index = line.ayahRefs.lazy.compactMap({ markHighlights[$0.surahId * 1000 + $0.ayah] }).first,
           let tint = NoorColor.highlight(index) {
            return tint
        }
        if line.line == ribbonLine { return NoorColor.accentGold.opacity(0.16) }
        return .clear
    }

    /// Nearest ayah-carrying line to row `index` — headers and basmalas
    /// cannot hold the marker, so the ribbon snaps past them.
    private func nearestWordsLine(toRow index: Int) -> PageLine? {
        guard !lines.isEmpty else { return nil }
        let clamped = min(max(index, 0), lines.count - 1)
        for distance in 0..<lines.count {
            for candidate in [clamped - distance, clamped + distance]
            where lines.indices.contains(candidate) && lines[candidate].kind == .words {
                return lines[candidate]
            }
        }
        return nil
    }

    /// The ayah line under a vertical position in the page's space.
    private func line(atY y: CGFloat, rowHeight: CGFloat, top: CGFloat) -> PageLine? {
        nearestWordsLine(toRow: Int(((y - top) / rowHeight).rounded(.down)))
    }

    /// The ribbon on the page's leading edge (the right, in the RTL reader).
    /// Drag vertically: it snaps line by line with a live wash and marks
    /// the line it is dropped on. On a page without the marker it parks,
    /// faded, by the first line; tapping it there goes back to the marker.
    /// A high-priority gesture, so a drag on it never turns the page.
    @ViewBuilder
    private func markerRibbon(rowHeight: CGFloat, top: CGFloat) -> some View {
        if let onPlaceMarker {
            let rowIndex = ribbonLine.flatMap { line in lines.firstIndex { $0.line == line } }
            let parkedIndex = lines.firstIndex { $0.kind == .words } ?? 0
            let y = top + rowHeight * (CGFloat(rowIndex ?? parkedIndex) + 0.5)
            let active = rowIndex != nil
            RibbonShape()
                .fill(NoorColor.accentGold)
                .frame(width: 15, height: min(max(rowHeight * 0.8, 22), 34))
                .shadow(color: .black.opacity(active ? 0.18 : 0), radius: 1.5, y: 1)
                .opacity(active ? 1 : 0.4)
                // 44 pt target around the slim ribbon, which hugs the
                // page edge (leading = the right edge in this RTL reader).
                .frame(width: 44, height: 44, alignment: .leading)
                .contentShape(Rectangle())
                .offset(y: y - 22)
                .animation(.easeOut(duration: 0.12), value: y)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.pageSpace))
                        .onChanged { value in
                            guard abs(value.translation.height) > 4 || dragLine != nil else { return }
                            dragLine = line(atY: value.location.y, rowHeight: rowHeight, top: top)?.line
                        }
                        .onEnded { value in
                            defer { dragLine = nil }
                            if dragLine == nil {
                                // A tap: back to the marker from elsewhere.
                                if !active, hasMarker { onJumpToMarker?() }
                                return
                            }
                            if let line = line(atY: value.location.y, rowHeight: rowHeight, top: top) { onPlaceMarker(line) }
                        })
                .sensoryFeedback(.selection, trigger: dragLine) { _, new in new != nil }
                .accessibilityElement()
                .accessibilityLabel("Reading marker")
                .accessibilityValue(active ? lineLabel(lines[rowIndex ?? 0]) : "")
                .accessibilityHint("Drag to the line you stopped at")
                .accessibilityAdjustableAction { direction in
                    let from = rowIndex ?? parkedIndex - 1
                    let step = direction == .increment ? 1 : -1
                    var index = from + step
                    while lines.indices.contains(index), lines[index].kind != .words { index += step }
                    if lines.indices.contains(index) { onPlaceMarker(lines[index]) }
                }
        }
    }

    private static let pageSpace = "madaniPage"

    private func isHighlighted(_ line: PageLine) -> Bool {
        guard let highlightKey else { return false }
        return line.ayahRefs.contains {
            $0.surahId * 1000 + $0.ayah == highlightKey
        }
    }

    /// Side margin of the printed page.
    private static let pageMargin: CGFloat = 16
    /// Share of the column a justified line reaches: a hair short of the
    /// edge so antialiasing never grazes the margin.
    private static let columnFill: CGFloat = 0.995

    @State private var lines: [PageLine] = []
    /// Read from the observable store (not @State copies) so the page
    /// re-renders the moment a download finished by a neighbour's prefetch
    /// lands, instead of sticking on the spinner.
    private var fontReady: Bool { fontStore.readyPages.contains(page) }
    private var fontFailed: Bool { fontStore.failedPages.contains(page) }
    /// Bumped to re-run `ensure` after a failed font download (tap or auto
    /// retry) — `.task(id:)` alone only fires on page/variant change.
    @State private var attempt = 0
    /// Quiet automatic re-download attempts before the page settles on the
    /// Retry button.
    private static let autoRetries = 3
    /// Re-registers and re-renders when the mushaf typeface changes.
    @AppStorage("mushaf.font") private var fontVariant = "v2"

    var body: some View {
        GeometryReader { geometry in
            // Every printed line must fit: bound the size by height (15 rows)
            // AND width, so no line is ever clipped or dropped.
            // Breathing room down both sides, like the printed page. Every
            // measurement below works from the remaining width, never the
            // full screen, so justified lines stop at the margin.
            let contentWidth = geometry.size.width - Self.pageMargin * 2
            let rowHeight = geometry.size.height / CGFloat(max(lines.count, 15))
            let fontSize = min(contentWidth / 9.8, rowHeight * 0.72)
            // How far the page's ink really reaches above and below the
            // baseline — measured once per (page, variant, size) and cached.
            let pageInk = GlyphMetrics.pageInk(lines,
                                               page: page,
                                               size: fontSize,
                                               words: lineWords)
            // One glyph size for the whole page: the tightest of the
            // column fit and the ROW fit. `fontSize` above is only a nominal
            // bound (ascent + descent ≈ 1.2 × size); the real ink of a dense
            // page reaches ~2 × size, so on a wide page like an iPad — where
            // the column never forces a shrink — every row's ink overran the
            // row and consecutive lines cut each other. The phone was merely
            // lucky: its narrow column shrank pages to ~0.67, which happened
            // to fit. Measured once per (page, variant, size, column width,
            // row height) — never per redraw.
            let pageScale = GlyphMetrics.pageScale(lines,
                                                   page: page,
                                                   size: fontSize,
                                                   target: contentWidth * Self.columnFill,
                                                   rowHeight: rowHeight,
                                                   ink: pageInk,
                                                   words: lineWords)
            // The column the lines justify to is the PAGE's width, not the
            // screen's. The print sets every line of a page to one frame,
            // and the page font carries that frame as the advance of its
            // widest line; so the column is that line's width at the scale
            // the page is drawn at. On a width-bound page (the phone) that is
            // the screen column itself, to the point. On a height-bound page
            // (any page on a 13-inch iPad) the glyphs shrink to fit the rows
            // and the column shrinks with them, keeping the print's
            // proportions and centred in the screen; justifying a shrunken
            // page to the full screen width spread page 1's lines across
            // 1000 points with gaps wider than the words.
            let widest = GlyphMetrics.widestLine(lines, page: page, size: fontSize, words: lineWords)
            let columnWidth = widest > 0
                ? min(contentWidth, widest / Self.columnFill * pageScale)
                : contentWidth
            Group {
                if fontReady && !lines.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(lines) { line in
                            switch line.kind {
                            case .surahHeader:
                                // Name already shown in the top bar — a calm
                                // gold rule marks the surah boundary.
                                Rectangle()
                                    .fill(NoorColor.accentGold.opacity(0.35))
                                    .frame(height: 0.7)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: rowHeight)
                            case .surahHeaderWithBasmala:
                                Text(verbatim: basmala ?? "")
                                    .font(NoorFont.quran(size: rowHeight * 0.45))
                                    .foregroundStyle(NoorColor.inkPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: rowHeight)
                                    .accessibilityHidden(true)
                            case .basmala:
                                Text(verbatim: basmala ?? "")
                                    .font(NoorFont.quran(size: rowHeight * 0.45))
                                    .foregroundStyle(NoorColor.inkPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: rowHeight)
                                    .accessibilityHidden(true)
                            case .words:
                                justifiedLine(line,
                                              fontSize: fontSize,
                                              width: columnWidth,
                                              pageScale: pageScale,
                                              pageInk: pageInk)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: rowHeight)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(lineFill(line))
                                    )
                                    .contentShape(Rectangle())
                                    // A tap on a word that has a meaning
                                    // shows it; every other tap is the plain
                                    // page tap it always was.
                                    .onTapGesture { location in
                                        if let onTapWord,
                                           let index = wordIndex(line, atX: location.x,
                                                                 rowWidth: contentWidth,
                                                                 fontSize: fontSize,
                                                                 width: columnWidth,
                                                                 pageScale: pageScale),
                                           onTapWord(line.wordRefs[index]) {
                                            return
                                        }
                                        onTap?()
                                    }
                                    .onLongPressGesture { onLongPressLine?(line.ayahRefs) }
                                    // Glyph codes are unreadable: VoiceOver
                                    // gets one element per AYAH from the
                                    // overlay below instead.
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, Self.pageMargin)
                    .contentShape(Rectangle())
                    .onTapGesture { onTap?() }
                    // Rows are centred as a block, so a row's top is pure
                    // geometry off that offset (the long-press math too).
                    .overlay(alignment: .topLeading) {
                        ayahAccessibilityLayer(
                            rowHeight: rowHeight,
                            top: (geometry.size.height - rowHeight * CGFloat(lines.count)) / 2)
                    }
                    .overlay(alignment: .topLeading) {
                        markerRibbon(
                            rowHeight: rowHeight,
                            top: (geometry.size.height - rowHeight * CGFloat(lines.count)) / 2)
                    }
                    .coordinateSpace(name: Self.pageSpace)
                } else if fontFailed {
                    // Only a FAILED fetch lands here. A page still being
                    // fetched (by this view, a neighbour's prefetch or the
                    // background job) shows the spinner below instead — the
                    // offline placeholder used to cover both.
                    ContentUnavailableView {
                        Label("Page font unavailable", systemImage: "wifi.slash")
                    } description: {
                        Text("Connect to the internet once to download this page.")
                    } actions: {
                        Button("Retry") { attempt += 1 }
                            .buttonStyle(.borderedProminent)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { attempt += 1 }
                    // A transient network hiccup must not strand the page on
                    // the offline placeholder: retry quietly a few times with
                    // backoff (4s, 8s, 16s), then leave it to the Retry button
                    // so a genuinely offline device stops re-downloading.
                    .task(id: attempt) {
                        guard attempt < Self.autoRetries else { return }
                        try? await Task.sleep(for: .seconds(4 << attempt))
                        guard !Task.isCancelled else { return }
                        attempt += 1
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(PageFontStore.isCached(page: page)
                             ? "Preparing page \(page)…"
                             : "Downloading page \(page)…")
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(NoorColor.inkPrimary)
        .task(id: "\(page)-\(fontVariant)-\(attempt)") {
            lines = (try? layout?.lines(page: page)) ?? []
            await fontStore.ensure(page: page)
            // Prefetch neighbors for smooth swiping.
            await fontStore.ensure(page: page + 1)
            await fontStore.ensure(page: page - 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Page \(page)")
    }

    /// One VoiceOver stop in the overlay: a surah header row or an ayah.
    private struct AccessibleItem: Identifiable {
        let id: String
        let firstRow: Int
        var lastRow: Int
        let header: Int?
        let ref: PageLine.Ref?
        var isBasmala = false
    }

    /// Headers and ayat in reading order, each spanning the rows it is
    /// printed on (an ayah may start mid-line and run over several lines).
    private var accessibleItems: [AccessibleItem] {
        var items: [AccessibleItem] = []
        var index: [PageLine.Ref: Int] = [:]
        for (row, line) in lines.enumerated() {
            switch line.kind {
            case .surahHeader(let surahId):
                items.append(AccessibleItem(id: "h\(surahId)", firstRow: row, lastRow: row,
                                            header: surahId, ref: nil))
            case .surahHeaderWithBasmala(let surahId):
                items.append(AccessibleItem(id: "h\(surahId)", firstRow: row, lastRow: row,
                                            header: surahId, ref: nil))
                items.append(AccessibleItem(id: "b\(row)", firstRow: row, lastRow: row,
                                            header: nil, ref: nil, isBasmala: true))
            case .basmala:
                items.append(AccessibleItem(id: "b\(row)", firstRow: row, lastRow: row,
                                            header: nil, ref: nil, isBasmala: true))
            case .words:
                for ref in line.ayahRefs {
                    if let existing = index[ref] {
                        items[existing].lastRow = row
                    } else {
                        index[ref] = items.count
                        items.append(AccessibleItem(id: "\(ref.surahId):\(ref.ayah)", firstRow: row,
                                                    lastRow: row, header: nil, ref: ref))
                    }
                }
            }
        }
        return items
    }

    /// Invisible VoiceOver layer over the drawn page: one element per ayah,
    /// framed over the rows it occupies, read in mushaf order (sort
    /// priority, since two short ayat can share a row and a frame top).
    /// Touches pass straight through to the page; the visual rendering is
    /// untouched.
    private func ayahAccessibilityLayer(rowHeight: CGFloat, top: CGFloat) -> some View {
        let items = accessibleItems
        return ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { position, item in
                let element = Rectangle()
                    .fill(Color.clear)
                    .frame(height: rowHeight * CGFloat(item.lastRow - item.firstRow + 1))
                    .frame(maxWidth: .infinity)
                    .offset(y: top + rowHeight * CGFloat(item.firstRow))
                    .accessibilitySortPriority(Double(items.count - position))
                if let surahId = item.header {
                    element
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: surahDisplayName(surahId)))
                        .accessibilityAddTraits(.isHeader)
                } else if let ref = item.ref {
                    element
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: ayahTitle(ref)))
                        .accessibilityValue(ayahValue(ref))
                        .accessibilityAddTraits(
                            highlightKey == ref.surahId * 1000 + ref.ayah ? .isSelected : [])
                        .accessibilityHint("Double-tap for ayah actions")
                        .accessibilityAction { onLongPressLine?([ref]) }
                } else if item.isBasmala, let basmala {
                    element
                        .accessibilityElement()
                        .accessibilityLabel(arabic(basmala))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
    }

    /// The ayah's DB text, tagged Arabic so VoiceOver reads it with an
    /// Arabic voice under any interface language.
    private func ayahValue(_ ref: PageLine.Ref) -> Text {
        arabic(ayahText(ref) ?? "")
    }

    private func arabic(_ string: String) -> Text {
        var text = AttributedString(string)
        text.languageIdentifier = "ar"
        return Text(text)
    }

}

/// A ribbon tab hanging in from the page edge, swallow-tailed on its inner
/// side. Drawn for the RTL reader: attached at the right, notch facing the
/// text on the left.
struct RibbonShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let notch = rect.width * 0.45
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + notch, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Word glyph outlines and advances, built once per word/size and kept.
///
/// The reader re-renders on every animation frame (page turns, the recitation
/// highlight); building outlines with CoreText each frame would show.
@MainActor
private enum GlyphMetrics {
    struct Outline {
        let path: CGPath
        let advance: CGFloat
        /// Where the ink actually reaches, relative to the baseline (y-up).
        /// QCF marks can sit well above the font's nominal ascent.
        let bounds: CGRect
    }
    private static var cache: [String: Outline] = [:]
    private static var scaleCache: [String: CGFloat] = [:]
    private static var inkCache: [String: (top: CGFloat, bottom: CGFloat)] = [:]
    private static var widestCache: [String: CGFloat] = [:]

    /// The single scale the whole page prints at: the tightest any one of its
    /// lines needs to fit the column, OR to fit its row — whichever is
    /// smaller — applied to every line.
    ///
    /// A mushaf page is set in ONE glyph size — justification comes from the
    /// spaces between words, never from resizing a line. Scaling each line on
    /// its own left a surah's short closing line (which never overflows, so it
    /// kept scale 1) visibly larger than the full-width lines that had been
    /// shrunk to fit.
    ///
    /// The row bound is the vertical twin of the column bound. A row is a
    /// fixed fifteenth of the page and each row's Canvas clips to itself, so
    /// the page's ink box (`pageInk`, top + bottom) must fit within
    /// `rowHeight` at the applied scale. Width alone was never enough: the
    /// ink of a dense page stands ~2 × the nominal size, and on a column wide
    /// enough that no line needs shrinking (iPad) the rows cut each other.
    ///
    /// Measured once per (page, variant, size, column width, row height) and
    /// kept: the reader re-renders on every animation frame, and the cache
    /// is consulted before the per-line word split is even built.
    static func pageScale(_ lines: [PageLine],
                          page: Int,
                          size: CGFloat,
                          target: CGFloat,
                          rowHeight: CGFloat,
                          ink: (top: CGFloat, bottom: CGFloat),
                          words: (PageLine) -> [String]) -> CGFloat {
        // No font yet: measuring would yield nothing, and caching that "1"
        // would stick once the download lands.
        guard target > 0, rowHeight > 0,
              PageFontStore.measurementFont(page: page, size: size) != nil else { return 1 }
        let key = "\(page)|\(Int(size * 10))|\(Int(target * 10))|\(Int(rowHeight * 10))|\(PageFontStore.variant)"
        if let hit = scaleCache[key] { return hit }
        // The first body pass runs before `.task` has loaded the page's
        // lines. Caching that empty pass would pin the page at scale 1 —
        // exactly the per-line sizing this exists to remove.
        let widest = widestLine(lines, page: page, size: size, words: words)
        guard widest > 0 else { return 1 }
        var scale: CGFloat = 1
        if widest > target { scale = target / widest }
        let inkHeight = ink.top + ink.bottom
        if inkHeight > rowHeight { scale = min(scale, rowHeight / inkHeight) }
        scaleCache[key] = scale
        return scale
    }

    /// The natural advance of the page's widest line at `size` — the page's
    /// own column width, which the print's frame and the font's advances
    /// agree on. 0 when nothing could be measured (font not ready, or the
    /// lines not loaded yet), which callers must treat as "unknown", never
    /// cache. Cached per (page, variant, size) like `pageInk`.
    static func widestLine(_ lines: [PageLine],
                           page: Int,
                           size: CGFloat,
                           words: (PageLine) -> [String]) -> CGFloat {
        guard PageFontStore.measurementFont(page: page, size: size) != nil else { return 0 }
        let key = "\(page)|\(Int(size * 10))|\(PageFontStore.variant)"
        if let hit = widestCache[key] { return hit }
        var widest: CGFloat = 0
        for line in lines where line.kind == .words {
            widest = max(widest, total(words(line), page: page, size: size))
        }
        guard widest > 0 else { return 0 }
        widestCache[key] = widest
        return widest
    }

    /// The page's true ink extent above and below the baseline, at `size`.
    ///
    /// A row is a fixed slice of the 15-row grid and a Canvas clips to its own
    /// bounds, so a baseline placed from the font's nominal ascent sliced the
    /// tops off high marks. Taking the union of the glyph outlines' bounding
    /// boxes gives the box that actually has to fit; centring that box in the
    /// row buys the headroom out of the row's own slack instead of growing it.
    ///
    /// Page-wide (not per line) so every row shares one baseline, and cached
    /// per (page, variant, size) like `pageScale`.
    static func pageInk(_ lines: [PageLine],
                        page: Int,
                        size: CGFloat,
                        words: (PageLine) -> [String]) -> (top: CGFloat, bottom: CGFloat) {
        let nominal = vertical(page: page, size: size)
        let fallback = (top: nominal.ascent, bottom: nominal.descent)
        guard PageFontStore.measurementFont(page: page, size: size) != nil else { return fallback }
        let key = "\(page)|\(Int(size * 10))|\(PageFontStore.variant)"
        if let hit = inkCache[key] { return hit }
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        for line in lines where line.kind == .words {
            for outline in outlines(words(line), page: page, size: size) {
                let box = outline.bounds
                guard !box.isNull, !box.isEmpty else { continue }
                top = max(top, box.maxY)
                bottom = max(bottom, -box.minY)
            }
        }
        guard top > 0 || bottom > 0 else { return fallback }
        // A hair of breathing room so antialiasing never grazes the edge.
        let pad = size * 0.03
        let result = (top: top + pad, bottom: bottom + pad)
        inkCache[key] = result
        return result
    }

    /// Total advance of a line's words, or 0 when the page font is not
    /// available yet — never a system-font substitute's width, which would be
    /// a fraction of the truth and defeat the whole point of measuring.
    static func total(_ words: [String], page: Int, size: CGFloat) -> CGFloat {
        outlines(words, page: page, size: size).reduce(0) { $0 + $1.advance }
    }

    /// One outline per word, in reading order; empty if the font is missing.
    static func outlines(_ words: [String], page: Int, size: CGFloat) -> [Outline] {
        guard let font = PageFontStore.measurementFont(page: page, size: size) else { return [] }
        let fontKey = "\(page)|\(Int(size * 10))|\(PageFontStore.variant)"
        return words.map { word in
            let key = fontKey + "|" + word
            if let hit = cache[key] { return hit }
            let built = build(word, font: font)
            cache[key] = built
            return built
        }
    }

    /// Ascent and descent of the page font at `size`, for baseline placement.
    static func vertical(page: Int, size: CGFloat) -> (ascent: CGFloat, descent: CGFloat) {
        guard let font = PageFontStore.measurementFont(page: page, size: size) else { return (size * 0.8, size * 0.2) }
        return (CTFontGetAscent(font), CTFontGetDescent(font))
    }

    private static func build(_ word: String, font: CTFont) -> Outline {
        let attributed = NSAttributedString(string: word, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        let line = CTLineCreateWithAttributedString(attributed)
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let path = CGMutablePath()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let runFont = (attrs[kCTFontAttributeName as String] as! CTFont)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            for i in 0..<count {
                var t = CGAffineTransform(translationX: positions[i].x, y: positions[i].y)
                if let glyphPath = CTFontCreatePathForGlyph(runFont, glyphs[i], &t) {
                    path.addPath(glyphPath)
                }
            }
        }
        return Outline(path: path,
                       advance: advance,
                       bounds: path.isEmpty ? .zero : path.boundingBoxOfPath)
    }
}
