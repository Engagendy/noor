import DesignSystem
import QuranAudio
import SwiftUI

/// What Noor keeps on disk, per category, with one-tap cleanup. Content
/// re-downloads automatically when needed again.
struct StorageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var items: [Item] = []
    /// Reciters with audio on disk (downloaded or cached), largest first.
    @State private var reciterSizes: [(reciter: Reciter, bytes: Int64)] = []
    /// Target of the whole-Quran download row; starts on the player's reciter.
    @State private var downloadReciter = Reciter(
        rawValue: UserDefaults.standard.string(forKey: "audio.reciter") ?? "") ?? .alafasy
    @State private var downloads = QuranDownloadManager.shared

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    struct Item: Identifiable {
        let title: LocalizedStringKey
        let subtitle: LocalizedStringKey
        let bytes: Int64
        let urls: [URL]
        var id: String { urls.first?.lastPathComponent ?? "\(bytes)" }
    }

    private static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    private static func scan() -> [Item] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let candidates: [(LocalizedStringKey, LocalizedStringKey, [URL])] = [
            ("Mushaf page fonts", "Madani print typefaces", [support.appendingPathComponent("pagefonts")]),
            // Both locations: streamed ayahs are cached, explicitly downloaded
            // surahs live in Application Support so iOS cannot purge them.
            ("Recitations", "Downloaded ayah audio",
             [caches.appendingPathComponent("recitations"),
              support.appendingPathComponent("recitations")]),
            ("Follow-along audio", "Word-tracking surah files",
             [caches.appendingPathComponent("timings"),
              support.appendingPathComponent("timings")]),
            ("Tafsir packs", "Offline tafsir texts", [support.appendingPathComponent("tafsir")]),
            ("Hadith packs", "Sahih al-Bukhari and Muslim", [support.appendingPathComponent("hadith")]),
            ("Athkar audio", "Hisn al-Muslim recordings", [support.appendingPathComponent("athkar-audio")]),
        ]
        return candidates.map { title, subtitle, urls in
            Item(title: title, subtitle: subtitle,
                 bytes: urls.reduce(0) { $0 + directorySize($1) }, urls: urls)
        }
    }

    /// Disk IO — off-main.
    private static func scanReciters() async -> [(reciter: Reciter, bytes: Int64)] {
        await Task.detached {
            Reciter.allCases
                .map { (reciter: $0, bytes: QuranDownloadManager.diskBytes(reciter: $0)) }
                .filter { $0.bytes > 0 }
                .sorted { $0.bytes > $1.bytes }
        }.value
    }

    var body: some View {
        List {
            Section {
                Picker(selection: $downloadReciter) {
                    ForEach(Reciter.allCases) { reciter in
                        Text(verbatim: reciter.displayName(arabicUI: isArabicUI)).tag(reciter)
                    }
                } label: {
                    Text("Reciter")
                        .foregroundStyle(NoorColor.inkPrimary)
                }
                .pickerStyle(.menu)
                .tint(NoorColor.accentPrimary)
                WholeQuranDownloadRow(reciter: downloadReciter, isArabicUI: isArabicUI)
            } header: {
                Text("Offline recitation")
            }
            if !reciterSizes.isEmpty {
                Section {
                    ForEach(reciterSizes, id: \.reciter) { entry in
                        reciterRow(entry.reciter, bytes: entry.bytes)
                    }
                } header: {
                    Text("Recitations by reciter")
                }
            }
            Section {
                ForEach(items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .foregroundStyle(NoorColor.inkPrimary)
                            Text(item.subtitle)
                                .font(NoorFont.caption)
                                .foregroundStyle(NoorColor.inkSecondary)
                        }
                        Spacer()
                        Text(verbatim: ByteCountFormatter.string(
                            fromByteCount: item.bytes, countStyle: .file))
                            .font(.noorScaled(14).monospacedDigit())
                            .foregroundStyle(NoorColor.inkSecondary)
                        if item.bytes > 0 {
                            Button {
                                // Never delete files under a running download.
                                if item.urls.contains(where: { $0.lastPathComponent == "recitations" }) {
                                    downloads.stop()
                                }
                                for url in item.urls {
                                    try? FileManager.default.removeItem(at: url)
                                }
                                items = Self.scan()
                                Task { reciterSizes = await Self.scanReciters() }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.red.opacity(0.8))
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete")
                        }
                    }
                }
            } footer: {
                Text("Deleting only removes downloaded copies — everything re-downloads when you use it again. The Quran text itself is part of the app and cannot be removed.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Storage"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { items = Self.scan() }
        // Re-measure as a whole-Quran download lands surahs or files are deleted.
        .task(id: downloads.revision) {
            reciterSizes = await Self.scanReciters()
            if downloads.revision > 0 { items = Self.scan() }
        }
    }

    private func reciterRow(_ reciter: Reciter, bytes: Int64) -> some View {
        HStack {
            Text(verbatim: reciter.displayName(arabicUI: isArabicUI))
                .foregroundStyle(NoorColor.inkPrimary)
            Spacer()
            Text(verbatim: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .font(.noorScaled(14).monospacedDigit())
                .foregroundStyle(NoorColor.inkSecondary)
            Button {
                Task { await downloads.delete(reciter: reciter) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 15))
                    .foregroundStyle(.red.opacity(0.8))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Delete"))
            .accessibilityValue(Text(verbatim: reciter.displayName(arabicUI: isArabicUI)))
        }
    }
}

#if DEBUG
#Preview("Storage — AR RTL") {
    NavigationStack { StorageView() }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}
#endif
