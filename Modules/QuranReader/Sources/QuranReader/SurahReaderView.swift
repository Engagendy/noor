import ContentDB
import DesignSystem
import QuranAudio
import SwiftUI
import Tafsir
import Translations

/// The reader. Mushaf and Madani-print modes page through the WHOLE mushaf
/// (1…604) — swiping past a surah's end continues into the next, with the
/// ornament header and basmala appearing inline, like a printed mushaf.
/// Ayah-by-ayah mode stays scoped to the opened surah.
public struct SurahReaderView: View {
    public enum DisplayMode: String {
        case mushaf, ayah, page
    }

    @State private var viewModel: SurahReaderViewModel
    @AppStorage("reader.fontSize") private var quranFontSize = 26.0
    @AppStorage("reader.mode") private var modeRaw = DisplayMode.mushaf.rawValue
    @AppStorage("reader.showTranslation") private var showTranslation = false
    @AppStorage("reader.wordByWord") private var wordByWord = false
    /// Hifz practice: ayah text hidden until tapped (ayah-list mode).
    @AppStorage("reader.hifz") private var hifzMode = false
    /// Tajweed rule colouring in the text. Opt-in, off by default: colour is
    /// a study aid, and the plain mushaf must stay the default reading view.
    /// Applies to the flow and ayah-by-ayah modes only — see `TajweedLegendView`
    /// and the note on `tajweedSpans` for why Madani print mode is excluded.
    @AppStorage("reader.tajweed") private var tajweedColors = false
    /// غريب القرآن in the reader: glossed words carry a faint dotted
    /// underline and a tap shows that ONE word's meaning.
    @AppStorage("reader.wordMeanings") private var wordMeanings = true
    @State private var meaningStore = WordMeaningStore()
    @State private var printedWords = PrintedWordMap()
    /// Drives the "download all word meanings" row in the options panel.
    @State private var meaningPack = TafsirService()
    /// The meaning card on screen, if any — only ever one.
    @State private var wordCard: WordCard?
    /// The pinned translation edition, or nil to follow the app language.
    /// The SAME key Settings uses — one source of truth (see `translationEditions`).
    @AppStorage(TranslationStore.defaultsKey) private var translationId: String?
    /// Screenshot/UI-test hook: NOOR_TAJWEED_LEGEND=1 opens the colour key.
    @State private var showTajweedLegend =
        ProcessInfo.processInfo.environment["NOOR_TAJWEED_LEGEND"] == "1"
    /// The draggable reading marker (see `ReadingMarker`), "" when unset.
    @AppStorage(ReadingMarker.defaultsKey) private var markerRaw = ""
    private var marker: ReadingMarker? { ReadingMarker(raw: markerRaw) }
    @State private var revealedKeys: Set<Int> = []
    /// Ayah the ayah-by-ayah list should scroll to for the marker.
    @State private var markerJump: Int?
    @State private var selectedKey: Int?          // surah*1000 + ayah
    @State private var showGoToPage = false
    @State private var showOptions =
        ProcessInfo.processInfo.environment["NOOR_SHOWOPTIONS"] == "1"
    @State private var currentPage = 0
    @State private var tafsirVerse: Verse?
    @State private var shareVerse: Verse?
    @State private var similarVerse: Verse?
    @State private var actionVerses: SurahReaderViewModel.PageGroup?
    /// Ayah whose note is open (from the note mark or the context menu).
    @State private var noteVerse: NoteTarget?
    /// Bookmark removal waiting for "this will delete the note" consent.
    @State private var removeVerse: Verse?
    /// Chrome visibility lives in the shared `ReaderChrome`, not in a local
    /// `@State`: the app layer's tab bar follows the same flag, so the bar
    /// and the top strip can never drift apart. Everything in this view
    /// keeps using `chromeVisible` exactly as before.
    private let chrome = ReaderChrome.shared
    private var chromeVisible: Bool {
        get { chrome.chromeVisible }
        nonmutating set { chrome.chromeVisible = newValue }
    }
    @State private var didAutoHide = false
    /// Surah index drawer (mirrors Android's SurahDrawer) — the reader's
    /// only visible exit now that the back chevron is the list button.
    @State private var showDrawer =
        ProcessInfo.processInfo.environment["NOOR_SHOWDRAWER"] == "1"
    /// The surah the reader is scoped to. Starts at the opened surah and
    /// follows the drawer's picks (ayah mode reloads around it).
    @State private var readingSurahId: Int
    /// Ayah to scroll to in ayah mode: the arrival ayah, then ayah 1 after
    /// a drawer jump. Nil once there is nothing left to jump to.
    @State private var arrivalAyah: Int?
    /// `surah * 1000 + ayah` the flowing mushaf should bring to the TOP of the
    /// page on arrival — a surah pick (ayah 1), a search hit, a bookmark, a
    /// juz. Most surahs begin halfway down a page, under the tail of the
    /// previous one; the page is a ScrollView here, so unlike the rigid Madani
    /// grid it can actually be scrolled there. Cleared by the page that
    /// honours it.
    @State private var scrollToKey: Int?
    /// Page currently granted room to scroll past its own end. Without it an
    /// ayah starting near the FOOT of a page can never reach the top — there
    /// is nothing below to pull up, so the ScrollView clamps and the arrival
    /// stays stranded mid-screen. That was the "sometimes" in the bug: it
    /// depended entirely on how far down the page the surah began. Granted
    /// only to the page being arrived at, and dropped on the next swipe, so
    /// ordinary reading never scrolls into empty space.
    @State private var overscrollPage: Int?

    /// Most ayat one share card / video may carry.
    private static let maxSharedAyat = 10

    /// Scroll id of an ayah's first fragment. Keyed globally (surah × 1000 +
    /// ayah), so it stays unique on a page that carries two surahs.
    private static func ayahAnchor(_ key: Int) -> String { "ayah-\(key)" }
    /// Scroll id of a surah's opening block (rule + basmala + first verses).
    private static func surahAnchor(_ surahId: Int) -> String { "surah-\(surahId)" }
    /// What to scroll to for an arrival. A surah's opening prefers the whole
    /// block so the basmala line is on screen too, not just ayah 1's words.
    private static func arrivalAnchor(_ key: Int) -> String {
        key % 1000 == 1 ? surahAnchor(key / 1000) : ayahAnchor(key)
    }
    @State private var downloader = SurahDownloader()
    @State private var fontStore = PageFontStore()
    @GestureState private var pinchScale: CGFloat = 1
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var appDirection
    @Environment(\.dismiss) private var dismiss

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    private let player: QuranAudioPlayer?
    private let translations: TranslationStore?
    private let layout: PageLayoutDatabase?
    private let surahId: Int
    private let scrollToAyah: Int?
    private let bookmarkedRefs: Set<String>       // "surah:ayah"
    private let onToggleBookmark: ((Int, Int) -> Void)?
    /// Notes / highlights / folders, "surah:ayah" → mark.
    private let marks: [String: AyahMark]
    private let markActions: BookmarkActions?
    private let hifz: HifzActions?
    private let database: QuranDatabase
    /// Opens the reader at another ayah (from the similar-ayat sheet); the
    /// app layer's own open routing.
    private let onOpenAyah: ((Int, Int) -> Void)?
    /// Explicit way out for the drawer's "Back to Quran" row. The app layer
    /// pops its own navigation path here: with both bars hidden, SwiftUI's
    /// `dismiss()` does NOT pop this reader on iOS 26 (verified on the
    /// simulator, and the interactive edge-swipe is gone with the bar), so
    /// the drawer row would otherwise be a dead end. Falls back to
    /// `dismiss()` when the host does not provide one (split view / previews).
    private let onExitReader: (() -> Void)?

    public init(
        database: QuranDatabase,
        surahId: Int,
        scrollToAyah: Int? = nil,
        player: QuranAudioPlayer? = nil,
        translations: TranslationStore? = nil,
        layout: PageLayoutDatabase? = nil,
        bookmarkedRefs: Set<String> = [],
        onToggleBookmark: ((Int, Int) -> Void)? = nil,
        marks: [String: AyahMark] = [:],
        markActions: BookmarkActions? = nil,
        hifz: HifzActions? = nil,
        onOpenAyah: ((Int, Int) -> Void)? = nil,
        onExitReader: (() -> Void)? = nil
    ) {
        self.hifz = hifz
        self.database = database
        self.onOpenAyah = onOpenAyah
        self.onExitReader = onExitReader
        self.layout = layout
        _viewModel = State(initialValue: SurahReaderViewModel(database: database, surahId: surahId))
        self.surahId = surahId
        self.scrollToAyah = scrollToAyah
        _readingSurahId = State(initialValue: surahId)
        _arrivalAyah = State(initialValue: scrollToAyah)
        self.player = player
        self.translations = translations
        self.bookmarkedRefs = bookmarkedRefs
        self.onToggleBookmark = onToggleBookmark
        self.marks = marks
        self.markActions = markActions
        // Position the pager before the first frame — no page-1 flash.
        let initial = SurahReaderViewModel.initialPage(
            database: database, surahId: surahId, ayah: scrollToAyah)
        _currentPage = State(initialValue: initial)
        if let ayah = scrollToAyah {
            // Arriving at a specific ayah (search/juz/bookmark): highlight it
            // — unless it is the reading marker's, whose line already
            // carries its own wash (Continue Reading opens there).
            if ReadingMarker.load()?.key != surahId * 1000 + ayah {
                _selectedKey = State(initialValue: surahId * 1000 + ayah)
            }
            _scrollToKey = State(initialValue: surahId * 1000 + ayah)
        } else if SurahReaderViewModel.sharedStructure(database)?
                    .page(surahId: surahId, ayah: 1) == initial {
            // Opened AT a surah with no ayah — tapping it in the index, which
            // is how most reading starts. Same treatment as a drawer pick:
            // highlight its first ayah, and in the flowing mushaf scroll that
            // opening line to the top instead of leaving it stranded halfway
            // down under the previous surah's tail.
            //
            // Skipped when `initialPage` resumed a page further into the
            // surah: that is a resume, and dragging it back to ayah 1 would
            // throw away where the reader actually was.
            _selectedKey = State(initialValue: surahId * 1000 + 1)
            _scrollToKey = State(initialValue: surahId * 1000 + 1)
        }
    }

