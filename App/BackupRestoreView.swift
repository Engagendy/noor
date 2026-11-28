import Athkar
import ContentDB
import DesignSystem
import Library
import Observation
import PrayerTimes
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// `.noorbackup` — declared in project.yml (UTExportedTypeDeclarations).
    static let noorBackup = UTType(exportedAs: "com.engagendy.noor.backup", conformingTo: .json)
}

/// The exported file's bytes, handed to `fileExporter`.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.noorBackup] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// State and actions of the screen. Nothing is written to a store until
/// `apply` runs, after the user chose Merge or Replace.
@Observable
@MainActor
final class BackupViewModel {
    enum Phase: Equatable {
        case idle
        case reading
        case summary(BackupFile)
        case failed(BackupError)
        case restored
    }

    private(set) var phase: Phase = .idle
    /// Set after a successful export, until the next action.
    private(set) var exported = false

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private var applier: BackupApplier {
        // A fresh log store every time: it reads the stored value, so it
        // can never be stale next to the one the Prayer tab holds.
        BackupApplier(library: LibraryStore.sharedInstance, prayerLog: PrayerLogStore(),
                      athkar: AthkarFavorites.shared, hadith: HadithBookmarks.shared,
                      hifz: HifzStore.sharedInstance())
    }

    func makeDocument() -> BackupDocument? {
        let file = applier.makeFile(appVersion: Self.appVersion)
        guard let data = try? file.encoded() else { return nil }
        return BackupDocument(data: data)
    }

    func exportFinished(_ success: Bool) {
        exported = success
        if success { phase = .idle }
    }

    /// Reads and validates OFF the main thread.
    func load(_ url: URL) {
        exported = false
        phase = .reading
        Task {
            let result: Result<BackupFile, BackupError> = await Task.detached(priority: .userInitiated) {
                let counts = (try? QuranDatabase().allSurahs().map(\.ayahCount)) ?? []
                do {
                    return .success(try BackupFile.read(url: url, ayahCounts: counts))
                } catch let error as BackupError {
                    return .failure(error)
                } catch {
                    return .failure(.notJSON)
                }
            }.value
            switch result {
            case .success(let file): phase = .summary(file)
            case .failure(let error): phase = .failed(error)
            }
        }
    }

    func importFailed() { phase = .failed(.malformed("open")) }

    func apply(_ file: BackupFile, mode: BackupMode) {
        applier.apply(file, mode: mode)
        phase = .restored
    }

    func cancel() { phase = .idle }
}

struct BackupRestoreView: View {
    @State private var model = BackupViewModel()
    @State private var document: BackupDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var confirmReplace = false
    @Environment(\.locale) private var locale

