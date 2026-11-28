import ContentDB
import DesignSystem
import SwiftUI

/// The major collections: download rows → books → hadiths → detail.
struct HadithCollectionsView: View {
    let isArabicUI: Bool
    // The SHARED library: a pack downloaded through a private instance
    // stayed invisible to the tab's global search, which then told the user
    // to download books they already had.
    @State private var library = HadithLibrary.shared
    @Environment(\.locale) private var locale

    var body: some View {
        List {
            Section {
                ForEach(HadithCollectionID.allCases) { collection in
                    collectionRow(collection)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Hadith library"))
        .task { library.refreshStates() }
    }

    @ViewBuilder
    private func collectionRow(_ collection: HadithCollectionID) -> some View {
        let state = library.states[collection] ?? .notDownloaded
        if state == .ready {
            NavigationLink {
                HadithBooksView(collection: collection, library: library, isArabicUI: isArabicUI)
            } label: {
                rowContent(collection, state: state)
            }
        } else {
            rowContent(collection, state: state)
        }
    }

    private func rowContent(_ collection: HadithCollectionID,
                            state: HadithLibrary.PackState) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 19))
                .foregroundStyle(NoorColor.accentGold)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: isArabicUI ? collection.arabicName : collection.englishName)
                    .font(.noorScaled(16, weight: .semibold))
                    .foregroundStyle(NoorColor.inkPrimary)
                if state != .ready {
                    Text(verbatim: collection.sizeLabel)
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
            }
            Spacer()
            switch state {
            case .ready:
                EmptyView()
            case .downloading:
                ProgressView().controlSize(.small)
            case .notDownloaded, .failed:
                Button {
                    Task { await library.download(collection) }
                } label: {
                    Image(systemName: state == .failed ? "arrow.clockwise.circle" : "arrow.down.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Download")
            }
        }
        .padding(.vertical, 6)
    }
}

/// The books (كتب) of one collection.
struct HadithBooksView: View {
    let collection: HadithCollectionID
    let library: HadithLibrary
    let isArabicUI: Bool
    @State private var books: [HadithBook] = []
    @State private var searchText = ""

    private var filtered: [HadithBook] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return books }
        // Diacritic-insensitive, like every other search in the app: the
        // titles are voweled and nobody types the marks.
        return books.filter {
            ArabicSearch.contains(query, in: $0.arabicTitle)
                || ArabicSearch.contains(query, in: $0.englishTitle)
        }
    }

    var body: some View {
        List(filtered) { book in
            NavigationLink {
                HadithBookView(book: book, collection: collection, isArabicUI: isArabicUI)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: isArabicUI ? book.index.arabicIndic : "\(book.index)")
                        .font(.noorScaled(13, weight: .bold).monospacedDigit())
                        .foregroundStyle(NoorColor.accentGold)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: isArabicUI ? book.arabicTitle : book.englishTitle)
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                            .multilineTextAlignment(.leading)
                        Text(verbatim: isArabicUI
                             ? "\(book.count.arabicIndic) حديثًا"
                             : "\(book.count) hadiths")
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .searchable(text: $searchText, prompt: Text(verbatim: isArabicUI ? "ابحث في الكتب" : "Search books"))
        .navigationTitle(Text(verbatim: isArabicUI ? collection.arabicName : collection.englishName))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .overlay {
            if books.isEmpty { ProgressView() }
        }
        .task {
            books = await library.books(for: collection)
        }
    }
}

/// The hadiths of one book, searchable within.
struct HadithBookView: View {
    let book: HadithBook
    let collection: HadithCollectionID
    let isArabicUI: Bool
    @State private var hadithList: [LibraryHadith] = []
    @State private var searchText = ""
    @State private var selected: LibraryHadith?
    /// The saved place, when it is in THIS book and still resolves.
    @State private var resumeOffer: LibraryHadith?
    @Environment(\.locale) private var locale