    /// How far the audio pill slides up to clear the tab bar floating over
    /// the reader (measured against the real iOS 26 bar, 6.9" screen).
    private static let tabBarClearance: CGFloat = 62

    private var mode: DisplayMode { DisplayMode(rawValue: modeRaw) ?? .mushaf }
    private var liveFontSize: CGFloat {
        (quranFontSize * pinchScale).clamped(to: NoorMetrics.quranSizeRange)
    }
    /// Current word (1-based) if follow-along is reciting this exact ayah.
    private func recitingWordPosition(surahId: Int, ayah: Int) -> Int? {
        guard let key = player?.recitingWordKey,
              key / 1_000_000 == surahId, (key / 1_000) % 1_000 == ayah else { return nil }
        return key % 1_000
    }

    private var recitingKey: Int? {
        guard let current = player?.current else { return nil }
        return current.surah * 1000 + current.ayah
    }
    private var titleSurah: Surah? {
        if mode == .ayah { return viewModel.surah }
        // A page can straddle two surahs. When one of them is what we're
        // reciting or what the user just jumped to, name THAT one — landing
        // on 22:1 under the title "Al-Anbiya" reads like the jump missed.
        if let key = recitingKey ?? selectedKey,
           viewModel.page(surahId: key / 1000, ayah: key % 1000) == currentPage,
           let surah = viewModel.surahInfo(key / 1000) {
            return surah
        }
        return viewModel.surah(forPage: currentPage)
    }

    /// Background tap: close the options panel, else toggle chrome.
    /// Attached to page CONTENT (the horizontal pager consumes container taps).
    private func backgroundTapped() {
        // An open word meaning is dismissed first, like the options panel.
        if wordCard != nil {
            dismissWordCard()
            return
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            if showOptions { showOptions = false } else { chromeVisible.toggle() }
        }
    }

    // MARK: Word meanings (غريب القرآن)

    private func dismissWordCard() {
        guard wordCard != nil else { return }
        withAnimation(.easeInOut(duration: 0.2)) { wordCard = nil }
    }

    /// The ayah's words exactly as every mode numbers them: the stored text
    /// (minus the basmala the page draws on its own line), split on spaces,
    /// counting only tokens that carry a letter.
    private func ayahWords(surahId: Int, ayah: Int) -> [String] {
        guard let text = viewModel.text(surahId: surahId, ayah: ayah) else { return [] }
        let numbered = QuranFlow.numberedWords(text)
        return numbered.wordAt.map { numbered.tokens[$0] }
    }

    /// Word numbers of an ayah the edition glosses (the dotted hints).
    private func hintedWords(surahId: Int, ayah: Int) -> Set<Int> {
        meaningStore.glossedWords(surah: surahId, ayah: ayah) {
            ayahWords(surahId: surahId, ayah: ayah)
        }
    }

    /// Shows the meaning of one tapped word. False when there is nothing to
    /// show for it (the caller then treats the tap as it always did).
    ///
    /// `gharibOnly`: only a غريب القرآن gloss counts. Used where a tap
    /// already means something else — the Madani page (chrome) and the
    /// word-by-word cards (which print the English gloss themselves).
    private func showMeaning(surahId: Int, ayah: Int, word: Int, gharibOnly: Bool) -> Bool {
        guard wordMeanings else { return false }
        let key = surahId * 1000 + ayah
        // The same word again closes its card.
        if let open = wordCard, open.active.contains(key: key, word: word) {
            dismissWordCard()
            return true
        }
        let meaning = meaningStore.meaning(surah: surahId, ayah: ayah, word: word) {
            ayahWords(surahId: surahId, ayah: ayah)
        }
        guard let card = makeCard(surahId: surahId, ayah: ayah,
                                  words: meaning?.words ?? word...word, meaning: meaning?.meaning),
              card.meaning != nil || (!gharibOnly && card.gloss != nil) else { return false }
        withAnimation(.easeInOut(duration: 0.2)) { wordCard = card }
        return true
    }

    /// Builds the card for a stretch of an ayah's words.
    private func makeCard(surahId: Int, ayah: Int, words range: ClosedRange<Int>,
                          meaning: String?) -> WordCard? {
        var gloss: String?
        if !isArabicUI, let layout {
            let parts = ((try? layout.words(surahId: surahId, ayah: ayah)) ?? [])
                .filter {
                    printedWords.textWords(layout, surahId: surahId, ayah: ayah, position: $0.position)
                        .overlaps(range)
                }
                .map(\.translation)
                .filter { !$0.isEmpty }
            if !parts.isEmpty { gloss = parts.joined(separator: " ") }
        }
        guard let text = viewModel.text(surahId: surahId, ayah: ayah) else { return nil }
        // The title is the covered stretch of the DB text itself — whole
        // tokens, in order, including any pause mark between them.
        let numbered = QuranFlow.numberedWords(text)
        guard range.lowerBound >= 1, range.upperBound <= numbered.wordAt.count else { return nil }
        let title = numbered.tokens[numbered.wordAt[range.lowerBound - 1]...numbered.wordAt[range.upperBound - 1]]
            .joined(separator: " ")
        return WordCard(surahId: surahId, ayah: ayah, words: range, title: title,
                        meaning: meaning, gloss: gloss)
    }

    /// Moves the open card to the previous / next gloss of its ayah, or nil
    /// when there is none that way.
    private func wordCardStep(_ delta: Int) -> (() -> Void)? {
        guard let card = wordCard, card.meaning != nil else { return nil }
        let all = meaningStore.meanings(surah: card.surahId, ayah: card.ayah) {
            ayahWords(surahId: card.surahId, ayah: card.ayah)
        }.sorted { ($0.words.lowerBound, $0.words.count) < ($1.words.lowerBound, $1.words.count) }
        guard let index = all.firstIndex(where: { $0.words == card.words }),
              all.indices.contains(index + delta) else { return nil }
        let target = all[index + delta]
        return {
            guard let next = makeCard(surahId: target.surah, ayah: target.ayah,
                                      words: target.words, meaning: target.meaning) else { return }
            withAnimation(.easeInOut(duration: 0.15)) { wordCard = next }
        }
    }

    /// The open card's words as PRINTED positions, for the Madani page.
    private var printedActiveWords: ActiveWords? {
        guard let card = wordCard else { return nil }
        let positions = printedWords.positions(layout, surahId: card.surahId, ayah: card.ayah,
                                               covering: Set(card.words))
        guard let low = positions.min(), let high = positions.max() else { return card.active }
        return ActiveWords(key: card.active.key, words: low...high)
    }

    /// Surahs on screen, for loading their glosses.
    private var visibleSurahs: [Int] {
        guard mode != .ayah else { return [readingSurahId] }
        return viewModel.sections(forPage: currentPage).map(\.id)
    }

    /// A tap on an ayah of the list mode, optionally on one of its words.
    private func ayahTapped(_ verse: Verse, word: Int? = nil) {
        let key = verse.surahId * 1000 + verse.ayah
        if hifzMode && !revealedKeys.contains(key) {
            revealedKeys.insert(key)   // first tap: reveal for checking
            return
        }
        if let word, showMeaning(surahId: verse.surahId, ayah: verse.ayah, word: word, gharibOnly: false) {
            withAnimation(.easeInOut(duration: 0.25)) { selectedKey = key }
            return
        }
        dismissWordCard()
        withAnimation(.easeInOut(duration: 0.25)) {
            selectedKey = selectedKey == key ? nil : key
        }
    }