    var body: some View {
        Form {
            Section {
                Text("A backup is one file holding your own data. Save it anywhere, then open it in Noor on this device, a new one, or the other platform (iPhone and Android).")
                Text("Included: bookmarks with their notes, folders and highlights; the prayer log and make-up counts; where you stopped reading, listening and in the hadith books; your khatmah plan; favourite athkar and saved hadith.")
                Text("Also included: your memorization progress (hifz) and its review dates.")
                Text("Not included: your location or city, notification settings, kids mode and its PIN, and downloaded content.")
                Text("The file is not encrypted. Anyone who gets it can read your notes and prayer log, so keep it somewhere you trust. Noor never uploads it; it stays wherever you put it.")
            }
            .font(NoorFont.caption)
            .foregroundStyle(NoorColor.inkSecondary)

            Section {
                Button {
                    document = model.makeDocument()
                    showExporter = document != nil
                } label: {
                    Label("Save a backup file", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("backup.export")
                Button {
                    showImporter = true
                } label: {
                    Label("Restore from a backup file", systemImage: "square.and.arrow.down")
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("backup.import")
                .disabled(model.phase == .reading)
                if model.exported {
                    Label("Backup saved.", systemImage: "checkmark.circle")
                        .foregroundStyle(NoorColor.accentPrimary)
                }
            }

            switch model.phase {
            case .idle:
                EmptyView()
            case .reading:
                Section { ProgressView() }
            case .summary(let file):
                summarySection(file)
            case .failed(let error):
                Section {
                    Label(Self.message(for: error), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            case .restored:
                Section {
                    Label("Restore complete", systemImage: "checkmark.circle")
                        .foregroundStyle(NoorColor.accentPrimary)
                    Text("Your backup has been applied.")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Backup & restore"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileExporter(
            isPresented: $showExporter, document: document, contentType: .noorBackup,
            defaultFilename: BackupFile.fileName(for: Date())
        ) { result in
            if case .success = result { model.exportFinished(true) } else { model.exportFinished(false) }
            document = nil
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.noorBackup, .json]) { result in
            switch result {
            case .success(let url): model.load(url)
            case .failure: model.importFailed()
            }
        }
    }

    // MARK: Summary

    @ViewBuilder
    private func summarySection(_ file: BackupFile) -> some View {
        let summary = BackupSummary(file)
        Section {
            if let date = summary.createdAt {
                row("Created") { Text(date, format: .dateTime.year().month().day()) }
            }
            switch summary.platform {
            case "ios": row("Made in") { Text("Noor for iPhone, iPad and Mac") }
            case "android": row("Made in") { Text("Noor for Android") }
            default: EmptyView()
            }
            if summary.bookmarks > 0 { count("Bookmarks", summary.bookmarks) }
            if summary.notes > 0 { count("Notes", summary.notes) }
            if summary.highlights > 0 { count("Highlights", summary.highlights) }
            if summary.folders > 0 { count("Folders", summary.folders) }
            if summary.loggedDays > 0 { count("Logged prayer days", summary.loggedDays) }
            if summary.qadaOwed > 0 { count("Prayers owed (qada)", summary.qadaOwed) }
            if summary.athkarFavorites > 0 { count("Favourite athkar", summary.athkarFavorites) }
            if summary.hadithBookmarks > 0 { count("Saved hadith", summary.hadithBookmarks) }
            if summary.hifzAyat > 0 { count("Memorized ayat", summary.hifzAyat) }
            if summary.hasResume { Text("Reading, listening and hadith positions") }
            if summary.hasKhatmah { Text("Khatmah plan") }
            if summary.skipped > 0 {
                Text("\(summary.skipped) entries could not be used and were skipped.")
                    .foregroundStyle(.orange)
            }
            if summary.isEmpty {
                Text("This file has nothing that can be restored.")
            }
        } header: {
            Text("What is in this file")
        }

        if !summary.isEmpty {
            Section {
                Button {
                    model.apply(file, mode: .merge)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Merge").foregroundStyle(NoorColor.accentPrimary)
                        Text("Keeps what is on this device and adds what is missing. Nothing is removed.")
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                Button(role: .destructive) {
                    confirmReplace = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replace")
                        Text("The data in this file overwrites the matching data on this device. Anything the file does not contain is left alone.")
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                .confirmationDialog("Replace data on this device?", isPresented: $confirmReplace,
                                    titleVisibility: .visible) {
                    Button("Replace", role: .destructive) { model.apply(file, mode: .replace) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The data in this file overwrites the matching data on this device. Anything the file does not contain is left alone.")
                }
            }
        }
        Section {
            Button("Cancel") { model.cancel() }
                .frame(minHeight: 44, alignment: .leading)
        }
    }

    private func row<Value: View>(_ title: LocalizedStringKey,
                                  @ViewBuilder value: () -> Value) -> some View {
        LabeledContent { value().foregroundStyle(NoorColor.inkSecondary) } label: { Text(title) }
    }

    private func count(_ title: LocalizedStringKey, _ value: Int) -> some View {
        LabeledContent {
            Text(value, format: .number).foregroundStyle(NoorColor.inkSecondary)
        } label: {
            Text(title)
        }
    }

    static func message(for error: BackupError) -> LocalizedStringKey {
        switch error {
        case .tooLarge: "This file is too large to be a Noor backup (the limit is 10 MB)."
        case .notJSON: "The file could not be read. It is not valid backup data."
        case .wrongFormat: "This is not a Noor backup file."
        case .unsupportedVersion: "This backup was made by a newer version of Noor. Update the app, then try again."
        case .malformed(let part):
            part == "open" ? "The file could not be opened."
                           : "The backup file is damaged, so nothing was restored."
        }
    }
}

#Preview("Backup — EN LTR") {
    NavigationStack { BackupRestoreView() }
}

#Preview("Backup — AR RTL") {
    NavigationStack { BackupRestoreView() }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}
