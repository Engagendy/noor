import Athkar
import ContentDB
import DesignSystem
import Learn
import Library
import Observation
import SwiftUI

/// One result row's content. Quran / hadith / athkar / learn / tafsir text is
/// only ever shown by slicing the source text into an `ArabicSearch.Snippet`
/// (never retyped), exactly like each tab's own search.
struct UniversalSearchItem: Identifiable {
    enum Content {
        /// Names (surahs, athkar chapters, bookmarks).
        case title(primary: String, secondary: String?, badge: Int?)
        /// "Go to 2:255" — the typed reference, offered first.
        case reference(title: String)
        case snippet(ArabicSearch.Snippet, reference: String, isArabic: Bool, isQuran: Bool)
    }
    let id: String
    let content: Content
    let route: UniversalSearchRoute
}

/// What one source produced for the current query.
struct UniversalSearchResult {
    var items: [UniversalSearchItem]
    /// True when the source stopped at its own cap (shown as "n+").
    var truncated = false
}

/// Runs every source off the main thread, debounced, cancelling the previous
/// query; each section publishes the moment its source finishes, so a slow
/// one (hadith, tafsir) never holds back surahs and ayat.
@Observable
@MainActor
final class UniversalSearchModel {
    var query = "" { didSet { if query != oldValue { queryChanged() } } }
    private(set) var results: [UniversalSearchSection: UniversalSearchResult] = [:]
    private(set) var pending: Set<UniversalSearchSection> = []
    var expanded: Set<UniversalSearchSection> = []
    private(set) var recents: [String] = RecentQueries.load()

    private let database: QuranDatabase
    private let library: LibraryStore?
    private let tafsir: LearnTafsirSearch
    private let arabicUI: Bool
    private var task: Task<Void, Never>?
    private var generation = 0
    /// Bundled corpora, folded once (off-main) and reused.
    private let corpora = UniversalSearchCorpora()

    static let debounce: Duration = .milliseconds(250)

