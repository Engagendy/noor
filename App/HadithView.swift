import DesignSystem
import SwiftUI

/// Bundled hadith: An-Nawawi's Forty + Forty Hadith Qudsi (offline,
/// public-domain dataset — see LICENSES.md).
struct HadithItem: Identifiable, Decodable {
    let collection: String
    let collectionArabic: String
    let collectionEnglish: String
    let number: Int
    let arabic: String
    let english: String

    var id: String { "\(collection)-\(number)" }
}

enum HadithStore {
    static func load() -> [HadithItem] {
        guard let url = Bundle.main.url(forResource: "hadith", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([HadithItem].self, from: data)
        else { return [] }
        // The bundled file carries a literal "<br>" in some texts: a line
        // break in the source, shown raw on every screen and in shares.
        return items.map { item in
            guard item.arabic.contains("<") else { return item }
            return HadithItem(collection: item.collection, collectionArabic: item.collectionArabic,
                              collectionEnglish: item.collectionEnglish, number: item.number,
                              arabic: MatnEmphasis.display(item.arabic), english: item.english)
        }
    }

    /// Deterministic daily pick across both collections.
    static func daily(from items: [HadithItem], date: Date) -> HadithItem? {
        guard !items.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
        return items[(day &* 13) % items.count]
    }
}

/// Browsable list of the bundled hadith collections.
struct HadithListView: View {
    let items: [HadithItem]
    let isArabicUI: Bool
    var initial: HadithItem?
    @Environment(\.dismiss) private var dismiss
    @State private var selected: HadithItem?

    private var collections: [(key: String, title: String, items: [HadithItem])] {
        Dictionary(grouping: items, by: \.collection)
            .map { (key: $0.key,
                    title: isArabicUI ? $0.value[0].collectionArabic : $0.value[0].collectionEnglish,
                    items: $0.value.sorted { $0.number < $1.number }) }
            .sorted { $0.key > $1.key }  // nawawi before qudsi
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        HadithCollectionsView(isArabicUI: isArabicUI)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "books.vertical.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .frame(width: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hadith library")
                                    .font(.noorScaled(16, weight: .semibold))
                                    .foregroundStyle(NoorColor.inkPrimary)
                                Text(verbatim: "صحيح البخاري · صحيح مسلم")
                                    .font(NoorFont.caption)
                                    .foregroundStyle(NoorColor.inkSecondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(collections, id: \.key) { collection in
                    Section {
                        ForEach(collection.items) { hadith in
                            Button {
                                selected = hadith
                            } label: {
                                // Whole row is one Arabic block: the number
                                // badge sits on the right, text starts there.
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(verbatim: isArabicUI ? hadith.number.arabicIndic : "\(hadith.number)")
                                        .font(.noorScaled(13, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(NoorColor.accentGold)
                                        .frame(width: 30, alignment: .center)
                                    Text(verbatim: hadith.arabic)
                                        .font(.noorScaled(15))
                                        .foregroundStyle(NoorColor.inkPrimary)
                                        .lineLimit(2)
                                        .arabicBlock()
                                }
                                .arabicBlock()
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(verbatim: collection.title)
                            .font(.noorScaled(14, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Hadith"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $selected) { hadith in
                HadithDetailView(hadith: hadith, isArabicUI: isArabicUI,
                                 items: collections.first { $0.key == hadith.collection }?.items)
            }
            .onAppear {
                if let initial { selected = initial }
            }
        }
    }
}

/// Full hadith text (Arabic always; translation in English UI) + share.
/// Swipe moves through the collection when a list is provided.
struct HadithDetailView: View {
    let items: [HadithItem]
    let isArabicUI: Bool
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    init(hadith: HadithItem, isArabicUI: Bool, items: [HadithItem]? = nil) {
        let list = (items?.isEmpty == false) ? items! : [hadith]
        self.items = list
        self.isArabicUI = isArabicUI
        _index = State(initialValue: list.firstIndex { $0.id == hadith.id } ?? 0)
    }

    private var hadith: HadithItem { items[index] }

    private var reference: String {
        isArabicUI
            ? "\(hadith.collectionArabic) · الحديث \(hadith.number.arabicIndic)"
            : "\(hadith.collectionEnglish) · Hadith \(hadith.number)"
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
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
                                 ? "\(item.collectionArabic) · الحديث \(item.number.arabicIndic)"
                                 : "\(item.collectionEnglish) · Hadith \(item.number)")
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
                        collection: hadith.collection, number: String(hadith.number))
                    Button {
                        HadithBookmarks.shared.toggle(key)
                    } label: {
                        Image(systemName: HadithBookmarks.shared.isBookmarked(key)
                              ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(NoorColor.accentGold)
                    }
                    .accessibilityIdentifier("hadith.bookmark")
                    .accessibilityLabel("Bookmark")
                }
            }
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


#Preview("Hadith EN-LTR") {
    HadithListView(items: HadithStore.load(), isArabicUI: false)
        .environment(\.locale, Locale(identifier: "en"))
}

#Preview("Hadith detail EN-LTR") {
    if let first = HadithStore.load().first {
        HadithDetailView(hadith: first, isArabicUI: false)
            .environment(\.locale, Locale(identifier: "en"))
    }
}

#Preview("Hadith AR-RTL") {
    HadithListView(items: HadithStore.load(), isArabicUI: true)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar"))
}