    private var filtered: [LibraryHadith] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return hadithList }
        let folded = ArabicSearch.fold(query)
        return hadithList.filter {
            ArabicSearch.contains(query, in: $0.arabic)
                || ArabicSearch.contains(query, in: $0.english)
                || $0.number == folded  // ٤٢ typed in Arabic digits too
        }
    }

    var body: some View {
        List(filtered) { hadith in
            Button {
                selected = hadith
            } label: {
                // One Arabic block per row: number badge on the right,
                // hadith text starting from the right edge.
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: isArabicUI
                         ? (Int(hadith.number).map(\.arabicIndic) ?? hadith.number)
                         : hadith.number)
                        .font(.noorScaled(12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(NoorColor.accentGold)
                        .frame(minWidth: 30, alignment: .center)
                    Text(verbatim: hadith.arabic)
                        .font(.noorScaled(15))
                        .foregroundStyle(NoorColor.inkPrimary)
                        .lineLimit(3)
                        .arabicBlock()
                }
                .arabicBlock()
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .searchable(text: $searchText, prompt: Text(verbatim: isArabicUI ? "ابحث في الأحاديث" : "Search hadiths"))
        .navigationTitle(Text(verbatim: isArabicUI ? book.arabicTitle : book.englishTitle))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: selected?.id) { _, id in
            // Opening a hadith from the list is its own choice of place.
            if id != nil { resumeOffer = nil }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let target = resumeOffer {
                ResumeBanner(
                    title: Text("Continue from where you stopped"),
                    detail: isArabicUI
                        ? "الحديث \(Int(target.number).map(\.arabicIndic) ?? target.number)"
                        : "Hadith \(target.number)",
                    onContinue: {
                        resumeOffer = nil
                        selected = target
                    },
                    onDismiss: { resumeOffer = nil })
            }
        }
        .task {
            hadithList = await HadithLibrary.shared.hadiths(
                collection: collection, book: book.index)
            if let saved = HadithResume.load(), saved.collection == collection.rawValue,
               saved.book == book.index {
                resumeOffer = hadithList.first { $0.number == saved.number }
            }
        }
        .sheet(item: $selected) { hadith in
            LibraryHadithDetail(hadiths: hadithList, initialId: hadith.id,
                                collection: collection,
                                bookTitle: isArabicUI ? book.arabicTitle : book.englishTitle,
                                isArabicUI: isArabicUI)
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
    }
}

/// Full text + translation + share; swipe for the previous/next hadith.
struct LibraryHadithDetail: View {
    let hadiths: [LibraryHadith]
    let collection: HadithCollectionID
    let bookTitle: String
    let isArabicUI: Bool
    /// False for the Today "daily hadith" sheet: a card the app picked is
    /// not a place the user was reading.
    let recordsResume: Bool
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    init(hadiths: [LibraryHadith], initialId: String, collection: HadithCollectionID,
         bookTitle: String, isArabicUI: Bool, recordsResume: Bool = true) {
        self.recordsResume = recordsResume
        self.hadiths = hadiths
        self.collection = collection
        self.bookTitle = bookTitle
        self.isArabicUI = isArabicUI
        _index = State(initialValue: hadiths.firstIndex { $0.id == initialId } ?? 0)
    }

    private var hadith: LibraryHadith { hadiths[index] }

    /// The hadith on screen is where the user is reading (`resume.hadith`).
    private func recordResume() {
        guard recordsResume, hadiths.indices.contains(index) else { return }
        HadithResume.save(collection: collection, book: hadith.book, number: hadith.number)
    }

    private var reference: String {
        isArabicUI
            ? "\(collection.arabicName) · \(hadith.number)"
            : "\(collection.englishName) · \(hadith.number)"
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(hadiths.enumerated()), id: \.offset) { i, item in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            // The hadith's own words in bold, the chain
                            // and source line regular (see MatnEmphasis).
                            MatnText(item.arabic, size: 18)
                                .foregroundStyle(NoorColor.inkPrimary)
                                .lineSpacing(10)
                                .arabicBlock()
                            if !isArabicUI && !item.english.isEmpty {
                                Rectangle()
                                    .fill(NoorColor.accentGold.opacity(0.3))
                                    .frame(height: 0.7)
                                Text(verbatim: item.english)
                                    .font(.noorScaled(15.5))
                                    .foregroundStyle(NoorColor.inkPrimary.opacity(0.9))
                                    .lineSpacing(7)
                            }
                            Text(verbatim: isArabicUI
                                 ? "\(collection.arabicName) · \(item.number) · \(bookTitle)"
                                 : "\(collection.englishName) · \(item.number) · \(bookTitle)")
                                .font(.noorScaled(13, weight: .semibold))
                                .foregroundStyle(NoorColor.accentGold)
                        }
                        .padding(20)
                    }
                    .tag(i)
                }
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Hadith"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        sharing = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
                }
                ToolbarItem(placement: .primaryAction) {
                    let key = HadithBookmarks.key(
                        collection: collection.rawValue, number: hadith.number)
                    Button {
                        HadithBookmarks.shared.toggle(key)
                    } label: {
                        Image(systemName: HadithBookmarks.shared.isBookmarked(key)
                              ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(NoorColor.accentGold)
                    }
                    .accessibilityLabel("Bookmark")
                }
            }
            .onAppear { recordResume() }
            .onChange(of: index) { _, _ in recordResume() }
            .sheet(isPresented: $sharing) {
                NoorShareSheet(
                    arabicText: hadith.arabic,
                    translation: isArabicUI ? nil : (hadith.english.isEmpty ? nil : hadith.english),
                    reference: reference,
                    attribution: "نور Noor",
                    useQuranFont: false)
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

#Preview("Hadith library EN-LTR") {
    NavigationStack { HadithCollectionsView(isArabicUI: false) }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}