    init(database: QuranDatabase, library: LibraryStore?, tafsir: LearnTafsirSearch,
         arabicUI: Bool, initialQuery: String = "") {
        self.database = database
        self.library = library
        self.tafsir = tafsir
        self.arabicUI = arabicUI
        if !initialQuery.isEmpty { query = initialQuery }
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmptyQuery: Bool { trimmedQuery.isEmpty }
    var isSearching: Bool { !pending.isEmpty }
    var hasAnyResult: Bool { results.values.contains { !$0.items.isEmpty } }

    func remember() {
        recents = RecentQueries.adding(trimmedQuery, to: recents)
        RecentQueries.save(recents)
    }

    func clearRecents() {
        recents = []
        RecentQueries.save([])
    }

    private func queryChanged() {
        task?.cancel()
        generation += 1
        let mine = generation
        let text = trimmedQuery
        guard !text.isEmpty else {
            results = [:]
            pending = []
            expanded = []
            return
        }
        task = Task { [weak self] in
            // Old results stay on screen through the debounce, so typing does
            // not flash the list empty on every keystroke.
            try? await Task.sleep(for: Self.debounce)
            guard let self, !Task.isCancelled, mine == self.generation else { return }
            self.results = [:]
            self.expanded = []
            self.pending = Set(UniversalSearchSection.allCases)
            await withTaskGroup(of: (UniversalSearchSection, UniversalSearchResult).self) { group in
                for section in UniversalSearchSection.allCases {
                    group.addTask { [weak self] in
                        guard let self else { return (section, UniversalSearchResult(items: [])) }
                        return (section, await self.run(section, text))
                    }
                }
                for await (section, result) in group {
                    guard !Task.isCancelled, mine == self.generation else { continue }
                    self.results[section] = result
                    self.pending.remove(section)
                }
            }
            if mine == self.generation { self.pending = [] }
        }
    }

    // MARK: Sources

    /// Hops off the main actor for the work of one source.
    private func run(_ section: UniversalSearchSection, _ text: String) async -> UniversalSearchResult {
        let arabicUI = arabicUI
        let database = database
        switch section {
        case .surahs:
            return await Task.detached(priority: .userInitiated) {
                Self.surahs(text, database: database, arabicUI: arabicUI)
            }.value
        case .ayat:
            return await Task.detached(priority: .userInitiated) {
                Self.ayat(text, database: database, arabicUI: arabicUI)
            }.value
        case .bookmarks:
            let bookmarks = library?.bookmarks ?? []
            return await Task.detached(priority: .userInitiated) {
                Self.bookmarks(text, bookmarks: bookmarks, database: database, arabicUI: arabicUI)
            }.value
        case .hadith:
            return await hadith(text)
        case .athkar:
            let index = await corpora.athkar()
            return await Task.detached(priority: .userInitiated) {
                Self.athkar(text, index: index, arabicUI: arabicUI)
            }.value
        case .learn:
            let matns = await corpora.matns()
            return await Task.detached(priority: .userInitiated) {
                Self.learn(text, matns: matns, arabicUI: arabicUI)
            }.value
        case .tafsir:
            return await tafsirResults(text)
        }
    }

    private nonisolated static func surahName(_ surah: Surah, arabicUI: Bool) -> String {
        surah.displayName(arabicUI: arabicUI)
    }

    /// Surah names: the Quran tab's own `SurahSearch`, with a typed
    /// "2:255" offered first.
    nonisolated static func surahs(_ text: String, database: QuranDatabase,
                                   arabicUI: Bool) -> UniversalSearchResult {
        let all = (try? database.allSurahs()) ?? []
        var items: [UniversalSearchItem] = []
        let counts = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.ayahCount) })
        if let reference = SearchReference.parse(text, ayahCount: { counts[$0] }),
           let ayah = reference.ayah,
           let surah = all.first(where: { $0.id == reference.surahId }) {
            items.append(UniversalSearchItem(
                id: "ref-\(surah.id):\(ayah)",
                content: .reference(title: "\u{200F}\(surahName(surah, arabicUI: arabicUI)) · \(surah.id):\(ayah)"),
                route: .quran(surah: surah.id, ayah: ayah)))
        }
        for surah in SurahSearch.matches(all, query: text) {
            items.append(UniversalSearchItem(
                id: "surah-\(surah.id)",
                content: .title(primary: surahName(surah, arabicUI: arabicUI),
                                secondary: arabicUI ? surah.nameEnglish : surah.nameArabic,
                                badge: surah.id),
                route: .quran(surah: surah.id, ayah: nil)))
        }
        return UniversalSearchResult(items: items)
    }

    /// Ayat: `QuranDatabase.searchVerseResults`, the same call the Quran tab
    /// makes. Text comes from the DB, sliced into a snippet.
    nonisolated static func ayat(_ text: String, database: QuranDatabase,
                                 arabicUI: Bool) -> UniversalSearchResult {
        guard let found = try? database.searchVerseResults(text, limit: 100) else {
            return UniversalSearchResult(items: [])
        }
        let names = Dictionary(uniqueKeysWithValues:
            ((try? database.allSurahs()) ?? []).map { ($0.id, surahName($0, arabicUI: arabicUI)) })
        let items = found.hits.map { hit in
            let snippet = hit.snippet ?? ArabicSearch.Snippet(
                before: "", match: "", after: hit.text, truncatedStart: false, truncatedEnd: false)
            return UniversalSearchItem(
                id: "ayah-\(hit.id)",
                content: .snippet(snippet,
                                  reference: "\u{200F}\(names[hit.surahId] ?? "") · \(hit.surahId):\(hit.ayah)",
                                  isArabic: true, isQuran: true),
                route: .quran(surah: hit.surahId, ayah: hit.ayah))
        }
        return UniversalSearchResult(items: items, truncated: found.truncated)
    }

    /// Bookmark notes and names: `BookmarkItem.matches`, as the bookmarks list
    /// does. The row shows the reference and the user's own note — no ayah text.
    nonisolated static func bookmarks(_ text: String, bookmarks: [BookmarkItem],
                                      database: QuranDatabase, arabicUI: Bool) -> UniversalSearchResult {
        let surahs = Dictionary(uniqueKeysWithValues:
            ((try? database.allSurahs()) ?? []).map { ($0.id, $0) })
        let items: [UniversalSearchItem] = bookmarks
            .filter { bookmark in
                guard let surah = surahs[bookmark.surahId] else { return false }
                return bookmark.matches(text, surahNames: [surah.nameArabic, surah.nameTransliterated,
                                                           surah.nameEnglish])
            }
            // Notes first (they are what the user typed), then newest.
            .sorted {
                let a = !$0.note.isEmpty, b = !$1.note.isEmpty
                return a != b ? a : $0.createdAt > $1.createdAt
            }
            .compactMap { bookmark in
                guard let surah = surahs[bookmark.surahId] else { return nil }
                return UniversalSearchItem(
                    id: "bookmark-\(bookmark.id)",
                    content: .title(
                        primary: "\u{200F}\(surahName(surah, arabicUI: arabicUI)) · \(bookmark.surahId):\(bookmark.ayah)",
                        secondary: bookmark.note.isEmpty ? nil : bookmark.note,
                        badge: nil),
                    route: .quran(surah: bookmark.surahId, ayah: bookmark.ayah))
            }
        return UniversalSearchResult(items: items)
    }

    /// Hadith: `HadithLibrary.search` over the downloaded Sahih packs (it
    /// does its own detached SQLite work).
    private func hadith(_ text: String) async -> UniversalSearchResult {
        let library = HadithLibrary.shared
        library.refreshStates()
        let arabicUI = arabicUI
        let hits = await library.search(text, isArabicUI: arabicUI, limit: 40)
        let items = hits.map { hit -> UniversalSearchItem in
            let snippet = hit.snippet ?? ArabicSearch.Snippet(
                before: "", match: "", after: hit.hadith.arabic, truncatedStart: false, truncatedEnd: false)
            let name = arabicUI ? hit.collection.arabicName : hit.collection.englishName
            return UniversalSearchItem(
                id: "hadith-\(hit.id)",
                content: .snippet(snippet, reference: "\(name) · \(hit.bookTitle) · \(hit.hadith.number)",
                                  isArabic: !hit.snippetIsEnglish, isQuran: false),
                route: .hadith(hit))
        }
        return UniversalSearchResult(items: items, truncated: hits.count >= 40)
    }

    /// Athkar: `AthkarSearchIndex` — chapter titles, then dhikr text.
    nonisolated static func athkar(_ text: String, index: AthkarSearchIndex,
                                   arabicUI: Bool) -> UniversalSearchResult {
        let found = index.search(text)
        var items: [UniversalSearchItem] = found.categories.map { category in
            UniversalSearchItem(
                id: "athkar-cat-\(category.id)",
                content: .title(
                    primary: arabicUI ? category.category : (category.categoryEn ?? category.category),
                    secondary: nil, badge: nil),
                route: .athkar(category: category.category))
        }
        items += found.items.prefix(40).map { match in
            UniversalSearchItem(
                id: "athkar-\(match.id)",
                content: .snippet(match.snippet,
                                  reference: arabicUI ? match.category.category
                                      : (match.category.categoryEn ?? match.category.category),
                                  isArabic: true, isQuran: false),
                route: .athkar(category: match.category.category))
        }
        return UniversalSearchResult(items: items)
    }

    /// Mutun: `MatnSearchIndex` per bundled matn, as the Learn hub does.
    nonisolated static func learn(_ text: String, matns: [(matn: Matn, index: MatnSearchIndex)],
                                  arabicUI: Bool) -> UniversalSearchResult {
        var items: [UniversalSearchItem] = []
        for entry in matns {
            for hit in entry.index.search(text).prefix(20) {
                items.append(UniversalSearchItem(
                    id: "matn-\(entry.matn.id)#\(hit.line.number)",
                    content: .snippet(
                        hit.snippet,
                        reference: "\(entry.matn.displayTitle(arabicUI: arabicUI)) · "
                            + (arabicUI ? "البيت \(hit.line.number.arabicIndic)" : "Line \(hit.line.number)"),
                        isArabic: true, isQuran: false),
                    route: .learn(.matnLine(id: entry.matn.id, line: hit.line.number))))
            }
        }
        return UniversalSearchResult(items: items)
    }

    /// Tafsir: the Learn hub's own provider over the packs already on the
    /// device (it never fetches). Groups with no hits are dropped here — the
    /// hub shows "searching 12 of 114" lines, this screen shows only results.
    private func tafsirResults(_ text: String) async -> UniversalSearchResult {
        let groups = await tafsir.groups(for: text, arabicUI: arabicUI)
        var items: [UniversalSearchItem] = []
        for group in groups {
            for hit in group.hits {
                guard let route = hit.route else { continue }
                items.append(UniversalSearchItem(
                    id: "tafsir-\(hit.id)",
                    content: .snippet(hit.snippet, reference: "\(group.title) · \(hit.reference)",
                                      isArabic: hit.isArabic, isQuran: false),
                    route: .learn(route)))
            }
        }
        return UniversalSearchResult(items: items)
    }
}

