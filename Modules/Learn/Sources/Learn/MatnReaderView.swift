import ContentDB
import DesignSystem
import SwiftUI

/// Reader for a memorisation matn: sections as headers, numbered lines, the
/// two hemistichs side by side (صدر right, عجز left) and stacked when the
/// width is tight.
///
/// This is NOT Quran, so it deliberately uses the *interface* font through
/// the design tokens (never Amiri Quran / QCF / Uthmanic Hafs, which are
/// reserved for the Quran itself) and follows Dynamic Type. All matn content
/// is `Text(verbatim:)` — it must never go through a localisation lookup.
public struct MatnReaderView: View {
    let matn: Matn
    /// A line to open on (a hub search result), rather than the saved place.
    let openAt: Int?

    @Environment(\.locale) private var locale
    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    @AppStorage("matn.fontSize") private var fontSize = 20.0
    /// Where the reader was last scrolled to, and which line the user marked
    /// as the one being memorised. Keyed per matn, so a second matn keeps its
    /// own place.
    @AppStorage private var lastLine: Int
    @AppStorage private var markedRaw: String

    @State private var showSizeControl = false
    /// The item at the top of the viewport, read AND written through
    /// `.scrollPosition(id:)`. This one binding does both jobs: setting it
    /// restores the reading position, and the scroll view writes back to it
    /// as the user reads. `.onAppear`-based tracking was tried first and is
    /// wrong here — in a stack whose rows are all built up front it fires for
    /// rows nobody has looked at, which reset the saved line to 1.
    @State private var position: Item?
    @State private var didRestore = false
    /// The line the "Continue from where you stopped" bar offers. Captured
    /// once when the reader opens (the saved `lastLine` keeps moving as the
    /// user scrolls from the top), and nil once taken, dismissed or reached.
    @State private var resumeOffer: Int?
    @Environment(\.scenePhase) private var scenePhase

    /// Search inside this matn. The index folds every hemistich once when
    /// the reader appears (60 lines / ~3 KB — free), so a keystroke only
    /// scans pre-folded scalars through the shared `ArabicSearch` ranking.
    @State private var searchIndex: MatnSearchIndex?
    @State private var searchText = ProcessInfo.processInfo.environment["NOOR_MATN_SEARCH"] ?? ""
    @State private var showSearch = ProcessInfo.processInfo.environment["NOOR_MATN_SEARCH"] != nil
    @State private var results: [MatnSearchIndex.Hit] = []
    /// The line a result jumped to, briefly tinted so the eye lands on it.
    @State private var flashedLine: Int?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private static let sizeRange: ClosedRange<Double> = 15...34

    /// - Parameter openAt: line to open on, e.g. the one a search result in
    ///   the Learn hub pointed at. Takes precedence over the saved place.
    public init(matn: Matn, openAt: Int? = nil) {
        self.matn = matn
        self.openAt = openAt
        _lastLine = AppStorage(wrappedValue: 0, "matn.\(matn.id).lastLine")
        _markedRaw = AppStorage(wrappedValue: "", "matn.\(matn.id).marked")
    }

    private var marked: Set<Int> {
        Set(markedRaw.split(separator: ",").compactMap { Int($0) })
    }

    private func toggleMark(_ number: Int) {
        var set = marked
        if set.contains(number) { set.remove(number) } else { set.insert(number) }
        markedRaw = set.sorted().map(String.init).joined(separator: ",")
    }

    /// The reader's flat content, so every row is a direct child of the
    /// scroll target layout and therefore addressable by `scrollPosition`.
    enum Item: Hashable, Identifiable {
        case title
        case section(String)
        case line(Int)
        case colophon

        var id: Self { self }
    }

    private var items: [Item] {
        var out: [Item] = [.title]
        for section in matn.sections {
            out.append(.section(section.id))
            out.append(contentsOf: matn.lines(in: section).map { .line($0.number) })
        }
        out.append(.colophon)
        return out
    }