    public var body: some View {
        Group {
            switch mode {
            case .mushaf: mushafPager
            case .ayah: ayahList
            case .page: madaniPager
            }
        }
        // Rebuild the reading content when the drawer moves us to another
        // surah. The ayah rows carry explicit `.id("a<ayah>")`s and their
        // word-by-word loader is an on-appear `.task`, so keeping the old
        // identities left surah 18's words and translations on screen under
        // surah 22's title. A jump is rare and always a full context switch,
        // so re-creating the subtree is the honest answer.
        .id(readingSurahId)
        // The reading marker for the scrolling modes; the Madani page draws
        // its own per-line ribbon. Fed by the ayat's reported positions.
        .overlayPreferenceValue(MarkerTargetsKey.self) { targets in
            if mode != .page {
                ScrollMarkerRibbon(targets: targets,
                                   markerKey: marker?.key,
                                   markerWord: marker?.word ?? 1,
                                   onPlace: { placeMarker(key: $0, word: $1) },
                                   onJump: jumpToMarker)
            }
        }
        .coordinateSpace(name: ScrollMarkerRibbon.space)
        .environment(\.layoutDirection, .rightToLeft)
        .background(NoorColor.bgPrimary)
        // One word's meaning, floating over the foot of the page. An overlay
        // INSIDE the bottom inset: it sits above the audio pill and costs the
        // page (a rigid grid in Madani mode) not one point of height.
        .overlay(alignment: .bottom) {
            if let wordCard {
                WordMeaningCard(
                    card: wordCard,
                    direction: appDirection,
                    onPrevious: wordCardStep(-1),
                    onNext: wordCardStep(1),
                    onTafsir: {
                        let verse = viewModel.run(surahId: wordCard.surahId, from: wordCard.ayah, count: 1).first
                        dismissWordCard()
                        tafsirVerse = verse
                    },
                    onClose: dismissWordCard)
                    .environment(\.locale, locale)
                    // Clears the floating tab bar exactly as the pill does.
                    .offset(y: chromeVisible ? -Self.tabBarClearance : 0)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // Glosses for what is on screen: cache first, one quiet fetch per
        // surah otherwise (then offline). Re-run when the page's surahs are
        // known (after `load()`), on a page turn and when switched on.
        .task(id: "\(wordMeanings)|\(visibleSurahs)") {
            guard wordMeanings else { return }
            for surah in visibleSurahs { await meaningStore.ensure(surah: surah) }
        }
        .onChange(of: wordMeanings) { _, isOn in
            if !isOn { wordCard = nil }
        }
        // Constant-height top strip: content never reflows — the two rows
        // just cross-fade (full controls ↔ surah·time·juz).
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .overlay(alignment: .top) {
            if showOptions {
                // Scrim first: any tap outside the panel dismisses it, in
                // every reading mode (content taps don't reach here in the
                // list/flow modes, so the panel needs its own catcher).
                ZStack(alignment: .top) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { backgroundTapped() }
                    optionsPanel
                }
            }
        }
        // Above the options panel and the top strip: while the drawer is
        // open its scrim owns every tap, so the dismissal order stays
        // options → drawer → leave the reader (opening one closes the other).
        .overlay {
            if showDrawer {
                SurahDrawerView(
                    surahs: viewModel.allSurahs,
                    // What is on screen right now: in the pagers that is
                    // the surah of the current page, which swiping changes
                    // without any drawer pick.
                    currentSurahId: titleSurah?.id ?? readingSurahId,
                    isArabicUI: isArabicUI,
                    onPick: { open($0) },
                    onClose: { withAnimation(.easeInOut(duration: 0.25)) { showDrawer = false } },
                    onExitReader: {
                        showDrawer = false
                        if let onExitReader { onExitReader() } else { dismiss() }
                    })
                    .environment(\.locale, locale)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Inset, not overlay: Madani pages have no scroll and must
            // shrink above the pill rather than be covered by it.
            if let player, player.current != nil {
                AudioPillView(player: player)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.bottom, 6)
                    .padding(.top, 2)
                    // The tab bar floats OVER the reader while the chrome is
                    // up, right on top of the pill. Slide the pill clear of
                    // it — as an offset, never as padding, so this costs the
                    // page below not one point of height.
                    .offset(y: chromeVisible ? -Self.tabBarClearance : 0)
            }
        }
        // The tab bar comes back with the chrome (see `ReaderChrome` and
        // MainTabView). It must NOT resize the reader when it does: a
        // Madani page is a rigid 15-row grid stretched to the height it
        // gets, so every line would reflow on every tap. Ignoring the
        // container's bottom inset makes the bar float over the page
        // instead of insetting it; the home-indicator inset is padded back
        // in first so the layout is exactly what it was before the bar
        // existed (the window's inset never changes with the bar).
        .padding(.bottom, ReaderChrome.homeIndicatorInset)
        .ignoresSafeArea(.container, edges: .bottom)
        #if os(iOS)
        // Reader: no navigation bar, ever (the top strip replaces it).
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        #endif
        .simultaneousGesture(pinch)
        // Reader session bounds for the shared chrome state.
        .onAppear {
            chrome.readerAppeared()
            // Re-arm the auto-hide. `didAutoHide` is @State, so on a second
            // visit to the SAME view instance (leaving the tab and coming
            // back) the guard below was still true, the chrome never faded —
            // and the floating tab bar sat over the page for the rest of the
            // session.
            didAutoHide = false
        }
        .onDisappear { chrome.readerDisappeared() }
        .task {
            viewModel.load()
            // Opening a page counts even without swiping (resume accuracy
            // + khatmah credit for single-page sessions). This must run
            // AFTER load(): before it `structure`/`surah` are nil, so the
            // ayah-mode page lookup and lastSurah write would be no-ops.
            if mode == .ayah {
                persistPosition(page: viewModel.page(surahId: readingSurahId, ayah: scrollToAyah ?? 1))
            } else {
                persistPosition(page: currentPage)
            }
            // Continue-listening: start recitation at the arrival ayah.
            if UserDefaults.standard.bool(forKey: "pending.autoplay") {
                UserDefaults.standard.set(false, forKey: "pending.autoplay")
                let targetAyah = scrollToAyah ?? 1
                try? await Task.sleep(for: .milliseconds(400))
                if let verse = viewModel.verses.first(where: { $0.ayah == targetAyah })
                    ?? viewModel.verses.first {
                    startPlayback(from: verse)
                }
            }
            if !didAutoHide {
                didAutoHide = true
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation(.easeInOut(duration: 0.35)) { chromeVisible = false }
            }
            if showTranslation { await translations?.download() }
        }
        // "Take me back to what is being recited" — the pill's reference.
        .onChange(of: player?.resyncRequest) { _, _ in
            guard let key = recitingKey else { return }
            selectedKey = key
            guard mode != .ayah else { return }
            if let page = viewModel.page(surahId: key / 1000, ayah: key % 1000) {
                withAnimation(.easeInOut(duration: 0.3)) { currentPage = page }
            }
            // Mushaf: this is what actually scrolls it into view on the page.
            if mode == .mushaf { scrollToKey = key }
        }
        .onChange(of: recitingKey) { _, new in
            guard mode != .ayah, let new,
                  let page = viewModel.page(surahId: new / 1000, ayah: new % 1000)
            else { return }
            withAnimation(.easeInOut(duration: 0.3)) { currentPage = page }
        }
        .onChange(of: modeRaw) { _, _ in
            wordCard = nil
            // Switching reading mode mid-recitation: land directly on the
            // page being recited so the highlight is in view immediately.
            guard mode != .ayah, let key = recitingKey,
                  let page = viewModel.page(surahId: key / 1000, ayah: key % 1000)
            else { return }
            currentPage = page
        }
        .onChange(of: currentPage) { _, page in
            // The word the card explains is no longer on screen.
            wordCard = nil
            // Swiping off the arrival page takes its over-scroll room back.
            overscrollPage = nil
            guard mode != .ayah else { return }
            persistPosition(page: page)
        }
        .onAppear {
            switch ProcessInfo.processInfo.environment["NOOR_TEST_WBW"] {
            case "1":
                wordByWord = true
                modeRaw = DisplayMode.ayah.rawValue
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let first = viewModel.verses.first { startPlayback(from: first) }
                }
            case "2":
                wordByWord = false
                modeRaw = DisplayMode.page.rawValue
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    if let first = viewModel.sections(forPage: currentPage).first?.verses.first {
                        startPlayback(from: first)
                    }
                }
            default: break
            }
        }
        .onChange(of: selectedKey) { _, key in
            // Ayah-list mode: selecting an ayah pins the resume point to
            // its exact page.
            guard mode == .ayah, let key else { return }
            persistPosition(page: viewModel.page(surahId: key / 1000, ayah: key % 1000))
        }
        .sheet(isPresented: $showGoToPage) {
            GoToPageSheet(currentPage: max(currentPage, 1),
                          pageForJuz: { viewModel.page(forJuz: $0) }) { page in
                withAnimation(.easeInOut(duration: 0.3)) { currentPage = page }
            }
            .environment(\.locale, locale)
            .noorInterfaceDirection()
        }
        .sheet(isPresented: $showTajweedLegend) {
            TajweedLegendView()
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(item: $actionVerses) { group in
            AyahActionsSheet(
                verses: group.verses,
                bookmarkedRefs: bookmarkedRefs,
                onPlay: player == nil ? nil : { startPlayback(from: $0) },
                onTafsir: { verse in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { tafsirVerse = verse }
                },
                onShare: { verse in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shareVerse = verse }
                },
                onToggleBookmark: onToggleBookmark,
                markerKey: marker?.key,
                onPlaceMarker: { verse in
                    let line = (try? layout?.lines(page: group.page))?.first {
                        $0.kind == .words && $0.ayahRefs.contains {
                            $0.surahId == verse.surahId && $0.ayah == verse.ayah
                        }
                    }
                    if let line { placeMarker(page: group.page, line: line, ayah: verse.ayah) }
                },
                onRemoveMarker: { markerRaw = "" },
                marks: marks,
                markActions: markActions,
                hifz: hifz,
                onSimilar: { verse in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { similarVerse = verse }
                })
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        .sheet(item: $noteVerse) { verse in
            if let markActions {
                AyahNoteEditor(title: "\(verse.surahId):\(verse.ayah)",
                               initial: marks[verse.id]?.note ?? "", standalone: true) {
                    markActions.setNote(verse.surahId, verse.ayah, $0)
                }
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
            }
        }
        .confirmationDialog("Remove this bookmark?", isPresented: removeDialogShown,
                            titleVisibility: .visible, presenting: removeVerse) { verse in
            Button("Remove bookmark and note", role: .destructive) {
                onToggleBookmark?(verse.surahId, verse.ayah)
            }
        } message: { _ in
            Text("The note on this ayah will be deleted too.")
        }
        .sheet(item: $similarVerse) { verse in
            SimilarAyatSheet(database: database, surahId: verse.surahId, ayah: verse.ayah,
                             onGoToAyah: onOpenAyah)
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        .sheet(item: $tafsirVerse) { verse in
            TafsirSheetView(surahId: verse.surahId, ayah: verse.ayah, ayahText: verse.text)
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
        // Screenshot/UI-test hook: NOOR_SHARE_AYAH=<n> opens the share sheet
        // for that ayah once the surah has loaded.
        .task {
            guard let n = ProcessInfo.processInfo.environment["NOOR_SHARE_AYAH"].flatMap(Int.init) else { return }
            for _ in 0..<40 where viewModel.verses.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(1))
            shareVerse = viewModel.verses.first { $0.ayah == n }
        }
        .sheet(item: $shareVerse) { verse in
            ShareAyahSheet(
                verse: verse,
                surahName: viewModel.surahInfo(verse.surahId)?.nameTransliterated ?? "",
                run: { viewModel.run(surahId: verse.surahId, from: verse.ayah, count: $0) },
                // Capped: past a handful the card's text shrinks to nothing in
                // a 9:16 frame, and a status has a length limit anyway.
                available: min(Self.maxSharedAyat,
                               max(1, viewModel.ayahCount(surahId: verse.surahId) - verse.ayah + 1)),
                translation: { showTranslation
                    ? translations?.translation(surah: $0.surahId, ayah: $0.ayah) : nil })
                .presentationDetents([.medium, .large])
                .environment(\.locale, locale)
                .environment(\.layoutDirection, appDirection)
        }
    }

    /// Fixed-height strip: full controls ↔ minimal line, pure cross-fade.
    private var topBar: some View {
        ZStack {
            // Full chrome row
            HStack(spacing: 12) {
                // The surah drawer replaces the old back chevron: a bare
                // glyph, no chip (matching Android). Leaving the reader now
                // lives inside the drawer ("Back to Quran") and on the
                // interactive swipe-back.
                SurahListButton {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showOptions = false
                        showDrawer = true
                    }
                }
                Spacer()
                VStack(spacing: 0) {
                    Text(verbatim: titleSurah?.displayName(arabicUI: isArabicUI) ?? "")
                        .font(isArabicUI ? NoorFont.quran(size: 16) : .noorScaled(15, weight: .semibold))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    Button {
                        if mode != .ayah { showGoToPage = true }
                    } label: {
                        HStack(spacing: 3) {
                            Text(mode != .ayah && currentPage > 0
                                 ? "Juz \(viewModel.juz(forPage: currentPage)) · Page \(currentPage)"
                                 : "Juz \(viewModel.juz)")
                                .font(.noorScaled(11))
                            if mode != .ayah {
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                            }
                        }
                        .foregroundStyle(NoorColor.inkSecondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 22)
                    .accessibilityLabel("Go to page")
                    .accessibilityValue(mode != .ayah && currentPage > 0
                        ? Text("Juz \(viewModel.juz(forPage: currentPage)) · Page \(currentPage)")
                        : Text("Juz \(viewModel.juz)"))
                }
                Spacer()
                if let player {
                    Button {
                        // Toggles when something is loaded; starts otherwise.
                        if player.current != nil {
                            player.togglePlayPause()
                        } else if mode == .ayah {
                            if let first = viewModel.verses.first { startPlayback(from: first) }
                        } else if let first = viewModel.sections(forPage: currentPage).first?.verses.first {
                            startPlayback(from: first)
                        }
                    } label: {
                        Image(systemName: player.current != nil && player.isPlaying
                              ? "pause.fill" : "play.fill")
                            .font(.noorScaled(16))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(player.current != nil && player.isPlaying
                                        ? "Pause" : "Play recitation")
                }
                readerMenu
                    .frame(width: 44, height: 44)
            }
            .opacity(chromeVisible ? 1 : 0)
            // A zero-opacity SwiftUI view still takes taps. Without this the
            // list button would be live (and invisible) while the chrome is
            // hidden; with it, a tap there reaches the strip below and
            // reveals the chrome first — so the button is never a dead spot
            // and never an invisible trap, in every reading mode.
            .allowsHitTesting(chromeVisible)

            // Minimal reading row
            TimelineView(.everyMinute) { context in
                HStack {
                    Text(verbatim: titleSurah?.displayName(arabicUI: true) ?? "")
                        .font(NoorFont.quran(size: 15))
                    Spacer()
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.noorScaled(12).monospacedDigit())
                    Spacer()
                    Text(mode != .ayah && currentPage > 0
                         ? "Juz \(viewModel.juz(forPage: currentPage)) · Page \(currentPage)"
                         : "Juz \(viewModel.juz)")
                        .font(.noorScaled(12))
                }
                .foregroundStyle(NoorColor.inkSecondary)
            }
            .opacity(chromeVisible ? 0 : 1)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(NoorColor.bgPrimary.opacity(0.92))
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.3)) { chromeVisible.toggle() }
        }
    }

    /// Lazy native pager: only visible pages (±1) ever materialize — a
    /// 604-child TabView re-diffs everything per swipe and stutters.
    private var pagePosition: Binding<Int?> {
        Binding(
            get: { currentPage },
            set: { if let page = $0 { currentPage = page } })
    }

    private func lazyPager<Content: View>(
        @ViewBuilder content: @escaping (Int) -> Content
    ) -> some View {
        // Measured size, NOT containerRelativeFrame: the latter ignores the
        // top-strip safe-area inset, making pages taller than the viewport.
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(1...604, id: \.self) { page in
                        content(page)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .id(page)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: pagePosition)
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Madani page mode — the whole mushaf, pixel-faithful

    private var madaniPager: some View {
        lazyPager { page in
            MadaniPageView(
                page: page, layout: layout, fontStore: fontStore,
                surahName: { viewModel.surahInfo($0)?.nameArabic ?? "" },
                basmala: viewModel.basmalaForAnySurah,
                // Recitation wins while playing; a tapped/arrival selection
                // shows only when nothing is being recited.
                highlightKey: recitingKey ?? selectedKey,
                markHighlights: markHighlights,
                onTap: backgroundTapped,
                markerLine: marker?.page == page ? marker?.line : nil,
                hasMarker: marker != nil,
                onPlaceMarker: { line in placeMarker(page: page, line: line) },
                onJumpToMarker: jumpToMarker,
                ayahTitle: { ref in
                    let name = viewModel.surahInfo(ref.surahId)?.displayName(arabicUI: isArabicUI) ?? ""
                    return String(localized: "\(name), ayah \(ref.ayah)")
                },
                ayahText: { viewModel.text(surahId: $0.surahId, ayah: $0.ayah) },
                surahDisplayName: { viewModel.surahInfo($0)?.displayName(arabicUI: isArabicUI) ?? "" },
                // Hidden text gives no hints away in hifz mode.
                glossedWords: wordMeanings && !hifzMode ? { surahId, ayah in
                    printedWords.positions(layout, surahId: surahId, ayah: ayah,
                                           covering: hintedWords(surahId: surahId, ayah: ayah))
                } : nil,
                activeWords: printedActiveWords,
                // Only a word the edition glosses takes the tap; every other
                // tap on the page keeps toggling the chrome.
                onTapWord: wordMeanings && !hifzMode ? { ref in
                    ref.isWord && showMeaning(
                        surahId: ref.surahId, ayah: ref.ayah,
                        word: printedWords.textWords(layout, surahId: ref.surahId, ayah: ref.ayah,
                                                     position: ref.position).lowerBound,
                        gharibOnly: true)
                } : nil
            ) { refs in
                let verses = viewModel.sections(forPage: page)
                    .flatMap(\.verses)
                    .filter { verse in refs.contains { $0.surahId == verse.surahId && $0.ayah == verse.ayah } }
                guard !verses.isEmpty else { return }
                actionVerses = SurahReaderViewModel.PageGroup(page: page, verses: verses)
            }
        }
    }

    // MARK: Mushaf mode — the whole mushaf, flowing text

    private var mushafPager: some View {
        lazyPager { page in
            mushafPage(page)
        }
    }

    private func mushafPage(_ page: Int) -> some View {
        GeometryReader { geometry in
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.sections(forPage: page)) { section in
                        // Grouped (not loose siblings) so a surah's whole
                        // stretch — rule, basmala, verses — stays together.
                        VStack(alignment: .leading, spacing: 6) {
                            // Anchor on the section itself, not only on the
                            // words: a surah start is the common arrival, and
                            // a plain VStack is a far more dependable scroll
                            // target than a fragment inside a custom Layout.
                            // Surah name lives in the top bar — pages show only
                            // the basmala at a surah start (At-Tawbah has none).
                            if section.headerSurah != nil && section.basmala == nil {
                                Rectangle()
                                    .fill(NoorColor.accentGold.opacity(0.35))
                                    .frame(height: 0.7)
                                    .padding(.vertical, 10)
                            }
                            if let basmala = section.basmala {
                                Text(verbatim: basmala)
                                    .font(NoorFont.quran(size: liveFontSize * 0.92))
                                    .foregroundStyle(NoorColor.inkPrimary)
                                    .arabicBlock(alignment: .center)
                                    .padding(.bottom, 12)
                            }
                            tappableFlow(section: section, page: page)
                        }
                        // Only where the surah actually BEGINS — a section
                        // that merely continues one from the previous page
                        // must not advertise itself as that surah's opening.
                        .id(section.headerSurah != nil
                            ? Self.surahAnchor(section.id) : "sec-\(section.id)")
                    }
                    HStack(spacing: 10) {
                        Rectangle().fill(NoorColor.accentGold.opacity(0.35)).frame(height: 0.5)
                        Text(verbatim: page.arabicIndic)
                            .font(.noorScaled(12))
                            .foregroundStyle(NoorColor.accentGold)
                        Rectangle().fill(NoorColor.accentGold.opacity(0.35)).frame(height: 0.5)
                    }
                    .padding(.top, 10)
                    .accessibilityLabel("Page \(page)")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 18)
                .padding(.bottom, page == overscrollPage ? geometry.size.height : 0)
                .contentShape(Rectangle())
                .onTapGesture(perform: backgroundTapped)
            }
            // Runs on appear (the lazy pager BUILDS the target page on a jump)
            // and again whenever a new arrival is requested for a page already
            // on screen.
            .task(id: scrollToKey) { await scrollToArrivalAyah(on: page, proxy: proxy) }
            // Follow the recitation: bring the ayah being recited into view.
            // The page itself is flipped by the `recitingKey` handler on the
            // body; this scrolls WITHIN the page, which is what was missing —
            // on a dense page the recited ayah could be entirely off-screen.
            .onChange(of: recitingKey) { _, new in
                guard let new, page == currentPage,
                      viewModel.page(surahId: new / 1000, ayah: new % 1000) == page
                else { return }
                follow(Self.ayahAnchor(new), proxy: proxy)
            }
        }
        }
    }

    /// Keeps the ayah being recited in view.
    ///
    /// Scrolled TWICE on purpose. The rows are laid out lazily and the
    /// word-by-word glosses arrive asynchronously, so the content above the
    /// target keeps growing for a moment after the first scroll and shoves it
    /// back off-screen — which is why the recited ayah kept ending up at the
    /// bottom, half behind the audio pill. The second pass lands once the
    /// layout has settled.
    private func follow(_ anchor: String, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.3)) {
            proxy.scrollTo(anchor, anchor: .center)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(anchor, anchor: .center)
            }
        }
    }

    /// Brings the ayah we arrived at to the top of the flowing page — a picked
    /// surah's opening, a search hit, a bookmark, a juz start.
    ///
    /// This waits rather than firing once: opening the reader cold, the page
    /// is on screen BEFORE `load()` has run, so for a moment there is no
    /// structure to resolve the anchor against and no view carrying it —
    /// scrolling then is a silent no-op. The anchor is only consumed once the
    /// content is really there.
    private func scrollToArrivalAyah(on page: Int, proxy: ScrollViewProxy) async {
        guard scrollToKey != nil else { return }
        for _ in 0..<40 {
            guard let key = scrollToKey else { return }   // another page took it
            if page == currentPage,
               viewModel.page(surahId: key / 1000, ayah: key % 1000) == page,
               !viewModel.sections(forPage: page).isEmpty {
                scrollToKey = nil
                // Room to pull a late-page ayah all the way up, granted BEFORE
                // the scroll: scrolling into padding that does not exist yet
                // just clamps short.
                overscrollPage = page
                let anchor = Self.arrivalAnchor(key)
                // Twice, either side of a frame: the first pass can still land
                // before the new bottom inset has been laid out.
                try? await Task.sleep(for: .milliseconds(80))
                proxy.scrollTo(anchor, anchor: .top)
                try? await Task.sleep(for: .milliseconds(140))
                proxy.scrollTo(anchor, anchor: .top)
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Every word is tappable — tap selects ITS ayah; long-press = actions.
    private func tappableFlow(section: SurahReaderViewModel.PageSection, page: Int) -> some View {
        // Resolved once per page, not per word: the view model caches the
        // query, but the dictionary lookup would still be per fragment.
        let spans = tajweedColors ? viewModel.tajweedSpans(forPage: page) : [:]
        // `QuranFlow` numbers its fragments from 0 per section, so the plain
        // item id is NOT unique across a page that holds two surahs — the
        // non-anchor ids are namespaced by section to keep every scroll id on
        // the page distinct.
        let anchors = viewModel.ayahStartItemIDs(section: section, page: page)
        return RTLFlowLayout(horizontalSpacing: liveFontSize * 0.3,
                             verticalSpacing: liveFontSize * NoorMetrics.quranLineSpacingFactor) {
            ForEach(viewModel.flowItems(section: section, page: page)) { item in
                let key = item.surahId * 1000 + item.ayah
                let isSelected = selectedKey == key
                let isWord = item.kind == .word
                QuranFlowWord(item: item,
                              font: NoorFont.quran(size: item.kind == .marker
                                                   ? liveFontSize * 0.62 : liveFontSize),
                              isReciting: recitingKey == key,
                              spans: spans[key] ?? [])
                    .id(anchors.contains(item.id) ? Self.ayahAnchor(key)
                                                  : "w\(section.id)-\(item.id)")
                    .markerTarget(key, word: item.wordIndex, enabled: isWord)
                    .padding(.horizontal, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isSelected || recitingKey == key ? NoorColor.stateReciting
                                  : markTint(key))
                    )
                    .overlay(alignment: .top) {
                        // Note mark on the ayah's end sign; opens the note.
                        if item.kind == .marker, hasNote(key) {
                            NoteIndicator { noteVerse = NoteTarget(surahId: item.surahId, ayah: item.ayah) }
                                .offset(y: -22)
                        }
                    }
                    .modifier(WordMeaningDecor(
                        hinted: wordMeanings && isWord
                            && hintedWords(surahId: item.surahId, ayah: item.ayah).contains(item.wordIndex),
                        active: isWord && (wordCard?.active.contains(key: key, word: item.wordIndex) ?? false)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // A word with a meaning shows it (and keeps its ayah
                        // selected); any other tap selects as before.
                        if isWord, showMeaning(surahId: item.surahId, ayah: item.ayah,
                                               word: item.wordIndex, gharibOnly: false) {
                            withAnimation(.easeInOut(duration: 0.25)) { selectedKey = key }
                            return
                        }
                        dismissWordCard()
                        withAnimation(.easeInOut(duration: 0.25)) {
                            selectedKey = isSelected ? nil : key
                        }
                    }
                    .contextMenu {
                        if let verse = section.verses.first(where: {
                            $0.surahId == item.surahId && $0.ayah == item.ayah
                        }) {
                            contextActions(for: verse)
                        }
                    }
            }
        }
        .environment(\.layoutDirection, .leftToRight)  // layout places RTL itself
        .frame(maxWidth: .infinity)
        // VoiceOver: per-word fragments laid out by hand would be read one
        // word at a time and, under the LTR layout environment, left to
        // right. Replace them with one synthetic element per AYAH, in
        // mushaf order, carrying its DB text and the ayah actions.
        .accessibilityElement(children: .contain)
        .accessibilityChildren {
            VStack(spacing: 0) {
                ForEach(section.verses) { verse in
                    flowAyahAccessibility(verse)
                }
            }
        }
    }

    // MARK: Bookmark marks (highlight tint, note indicator)

    /// The user's highlight wash for an ayah — the SAME fill slot the
    /// recitation/selection wash uses, which always wins over it.
    private func markTint(_ key: Int) -> Color {
        NoorColor.highlight(marks["\(key / 1000):\(key % 1000)"]?.highlight ?? 0) ?? Color.clear
    }

    private func hasNote(_ key: Int) -> Bool {
        markActions != nil && marks["\(key / 1000):\(key % 1000)"]?.note.isEmpty == false
    }

    /// surah*1000+ayah → highlight index, for page mode.
    private var markHighlights: [Int: Int] {
        var out: [Int: Int] = [:]
        for (id, mark) in marks where mark.highlight != 0 {
            let parts = id.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 { out[parts[0] * 1000 + parts[1]] = mark.highlight }
        }
        return out
    }

    private var removeDialogShown: Binding<Bool> {
        Binding(get: { removeVerse != nil }, set: { if !$0 { removeVerse = nil } })
    }

    /// One VoiceOver stop for an ayah of the flow mushaf.
    private func flowAyahAccessibility(_ verse: Verse) -> some View {
        let key = verse.surahId * 1000 + verse.ayah
        let name = viewModel.surahInfo(verse.surahId)?.displayName(arabicUI: isArabicUI) ?? ""
        var value = AttributedString(viewModel.text(surahId: verse.surahId, ayah: verse.ayah) ?? "")
        value.languageIdentifier = "ar"
        return Rectangle()
            .fill(Color.clear)
            .accessibilityElement()
            .accessibilityLabel(Text("\(name), ayah \(verse.ayah)"))
            .accessibilityValue(Text(value))
            .accessibilityAddTraits(selectedKey == key || recitingKey == key ? .isSelected : [])
            .accessibilityAction {
                selectedKey = selectedKey == key ? nil : key
            }
            .accessibilityActions { contextActions(for: verse) }
    }

    /// Long-press context menu actions for one ayah.
    @ViewBuilder
    private func contextActions(for verse: Verse) -> some View {
        if player != nil {
            Button {
                startPlayback(from: verse)
            } label: {
                Label("Play from here", systemImage: "play.fill")
            }
        }
        Button {
            tafsirVerse = verse
        } label: {
            Label("Tafsir", systemImage: "book")
        }
        if let onToggleBookmark {
            Button {
                if hasNote(verse.surahId * 1000 + verse.ayah) {
                    removeVerse = verse
                } else {
                    onToggleBookmark(verse.surahId, verse.ayah)
                }
            } label: {
                Label("Bookmark",
                      systemImage: bookmarkedRefs.contains(verse.id) ? "bookmark.fill" : "bookmark")
            }
        }
        if let markActions {
            Button {
                noteVerse = NoteTarget(surahId: verse.surahId, ayah: verse.ayah)
            } label: {
                Label(marks[verse.id]?.note.isEmpty == false ? "Edit note" : "Add note",
                      systemImage: "note.text")
            }
            Menu {
                ForEach(1...NoorColor.highlightCount, id: \.self) { index in
                    Button(role: nil) {
                        markActions.setHighlight(verse.surahId, verse.ayah, index)
                    } label: {
                        Text(AyahHighlight.name(index))
                    }
                }
                Button("Clear highlight") {
                    markActions.setHighlight(verse.surahId, verse.ayah, 0)
                }
            } label: {
                Label("Highlight", systemImage: "highlighter")
            }
        }
        Button {
            shareVerse = verse
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        if let count = SimilarAyat.shared?.count(surah: verse.surahId, ayah: verse.ayah), count > 0 {
            Button {
                similarVerse = verse
            } label: {
                Label("Similar ayat (\(count))", systemImage: "square.on.square")
            }
        }
        if let hifz {
            let memorized = hifz.isMemorized(verse.surahId, verse.ayah)
            Button {
                hifz.toggle(verse.surahId, verse.ayah)
            } label: {
                Label(memorized ? "Unmark as memorized" : "Mark as memorized",
                      systemImage: memorized ? "checkmark.circle.fill" : "checkmark.circle")
            }
            if verse.ayah > 1 {
                Button {
                    hifz.markUpTo(verse.surahId, verse.ayah)
                } label: {
                    Label("Memorized up to here", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            }
        }
        if marker?.key == verse.surahId * 1000 + verse.ayah {
            Button {
                markerRaw = ""
            } label: {
                Label("Remove reading marker", systemImage: "flag.slash")
            }
        } else {
            Button {
                placeMarker(key: verse.surahId * 1000 + verse.ayah, word: 1)
            } label: {
                Label("Place reading marker here", systemImage: "flag")
            }
        }
        Button {
            let text = "\(verse.text) \u{2067}﴿\(verse.ayah.arabicIndic)﴾\u{2069} — \(verse.surahId):\(verse.ayah)"
            #if os(iOS)
            UIPasteboard.general.string = text
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #endif
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
    }

    // MARK: Ayah mode — lazy vertical list (opened surah)

    private var ayahList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if let basmala = viewModel.basmala {
                        Text(verbatim: basmala)
                            .font(NoorFont.quran(size: liveFontSize * 0.92))
                            .foregroundStyle(NoorColor.inkPrimary)
                            .arabicBlock(alignment: .center)
                            .padding(.bottom, 14)
                    }
                    // `id: \.ayah` and NO explicit `.id()` on the row.
                    //
                    // `Verse` is Identifiable, so `ForEach(verses)` already
                    // gives each row an identity ("2:1"); adding `.id("a1")`
                    // inside the body layered a SECOND one on top, and
                    // `ScrollViewProxy.scrollTo` then resolved neither — every
                    // scroll here was silently inert, which is why the list
                    // never followed the recitation and never landed on the
                    // ayah arrived at from search, a bookmark or a juz.
                    // Bisected against a standalone probe: swapping this one
                    // ForEach is the whole difference. The scroll target is
                    // now the ayah number itself.
                    ForEach(viewModel.verses, id: \.ayah) { verse in
                        ayahBlock(verse)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 18)
                .contentShape(Rectangle())
                .onTapGesture(perform: backgroundTapped)
            }
            .onChange(of: viewModel.verses.count) {
                if let ayah = arrivalAyah { proxy.scrollTo(ayah, anchor: .top) }
            }
            // UI-test finding: when the list is first built the verses are
            // already loaded, so the count never CHANGES and the onChange
            // above never fired — `noor://quran/2/58`, a search result or a
            // bookmark opened ayah-by-ayah mode at ayah 1 instead of the ayah.
            // Scroll once when the list appears (after a layout tick).
            .task {
                guard let ayah = arrivalAyah, ayah > 1 else { return }
                try? await Task.sleep(for: .milliseconds(150))
                proxy.scrollTo(ayah, anchor: .top)
            }
            // Drawer jump: land at the top of the new surah even when the
            // ayah count happens to be unchanged.
            .onChange(of: readingSurahId) {
                proxy.scrollTo(1, anchor: .top)
            }
            // The parked marker ribbon was tapped: bring the marked ayah back.
            .onChange(of: markerJump) { _, ayah in
                guard let ayah else { return }
                markerJump = nil
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(ayah, anchor: .center) }
            }
            // Follow the recitation: keep the ayah being recited in view.
            .onChange(of: recitingKey) { _, new in
                guard let new, new / 1000 == readingSurahId else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(new % 1000, anchor: .center)
                }
            }
        }
    }

    /// Text to RENDER for an ayah in the list. The ayah-list header already
    /// draws its own basmala line (surahs 2…114 except 9), and the DB keeps
    /// that basmala inside ayah 1's text — strip the leading copy so it does
    /// not appear twice. See BasmalaPrefix; sharing/copy/tafsir keep the
    /// stored text as-is.
    private func displayText(_ verse: Verse) -> String {
        guard verse.ayah == 1, let basmala = viewModel.basmala else { return verse.text }
        return BasmalaPrefix.strippingLeadingBasmala(from: verse.text, basmala: basmala)
    }

    private func ayahBlock(_ verse: Verse) -> some View {
        let key = verse.surahId * 1000 + verse.ayah
        let isSelected = selectedKey == key
        let isReciting = recitingKey == key
        return VStack(alignment: .leading, spacing: 10) {
            if wordByWord, let layout {
                WordByWordContainer(
                    layout: layout, surahId: verse.surahId, ayah: verse.ayah, fontSize: liveFontSize,
                    highlightPosition: recitingWordPosition(surahId: verse.surahId, ayah: verse.ayah),
                    // A glossed word shows its meaning; the rest keep
                    // opening the ayah's tafsir.
                    onTapWord: { word in
                        if !showMeaning(
                            surahId: verse.surahId, ayah: verse.ayah,
                            word: printedWords.textWords(layout, surahId: verse.surahId, ayah: verse.ayah,
                                                         position: word.position).lowerBound,
                            gharibOnly: true) {
                            tafsirVerse = verse
                        }
                    })
            } else {
                // Shared word-by-word flow (QuranFlowText): one Text(verbatim:)
                // per fragment, placed right-to-left by RTLFlowLayout — the
                // same path the mushaf page and the kids reader use. Never go
                // back to `Text + Text` concatenation: one bidi run spanning
                // the ayah body and its end marker is what scrambled the
                // Arabic in the kids reader. The end marker and the basmala
                // strip on ayah 1 both come from QuranFlow.items; the sajdah
                // sign ۩ is already in the Tanzil text so nothing is appended.
                // Tap, long-press (ayah actions), bookmarking, hifz blur and
                // the selection background all live on the enclosing block, so
                // the flow itself needs no callbacks.
                QuranFlowText(
                    items: QuranFlow.items(verses: [verse],
                                           basmalaToStrip: viewModel.basmala),
                    fontSize: liveFontSize,
                    highlightKey: isReciting ? key : nil,
                    // Whole-surah dictionary, looked up by ayah key inside —
                    // filtering to this ayah would copy it on every render.
                    tajweed: tajweedColors ? viewModel.tajweedSpansForSurah() : [:],
                    reportsMarkerTargets: true,
                    isHinted: wordMeanings ? { item in
                        hintedWords(surahId: item.surahId, ayah: item.ayah).contains(item.wordIndex)
                    } : nil,
                    activeWords: wordCard?.active,
                    // The word's own tap: the block's tap behind it would
                    // never see it, so it does the block's job too.
                    onTapWord: wordMeanings ? { item in
                        ayahTapped(verse, word: item.kind == .word ? item.wordIndex : nil)
                    } : nil)
            }
            if showTranslation {
                translationSlot(for: verse)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected || isReciting ? NoorColor.stateReciting : markTint(key))
        )
        .overlay(alignment: .topTrailing) {
            if hasNote(key) {
                NoteIndicator { noteVerse = NoteTarget(surahId: verse.surahId, ayah: verse.ayah) }
            }
        }
        .contentShape(Rectangle())
        // Word-by-word cards are not flow words: the block stands in as
        // one marker line (the plain flow reports every word itself).
        .markerTarget(key, word: 1, enabled: wordByWord)
        .blur(radius: hifzMode && !revealedKeys.contains(key) && !isReciting ? 7 : 0)
        .animation(.easeInOut(duration: 0.25), value: revealedKeys)
        .onTapGesture { ayahTapped(verse) }
        .contextMenu { contextActions(for: verse) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Ayah \(verse.ayah)")
        .accessibilityValue(displayText(verse))
        .accessibilityAddTraits(isSelected || isReciting ? .isSelected : [])
        // The long-press menu, reachable from the VoiceOver actions rotor.
        .accessibilityActions { contextActions(for: verse) }
    }

    /// The translation line under one ayah — and, when there is not one yet,
    /// WHY there is not one.
    ///
    /// This slot is never allowed to render nothing while the reader has
    /// asked for a translation. It used to be a plain `if let` on the text,
    /// so a store that was still downloading — or had failed — made every
    /// ayah silently skip the line and the switch looked dead. A feature
    /// that fails visibly can be diagnosed; one that fails silently makes
    /// the app look broken. Mirrors Android's `TranslationLine`.
    @ViewBuilder
    private func translationSlot(for verse: Verse) -> some View {
        if let translation = translations?.translation(surah: verse.surahId, ayah: verse.ayah) {
            Text(verbatim: translation)
                .font(NoorFont.translation)
                .foregroundStyle(NoorColor.inkSecondary)
                .lineSpacing(4)
                .multilineTextAlignment(.leading)
                // The frame sits INSIDE the direction override (below) so
                // `.leading` is the edition's own start edge: a short
                // Turkish line at the left, a Persian one at the right.
                // Outside it, `.leading` resolved against the RTL Quran
                // block and pushed every LTR gloss to the right edge.
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, translations?.isRTL == true ? .rightToLeft : .leftToRight)
        } else if let translations {
            switch translations.state {
            case .downloading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Downloading translation…")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                // The frame must sit INSIDE the direction override: applied
                // after it, `.leading` would resolve against the RTL Quran
                // block and push an English status line to the right edge.
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, appDirection)
            // Ready, yet this ayah has no line: the edition itself is short
            // of it. Nothing to retry, and a false error would be worse.
            case .ready:
                EmptyView()
            case .notDownloaded, .failed:
                Button {
                    Task { await translations.download() }
                } label: {
                    Text("Translation unavailable — tap to retry")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.accentPrimary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .environment(\.layoutDirection, appDirection)
            }
        }
    }

    /// Drawer pick: close the drawer and take the reader to that surah, in
    /// whichever mode is showing — the pagers jump to its first mushaf page,
    /// ayah mode reloads scoped to it.
    private func open(_ surah: Surah) {
        withAnimation(.easeInOut(duration: 0.25)) { showDrawer = false }
        readingSurahId = surah.id
        arrivalAyah = 1
        // A surah rarely starts at the top of its page — most begin halfway
        // down, under the tail of the previous one. Highlight its first ayah
        // (exactly as arriving from search/bookmarks does) so the eye lands
        // on the start instead of hunting the page for it.
        selectedKey = surah.id * 1000 + 1
        revealedKeys = []
        viewModel.open(surahId: surah.id)
        if mode == .ayah {
            persistPosition(page: viewModel.page(surahId: surah.id, ayah: 1))
        } else if let page = viewModel.page(surahId: surah.id, ayah: 1) {
            currentPage = page      // no animation: jumps can be 600 pages
            // Flowing mushaf: scroll the opening line up to the top of the
            // page too (the Madani grid can't scroll — it gets the highlight).
            scrollToKey = surah.id * 1000 + 1
        }
    }

    /// Drops the reading marker on a printed line. The ayah defaults to the
    /// line's first — the one in progress there; the actions sheet passes
    /// the exact ayah picked.
    private func placeMarker(page: Int, line: PageLine, ayah: Int? = nil) {
        let index = ayah.flatMap { a in line.ayahRefs.firstIndex { $0.ayah == a } } ?? 0
        guard line.ayahRefs.indices.contains(index) else { return }
        let ref = line.ayahRefs[index]
        let word = line.refStarts.indices.contains(index) ? line.refStarts[index] : 1
        markerRaw = ReadingMarker(page: page, line: line.line,
                                  surahId: ref.surahId, ayah: ref.ayah, word: word).raw
    }

    /// Marks a line from the scrolling modes by its first word. Stored with
    /// the Madani line that word sits on, so every mode agrees on it: the
    /// last printed line where this ayah has started by `word`.
    private func placeMarker(key: Int, word: Int) {
        let surahId = key / 1000, ayah = key % 1000
        guard let startPage = viewModel.page(surahId: surahId, ayah: ayah) else { return }
        // A long ayah can run onto the next printed page.
        var page = startPage, lineNumber = 1
        for candidate in startPage...min(startPage + 1, 604) {
            for line in (try? layout?.lines(page: candidate)) ?? [] where line.kind == .words {
                guard let index = line.ayahRefs.firstIndex(where: {
                    $0.surahId == surahId && $0.ayah == ayah
                }) else { continue }
                let start = line.refStarts.indices.contains(index) ? line.refStarts[index] : 1
                if start <= word { page = candidate; lineNumber = line.line }
            }
        }
        markerRaw = ReadingMarker(page: page, line: lineNumber,
                                  surahId: surahId, ayah: ayah, word: word).raw
    }

    /// The parked ribbon was tapped: go back to the marker, in any mode.
    private func jumpToMarker() {
        guard let marker else { return }
        switch mode {
        case .page, .mushaf:
            if abs(currentPage - marker.page) <= 2 {
                withAnimation(.easeInOut(duration: 0.3)) { currentPage = marker.page }
            } else {
                currentPage = marker.page   // no animation: jumps can be 600 pages
            }
            if mode == .mushaf { scrollToKey = marker.key }
        case .ayah:
            if marker.surahId == readingSurahId {
                markerJump = marker.ayah
            } else {
                readingSurahId = marker.surahId
                arrivalAyah = marker.ayah
                revealedKeys = []
                viewModel.open(surahId: marker.surahId)
            }
        }
    }

    /// Direct defaults writes: the reader must NOT observe these via
    /// @AppStorage or every swipe re-renders the whole pager.
    private func persistPosition(page: Int?) {
        guard let page, page > 0 else { return }
        let defaults = UserDefaults.standard
        if page > defaults.integer(forKey: "khatmah.maxPage") {
            defaults.set(page, forKey: "khatmah.maxPage")
        }
        defaults.set(page, forKey: "reader.lastPage")
        // When, for the Today "Continue" strip's most-recent-first order.
        defaults.set(Date().timeIntervalSince1970, forKey: "reader.lastReadAt")
        if let surah = viewModel.surah(forPage: page) {
            defaults.set(surah.id, forKey: "reader.lastSurah")
        }
        // Khatmah frontier: only SEQUENTIAL reading advances the plan —
        // viewing the next-unread page marks it read. Jumping around
        // (search, bookmarks, browsing) never inflates progress.
        let frontier = defaults.integer(forKey: "khatmah.page")
        if frontier > 0, page == frontier {
            defaults.set(page + 1, forKey: "khatmah.page")
        }
        // Reading streak: any reader session counts the day.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date()).timeIntervalSince1970
        let last = defaults.double(forKey: "streak.lastDay")
        if last != today {
            let yesterday = calendar.date(byAdding: .day, value: -1,
                to: calendar.startOfDay(for: Date()))?.timeIntervalSince1970
            let count = last == yesterday ? defaults.integer(forKey: "streak.count") + 1 : 1
            defaults.set(count, forKey: "streak.count")
            defaults.set(today, forKey: "streak.lastDay")
            if count > defaults.integer(forKey: "streak.best") {
                defaults.set(count, forKey: "streak.best")
            }
        }
    }

    private func startPlayback(from verse: Verse) {
        guard let surah = viewModel.surahInfo(verse.surahId) else { return }
        // Continuous playback flows into the next surah. The view model is
        // captured STRONGLY in both closures: the player now outlives this
        // reader (it survives a language change that rebuilds the shell),
        // and with a weak capture the recitation then stopped at the end of
        // the surah and the lock screen lost the ayah text. No cycle — the
        // view model knows nothing of the player.
        player?.surahAdvance = { [viewModel] surahId in
            guard let next = viewModel.surahInfo(surahId) else { return nil }
            return (ayahCount: next.ayahCount,
                    title: next.displayName(arabicUI: isArabicUI),
                    arabicTitle: next.nameArabic)
        }
        // Lock screen / Control Center show the ayah being recited.
        player?.ayahText = { [viewModel] surahId, ayah in
            viewModel.text(surahId: surahId, ayah: ayah)
        }
        if let page = viewModel.page(surahId: verse.surahId, ayah: verse.ayah),
           let last = viewModel.sections(forPage: page).flatMap(\.verses).last {
            player?.pageEndAyah = last.surahId == verse.surahId ? last.ayah : surah.ayahCount
        }
        // Word-by-word + a timing-capable reciter: gapless follow-along
        // (Alafasy, Husary, Minshawi, Abdul Basit, and more). Translated
        // readings interleave per ayah, so they need the ayah player.
        if wordByWord, let player, player.translationVoice == .none,
           let qfId = player.reciter.qfTimingId {
            let title = surah.displayName(arabicUI: isArabicUI)
            Task {
                let ok = await player.playFollowAlong(
                    surah: surah.id, ayahCount: surah.ayahCount, from: verse.ayah,
                    title: title, arabicTitle: surah.nameArabic, qfReciterId: qfId)
                if !ok {
                    player.play(surah: surah.id, ayahCount: surah.ayahCount, from: verse.ayah,
                                title: title, arabicTitle: surah.nameArabic,
                                pageEndAyah: player.pageEndAyah)
                }
            }
        } else {
            player?.play(
                surah: surah.id,
                ayahCount: surah.ayahCount,
                from: verse.ayah,
                title: surah.displayName(arabicUI: isArabicUI),
                arabicTitle: surah.nameArabic,
                pageEndAyah: player?.pageEndAyah)
        }
        withAnimation(.easeInOut(duration: 0.25)) { selectedKey = nil }
    }

    // MARK: Controls

    private var pinch: some Gesture {
        MagnificationGesture()
            .updating($pinchScale) { value, state, _ in state = value }
            .onEnded { value in
                quranFontSize = (quranFontSize * value).clamped(to: NoorMetrics.quranSizeRange)
            }
    }

    /// The Aa button toggles a custom dropdown panel (SwiftUI-owned, so it
    /// honors RTL — the system Menu follows the process language and can't).
    private var readerMenu: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                showDrawer = false
                showOptions.toggle()
            }
        } label: {
            Text(verbatim: "Aa")
                .font(.noorScaled(17, weight: .semibold))
                .foregroundStyle(showOptions ? NoorColor.accentGold : NoorColor.accentPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reader options")
        .accessibilityAddTraits(showOptions ? .isSelected : [])
        .onChange(of: showTranslation) { _, enabled in
            if enabled {
                modeRaw = DisplayMode.ayah.rawValue
                Task { await translations?.download() }
            }
        }
        .onChange(of: hifzMode) { _, _ in revealedKeys = [] }
        .onChange(of: wordByWord) { _, enabled in
            if enabled { modeRaw = DisplayMode.ayah.rawValue }
        }
    }

    /// Edition list for the options panel. Hand-drawn rows, NOT a system
    /// `Picker`: a menu follows the process language and cannot mirror for
    /// RTL — the same reason this panel exists instead of a `Menu`.
    private var translationEditions: some View { translationEditionsList }

    private var translationEditionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            editionRow(id: "", title: String(localized: "Follow app language"))
            ForEach(TranslationStore.allEditions, id: \.id) { edition in
                editionRow(id: edition.id, title: edition.displayName)
            }
        }
    }

    private var translationEditionsList: some View {
        ScrollView {
            translationEditionRows.padding(.horizontal, 12)
        }
        .frame(maxHeight: 190)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(NoorColor.inkPrimary.opacity(0.04)))
    }

    private func editionRow(id: String, title: String) -> some View {
        let selected = (translationId ?? "") == id
        return Button {
            // Picking the first row again un-pins, exactly as in Settings.
            translationId = id.isEmpty ? nil : id
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: title)
                    .font(.noorScaled(14))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 40)
    }

    /// Writes deferred one tick: selecting a mode swaps the whole pager —
    /// synchronous writes from inside the picker abort with
    /// "AttributeGraph: setting value during update".
    private func deferred<V>(_ binding: Binding<V>) -> Binding<V> {
        Binding(
            get: { binding.wrappedValue },
            set: { newValue in
                Task { @MainActor in binding.wrappedValue = newValue }
            })
    }

    /// RTL-correct options panel shown under the top strip.
    private var optionsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(selection: deferred($modeRaw)) {
                Text("Mushaf").tag(DisplayMode.mushaf.rawValue)
                if layout != nil {
                    Text("Madani").tag(DisplayMode.page.rawValue)
                }
                Text("Ayah by ayah").tag(DisplayMode.ayah.rawValue)
            } label: {
                Text("Reading mode")
            }
            .pickerStyle(.segmented)

            // Neither a translation nor a word gloss can be drawn on a
            // Madani page: it renders QCF page-font glyphs on a fixed
            // 15-row grid with nowhere to put them. These toggles used to
            // show there anyway and silently threw the reader into ayah
            // mode — a surprising way to lose your page. Offer them only
            // where they can actually take effect; the mode picker sits
            // directly above if the reader wants to move.
            if mode != .page {
                if translations != nil {
                    Toggle(isOn: deferred($showTranslation)) {
                        Text("Show translation")
                    }
                    .tint(NoorColor.accentPrimary)
                    // WHICH edition, right where it is switched on. Bound to
                    // the very key Settings writes, so the two can never
                    // disagree — and the app layer already watches it, swaps
                    // the store and downloads.
                    if showTranslation { translationEditions }
                }
                if layout != nil {
                    Toggle(isOn: deferred($wordByWord)) {
                        Text("Word by word")
                    }
                    .tint(NoorColor.accentPrimary)
                }
            }
            Toggle(isOn: deferred($wordMeanings)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Word meanings")
                    Text("Tap an underlined word to see what it means")
                        .font(.noorScaled(12))
                        .foregroundStyle(NoorColor.inkSecondary)
                }
            }
            .tint(NoorColor.accentPrimary)
            // The whole edition in one go, so every surah works offline
            // from the start (otherwise each is fetched on first opening).
            if wordMeanings {
                TafsirPackRow(edition: WordMeaningStore.edition, service: meaningPack)
                    .onChange(of: meaningPack.packState) { _, state in
                        guard state == .done else { return }
                        meaningStore.forgetFailures()
                        Task { for surah in visibleSurahs { await meaningStore.ensure(surah: surah) } }
                    }
            }
            Toggle(isOn: deferred($hifzMode)) {
                Text("Hifz mode (hide text)")
            }
            .tint(NoorColor.accentPrimary)
            // Madani print mode draws QCF page-font glyphs, which have no
            // character-level correspondence to the ayah text the rules are
            // annotated against, so the toggle is hidden there rather than
            // silently doing nothing.
            if mode != .page {
                Toggle(isOn: deferred($tajweedColors)) {
                    Text("Tajweed colours")
                }
                .tint(NoorColor.accentPrimary)
                if tajweedColors {
                    Button {
                        showTajweedLegend = true
                    } label: {
                        Label("Colour key", systemImage: "list.bullet.rectangle")
                            .font(.noorScaled(14, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(NoorColor.accentPrimary)
                    .frame(minHeight: 44)
                }
            }
            if let surah = viewModel.surah, let player {
                Button {
                    Task {
                        await downloader.download(
                            reciter: player.reciter, surah: surah.id, ayahCount: surah.ayahCount,
                            translation: player.translationVoice)
                    }
                } label: {
                    Group {
                        switch downloader.state {
                        case .downloading(let completed, let total):
                            Label("Downloading \(completed)/\(total)…", systemImage: "arrow.down.circle")
                        case .done:
                            Label("Audio downloaded", systemImage: "checkmark.circle")
                        default:
                            if SurahDownloader.isDownloaded(
                                reciter: player.reciter, surah: surah.id, ayahCount: surah.ayahCount,
                                translation: player.translationVoice) {
                                Label("Audio downloaded", systemImage: "checkmark.circle")
                            } else {
                                Label("Download surah audio", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                    .font(.noorScaled(14, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(NoorColor.accentPrimary)
            }

// The printed Madani page has fixed geometry — size buttons
            // only apply to the flow and ayah modes.
            if mode != .page {
                        HStack(spacing: 12) {
                Text("Quran text size")
                    .font(.noorScaled(14))
                    .foregroundStyle(NoorColor.inkSecondary)
                Spacer()
                Button {
                    quranFontSize = max(NoorMetrics.quranSizeRange.lowerBound, quranFontSize - 2)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.noorSystemScaled(22))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Smaller")
                Text(verbatim: "\(Int(quranFontSize))")
                    .font(.noorScaled(15, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 30)
                Button {
                    quranFontSize = min(NoorMetrics.quranSizeRange.upperBound, quranFontSize + 2)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.noorSystemScaled(22))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Larger")
            }
            .foregroundStyle(NoorColor.accentPrimary)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(NoorColor.bgElevated)
                .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
        )
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .environment(\.layoutDirection, appDirection)
        .environment(\.locale, locale)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

/// Loads one ayah's words off the layout DB and renders the wbw grid.
private struct WordByWordContainer: View {
    let layout: PageLayoutDatabase
    let surahId: Int
    let ayah: Int
    let fontSize: CGFloat
    var highlightPosition: Int?
    var onTapWord: ((PageWord) -> Void)?

    @State private var words: [PageWord] = []

    var body: some View {
        WordByWordView(words: words, fontSize: fontSize,
                       highlightPosition: highlightPosition, onTapWord: onTapWord)
            .task { words = (try? layout.words(surahId: surahId, ayah: ayah)) ?? [] }
    }
}

#Preview("Al-Fatiha — Mushaf light") {
    if let db = try? QuranDatabase() {
        NavigationStack { SurahReaderView(database: db, surahId: 1) }
    }
}

#Preview("Al-Baqarah — EN LTR (Arabic stays RTL)") {
    if let db = try? QuranDatabase() {
        NavigationStack { SurahReaderView(database: db, surahId: 2) }
            .environment(\.locale, Locale(identifier: "en"))
            .environment(\.layoutDirection, .leftToRight)
    }
}

#Preview("Al-Baqarah — Tahajjud dark, AR RTL") {
    if let db = try? QuranDatabase() {
        NavigationStack { SurahReaderView(database: db, surahId: 2) }
            .environment(\.locale, Locale(identifier: "ar"))
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
    }
}


/// Jump anywhere in the mushaf: type a page (1–604) or tap a juz.
struct GoToPageSheet: View {
    let currentPage: Int
    let pageForJuz: (Int) -> Int?
    let go: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var pageText = ""
    @FocusState private var focused: Bool

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private var typedPage: Int? {
        let western = pageText.map { ch -> Character in
            if let v = ch.wholeNumberValue, (0...9).contains(v) {
                return Character(String(v))
            }
            return ch
        }
        guard let page = Int(String(western)), (1...604).contains(page) else { return nil }
        return page
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    TextField(text: $pageText) {
                        Text(verbatim: isArabicUI ? "رقم الصفحة (١–٦٠٤)" : "Page number (1–604)")
                    }
                    .textFieldStyle(.plain)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .focused($focused)
                    .font(.noorScaled(22, weight: .semibold).monospacedDigit())
                    .multilineTextAlignment(.leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.bgElevated))
                    Button {
                        if let page = typedPage {
                            go(page)
                            dismiss()
                        }
                    } label: {
                        Text("Go")
                            .font(.noorScaled(16, weight: .semibold))
                            .foregroundStyle(NoorColor.bgPrimary)
                            .padding(.horizontal, 22)
                            .frame(height: 50)
                            .background(RoundedRectangle(cornerRadius: 12)
                                .fill(typedPage == nil ? NoorColor.inkSecondary.opacity(0.3)
                                                       : NoorColor.accentPrimary))
                    }
                    .buttonStyle(.plain)
                    .disabled(typedPage == nil)
                }
                Text("Or jump to a juz")
                    .font(.noorScaled(13, weight: .semibold))
                    .foregroundStyle(NoorColor.inkSecondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                    ForEach(1...30, id: \.self) { juz in
                        Button {
                            if let page = pageForJuz(juz) {
                                go(page)
                                dismiss()
                            }
                        } label: {
                            Text(verbatim: isArabicUI ? juz.arabicIndic : "\(juz)")
                                .font(.noorScaled(15, weight: .semibold).monospacedDigit())
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 10).fill(NoorColor.bgElevated))
                                .foregroundStyle(NoorColor.inkPrimary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
            }
            .padding(18)
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Go to page"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Which ayah's note editor is open.
struct NoteTarget: Identifiable, Hashable {
    let surahId: Int
    let ayah: Int
    var id: String { "\(surahId):\(ayah)" }
}