/// The bundled corpora that are folded once and reused across queries,
/// built off the main actor.
actor UniversalSearchCorpora {
    private var athkarIndex: AthkarSearchIndex?
    private var matnIndexes: [(matn: Matn, index: MatnSearchIndex)]?

    func athkar() -> AthkarSearchIndex {
        if let athkarIndex { return athkarIndex }
        let built = AthkarSearchIndex(categories: AthkarStore.load())
        athkarIndex = built
        return built
    }

    func matns() -> [(matn: Matn, index: MatnSearchIndex)] {
        if let matnIndexes { return matnIndexes }
        let built = MatnStore.load().map { ($0, MatnSearchIndex(matn: $0)) }
        matnIndexes = built
        return built
    }
}

// MARK: - Screen

/// The one-search screen opened from Today's header.
struct UniversalSearchView: View {
    let model: UniversalSearchModel
    let onOpen: (UniversalSearchRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                NoorSearchField(text: Binding(get: { model.query }, set: { model.query = $0 }),
                                placeholder: Text("Search everything"), autoFocus: true,
                                onSubmit: { model.remember() })
                Button("Done") { dismiss() }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("search.done")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            List {
                if model.isEmptyQuery {
                    recentsSection
                } else {
                    resultSections
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(NoorColor.bgPrimary)
    }

    // MARK: Recents

    @ViewBuilder
    private var recentsSection: some View {
        if !model.recents.isEmpty {
            Section {
                ForEach(model.recents, id: \.self) { recent in
                    Button {
                        model.query = recent
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(NoorColor.inkSecondary)
                            Text(verbatim: recent)
                                .font(.noorScaled(16))
                                .foregroundStyle(NoorColor.inkPrimary)
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("search.recent")
                }
            } header: {
                HStack {
                    Text("Recent searches").foregroundStyle(NoorColor.inkSecondary)
                    Spacer()
                    Button("Clear") { model.clearRecents() }
                        .font(NoorFont.caption)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }

    // MARK: Results

    @ViewBuilder
    private var resultSections: some View {
        ForEach(UniversalSearchSection.allCases) { section in
            if let result = model.results[section], !result.items.isEmpty {
                let expanded = model.expanded.contains(section)
                Section {
                    ForEach(SearchSlicing.visible(result.items, expanded: expanded)) { item in
                        row(item)
                    }
                    let hidden = SearchSlicing.hiddenCount(shown: result.items.count, expanded: expanded)
                    if hidden > 0 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { _ = model.expanded.insert(section) }
                        } label: {
                            Text("Show all (\(result.items.count))")
                                .font(.noorScaled(15, weight: .semibold))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("search.showAll.\(section.rawValue)")
                    }
                } header: {
                    HStack {
                        title(for: section).foregroundStyle(NoorColor.inkSecondary)
                        Spacer()
                        Text(verbatim: count(result)).foregroundStyle(NoorColor.inkSecondary)
                    }
                }
            }
        }
        if model.isSearching {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowBackground(Color.clear)
                .accessibilityLabel(Text("Searching"))
        } else if !model.hasAnyResult {
            VStack(spacing: 6) {
                Text("No results")
                    .font(.noorScaled(17, weight: .semibold))
                    .foregroundStyle(NoorColor.inkPrimary)
                Text("Try another spelling, or a reference like 2:255.")
                    .font(NoorFont.caption)
                    .foregroundStyle(NoorColor.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
    }

    private func count(_ result: UniversalSearchResult) -> String {
        let n = result.items.count
        let digits = isArabicUI ? n.arabicIndic : "\(n)"
        return result.truncated ? "\(digits)+" : digits
    }

    private func title(for section: UniversalSearchSection) -> Text {
        switch section {
        case .surahs: Text("Surahs")
        case .ayat: Text("Ayat")
        case .bookmarks: Text("Bookmarks & notes")
        case .hadith: Text("Hadith")
        case .athkar: Text("Athkar")
        case .learn: Text("Learn")
        case .tafsir: Text("Tafsir")
        }
    }

    private func row(_ item: UniversalSearchItem) -> some View {
        Button {
            model.remember()
            onOpen(item.route)
        } label: {
            content(item)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("search.row.\(item.id)")
    }

    @ViewBuilder
    private func content(_ item: UniversalSearchItem) -> some View {
        switch item.content {
        case .title(let primary, let secondary, let badge):
            HStack(spacing: 12) {
                if let badge {
                    SurahNumberBadge(badge)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: primary)
                        .font(.noorScaled(16, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    if let secondary {
                        Text(verbatim: secondary)
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
        case .reference(let title):
            HStack(spacing: 12) {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(NoorColor.accentPrimary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.noorScaled(16, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text("Go to ayah")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                Spacer(minLength: 0)
            }
        case .snippet(let snippet, let reference, let isArabic, let isQuran):
            // Same shared row every other search draws; ayat use the Quran
            // face at the size the Quran tab's verse results use.
            SearchResultRow(before: snippet.before, match: snippet.match, after: snippet.after,
                            truncatedStart: snippet.truncatedStart, truncatedEnd: snippet.truncatedEnd,
                            reference: reference, isArabic: isArabic,
                            font: isQuran ? NoorFont.quran(size: 17) : .noorScaled(15))
        }
    }
}

#if DEBUG
#Preview("Search AR-RTL") {
    if let database = try? QuranDatabase() {
        UniversalSearchView(
            model: UniversalSearchModel(database: database, library: nil,
                                        tafsir: LearnTafsirSearch(), arabicUI: true,
                                        initialQuery: "2:255"),
            onOpen: { _ in })
            .environment(\.locale, Locale(identifier: "ar"))
            .environment(\.layoutDirection, .rightToLeft)
    }
}

#Preview("Search EN-LTR") {
    if let database = try? QuranDatabase() {
        UniversalSearchView(
            model: UniversalSearchModel(database: database, library: nil,
                                        tafsir: LearnTafsirSearch(), arabicUI: false,
                                        initialQuery: "baqara"),
            onOpen: { _ in })
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.layoutDirection, .leftToRight)
    }
}
#endif