    public var body: some View {
        // One decision for the whole reader, not per line: `ViewThatFits`
        // applied per row produced a ragged mix of stacked and side-by-side
        // lines depending on each line's length. A matn reads as a column of
        // consistent couplets, so the layout is chosen once, from the size
        // class — NOT from a `GeometryReader`, whose second pass re-ran the
        // resume `.task` and threw the reader back to the top.
        reader(twoColumn: isWide)
            // An overlay, not a branch: the poem stays mounted underneath, so
            // clearing the query returns to exactly the same scroll position.
            .overlay {
                if isSearching { resultsList }
            }
            // The field is added AFTER the overlay so it stays on top of the
            // results — inset first, and the overlay covered it.
            .safeAreaInset(edge: .top) {
                VStack(spacing: 0) {
                    if showSearch {
                        NoorSearchField(text: $searchText,
                                        placeholder: Text("Search this matn"))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(NoorColor.bgPrimary)
                    }
                    if let line = resumeOffer, !isSearching {
                        ResumeBanner(
                            title: Text("Continue from where you stopped"),
                            detail: lineReference(line),
                            onContinue: {
                                resumeOffer = nil
                                withAnimation { position = .line(line) }
                            },
                            onDismiss: { resumeOffer = nil })
                    }
                }
            }
            .onDisappear { saveResume() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { saveResume() }
            }
            .task(id: searchText) {
                guard isSearching else { results = []; return }
                // Debounced like the Quran search — one query per pause, not
                // one per keystroke.
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                results = searchIndex?.search(searchText) ?? []
            }
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Matching lines, best matches first (whole word, then word prefix,
    /// then mid-word — the shared tiers). Tapping one closes the search and
    /// scrolls the poem to that line.
    private var resultsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if results.isEmpty {
                    Text("No matching lines")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 40)
                } else {
                    countRow
                    ForEach(results) { hit in
                        Button {
                            jump(to: hit.line.number)
                        } label: {
                            SearchResultRow(
                                snippet: hit.snippet,
                                reference: lineReference(hit.line.number),
                                font: .noorScaled(fontSize - 2))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(NoorColor.inkPrimary.opacity(0.06))
                    }
                }
            }
            .padding(.bottom, 96)
        }
        .background(NoorColor.bgPrimary)
    }

    @ViewBuilder
    private var countRow: some View {
        // The matn is bundled whole, so this count is the whole poem — no
        // coverage caveat is needed here (unlike tafsir).
        Group {
            if isArabicUI {
                Text(verbatim: "\(results.count.arabicIndic) من \(matn.lines.count.arabicIndic) بيتًا")
            } else {
                Text("\(results.count) of \(matn.lines.count) lines")
            }
        }
        .font(NoorFont.caption)
        .foregroundStyle(NoorColor.inkSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func lineReference(_ number: Int) -> String {
        isArabicUI ? "البيت \(number.arabicIndic)" : "Line \(number)"
    }

    /// The line at the top of the screen, or nil if the reader never moved.
    private var topLine: Int? {
        switch position {
        case .line(let number)?: return number
        case .section(let id)?:
            return matn.sections.first { $0.id == id }.flatMap { matn.lines(in: $0).first?.number }
        default: return nil
        }
    }

    /// Reports the place to `MatnResume` (the Today strip reads it). Called
    /// when the reader goes away or the app leaves the foreground — an
    /// explicit handler, never a property observer. A reader that was only
    /// opened and left alone keeps the older saved place untouched.
    private func saveResume() {
        guard let line = topLine else { return }
        if line > 1 {
            MatnResume.save(id: matn.id, line: line)
        } else {
            MatnResume.clear(id: matn.id)
        }
    }

    private func jump(to line: Int) {
        searchText = ""
        showSearch = false
        position = .line(line)
        flashedLine = line
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { flashedLine = nil }
        }
    }

    private var isWide: Bool {
        #if os(iOS)
        return sizeClass == .regular
        #else
        return true
        #endif
    }

    private func reader(twoColumn: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    row(item, twoColumn: twoColumn)
                }
            }
            .scrollTargetLayout()
            // Clears the floating tab bar the Quran tab draws over the
            // reader; harmless slack when opened from Settings.
            .padding(.bottom, 96)
        }
        .scrollPosition(id: $position, anchor: .top)
        .background(NoorColor.bgPrimary)
        .onChange(of: position) { _, new in
            // Where the reader actually is — written only for real lines, so
            // the title and the colophon never clear the saved place.
            if case .line(let number)? = new {
                lastLine = number
                if let offer = resumeOffer, number >= offer { resumeOffer = nil }
            }
        }
        .task {
            guard !didRestore else { return }
            didRestore = true
            // Screenshot/UI-test hook: NOOR_MATN_LINE=31 opens the reader at
            // that line (a section boundary, say) without touching defaults.
            if let pinned = openAt
                ?? ProcessInfo.processInfo.environment["NOOR_MATN_LINE"].flatMap(Int.init),
               matn.lines.contains(where: { $0.number == pinned }) {
                position = .line(pinned)
                if openAt != nil { flashedLine = pinned }
                return
            }
            // Offer to resume where the reader last was — never scroll
            // there unasked, the user may want the start. The marked line is
            // deliberately NOT the resume target — it is the line being
            // memorised, one tap away on the toolbar bookmark.
            guard lastLine > 1, matn.lines.contains(where: { $0.number == lastLine }) else { return }
            resumeOffer = lastLine
        }
        .onAppear {
            if searchIndex == nil { searchIndex = MatnSearchIndex(matn: matn) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showSearch.toggle()
                        if !showSearch { searchText = "" }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Search this matn")
                    if let target = marked.min() {
                        Button {
                            withAnimation { position = .line(target) }
                        } label: {
                            Image(systemName: "bookmark.fill")
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Go to marked line")
                    }
                    Button {
                        showSizeControl = true
                    } label: {
                        Image(systemName: "textformat.size")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Text size")
                }
            }
        .sheet(isPresented: $showSizeControl) {
            sizeControl
                .presentationDetents([.height(170)])
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        // The bar carries the SHORT title on purpose: the full one is the
        // heading at the top of the poem, and in a 44pt inline bar beside
        // two toolbar buttons it was truncated mid-word.
        .navigationTitle(Text(verbatim: matn.navigationTitle(arabicUI: isArabicUI)))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    // MARK: - Pieces

    @ViewBuilder
    private func row(_ item: Item, twoColumn: Bool) -> some View {
        switch item {
        case .title:
            header
        case .section(let id):
            if let section = matn.sections.first(where: { $0.id == id }) {
                sectionHeader(section)
            }
        case .line(let number):
            if let line = matn.lines.first(where: { $0.number == number }) {
                lineRow(line, twoColumn: twoColumn)
            }
        case .colophon:
            footer
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: matn.titleAr)
                .font(.noorScaled(22, weight: .semibold))
                .foregroundStyle(NoorColor.inkPrimary)
                .arabicBlock(alignment: .center)
            Text(verbatim: matn.authorAr)
                .font(.noorScaled(15))
                .foregroundStyle(NoorColor.inkSecondary)
                .arabicBlock(alignment: .center)
            if let composed = matn.composedAr {
                Text(verbatim: composed)
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                    .arabicBlock(alignment: .center)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            // Arabic-Indic numerals in the Arabic interface (see `SurahRow`).
            if isArabicUI {
                Text(verbatim: "\(matn.lines.count.arabicIndic) بيتًا")
            } else {
                Text("\(matn.lines.count) lines")
            }
            Text(verbatim: "\(matn.sourceName) · \(matn.sourceLicense)")
            // Honesty about the headings: al-Bayquniyyah's source page has
            // none, so ours are editorial and must not pass for the poet's.
            if matn.sectionsEditorial == true {
                Text("Section headings are the app's, not the source's.")
                    .multilineTextAlignment(.center)
            }
        }
        .font(NoorFont.caption)
        .foregroundStyle(NoorColor.inkSecondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.horizontal, 16)
    }

    private func sectionHeader(_ section: Matn.Section) -> some View {
        Text(verbatim: section.displayTitle(arabicUI: isArabicUI))
            .font(.noorScaled(16, weight: .semibold))
            .foregroundStyle(NoorColor.accentPrimary)
            // The heading belongs on the same edge as the verses it heads,
            // and the verses always start on the RIGHT because the poem is
            // Arabic whatever the interface language (`lineRow` forces
            // right-to-left for exactly that reason). Deriving the edge from
            // the interface instead put the heading on the left in English
            // while its own verses sat on the right, so one section read in
            // two directions. Do not "fix" this back to a direction-aware
            // alignment: this view is Arabic content, not chrome.
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .rightToLeft)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(NoorColor.bgElevated)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func lineRow(_ line: Matn.Line, twoColumn: Bool) -> some View {
        let isMarked = marked.contains(line.number)
        HStack(alignment: .top, spacing: 10) {
            Button {
                toggleMark(line.number)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: isMarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 13))
                        .foregroundStyle(isMarked ? NoorColor.accentGold
                                                  : NoorColor.inkSecondary.opacity(0.35))
                    Text(verbatim: isArabicUI ? line.number.arabicIndic : "\(line.number)")
                        .font(NoorFont.caption.monospacedDigit())
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isMarked ? "Remove mark" : "Mark this line")

            hemistichs(line, twoColumn: twoColumn)
        }
        // The row is Arabic verse plus its own gutter, so it reads as ONE
        // block in the verse's direction whatever the interface language:
        // the number/bookmark gutter sits at the right, where the line
        // starts. In the English interface the ambient direction is
        // left-to-right, which used to strand the gutter on the far left
        // with the verse right-aligned an inch away from it.
        .environment(\.layoutDirection, .rightToLeft)
        // Same 16pt margin as the section header above it, so the gutter and
        // the header start on exactly the same edge.
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(flashedLine == line.number
                    ? NoorColor.accentPrimary.opacity(0.18)
                    : (isMarked ? NoorColor.accentGold.opacity(0.10) : Color.clear))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Line \(line.number)"))
        .accessibilityValue(Text(verbatim: "\(line.first) … \(line.second)"))
    }

    /// The conventional two-column arrangement (صدر right, عجز left) where
    /// the width allows; stacked on a phone, where two columns would leave
    /// each hemistich around 160pt and wrap every one of them.
    @ViewBuilder
    private func hemistichs(_ line: Matn.Line, twoColumn: Bool) -> some View {
        if twoColumn {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                hemistich(line.first)
                hemistich(line.second)
            }
        } else {
            // Both hemistichs are full-width `arabicBlock`s, so stacked they
            // share one starting edge — the second can never drift from the
            // first.
            VStack(alignment: .leading, spacing: 6) {
                hemistich(line.first)
                hemistich(line.second)
            }
        }
    }

    private func hemistich(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.noorScaled(fontSize))
            .foregroundStyle(NoorColor.inkPrimary)
            .lineSpacing(fontSize * 0.35)
            .fixedSize(horizontal: false, vertical: true)
            .arabicBlock()
    }

    private var sizeControl: some View {
        VStack(spacing: 16) {
            Text("Text size")
                .font(.noorScaled(16, weight: .semibold))
                .foregroundStyle(NoorColor.inkPrimary)
            HStack(spacing: 14) {
                Button {
                    fontSize = max(Self.sizeRange.lowerBound, fontSize - 2)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 24))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Smaller")
                Text(verbatim: "\(Int(fontSize))")
                    .font(.noorScaled(17, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 36)
                    .foregroundStyle(NoorColor.inkPrimary)
                Button {
                    fontSize = min(Self.sizeRange.upperBound, fontSize + 2)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 24))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Larger")
            }
            .foregroundStyle(NoorColor.accentPrimary)
            Button {
                showSizeControl = false
            } label: {
                Text("Done")
                    .font(.noorScaled(16, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(NoorColor.accentPrimary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoorColor.bgPrimary)
    }
}

#Preview("Matn — AR RTL") {
    if let matn = MatnStore.load().first {
        NavigationStack { MatnReaderView(matn: matn) }
            .environment(\.locale, Locale(identifier: "ar"))
            .environment(\.layoutDirection, .rightToLeft)
    }
}

#Preview("Matn — EN LTR") {
    if let matn = MatnStore.load().first {
        NavigationStack { MatnReaderView(matn: matn) }
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.layoutDirection, .leftToRight)
    }
}
