import DesignSystem
import Foundation
import Network
import Observation
import SwiftUI

/// "Download all surahs" for one reciter — makes a recitation fully offline
/// in one tap (above all the Warsh reader, whose files live on one host).
///
/// Built on the same primitives as `SurahDownloader` (its file list and
/// `AudioCache.ensureLocal(persistent: true)`), walking surahs 1…114 in
/// order. There is no bookkeeping beyond what is on disk: a surah whose
/// files are all in permanent storage is skipped, so tapping again after a
/// stop, a failure or a relaunch simply continues from the first gap.
///
/// Shared and app-lived, so the job keeps going while the user moves around
/// the app. One reciter at a time — EveryAyah is a charity service.
@Observable
@MainActor
public final class QuranDownloadManager {
    public static let shared = QuranDownloadManager()

    public enum Phase: Equatable {
        case idle
        /// Working on this surah (1-based).
        case running(surah: Int)
        case finished
        /// A file could not be fetched from any host after retries.
        case failed(surah: Int)
    }

    public static let surahCount = 114
    /// Typical length of a complete murattal recitation, used only for the
    /// size estimate shown before starting.
    nonisolated static let typicalTotalSeconds = 6.5 * 3600

    public private(set) var phase: Phase = .idle
    /// The reciter the current (or last) job belongs to.
    public private(set) var reciter: Reciter?
    /// Bytes of this reciter's audio in permanent storage, kept current while running.
    public private(set) var downloadedBytes: Int64 = 0
    /// Stop was tapped; the files already in flight are finishing.
    public private(set) var isStopping = false
    /// The current network is expensive (cellular or a hotspot).
    public private(set) var isOnMobileData = false
    /// Bumped whenever files land or are deleted, so views re-read the disk.
    public private(set) var revision = 0

    private var task: Task<Void, Never>?
    private var stopRequested = false
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let expensive = path.status == .satisfied && path.isExpensive
            Task { @MainActor in QuranDownloadManager.shared.isOnMobileData = expensive }
        }
        monitor.start(queue: DispatchQueue(label: "noor.quran-download.path"))
    }

    public var isRunning: Bool { task != nil }

    public func isRunning(for reciter: Reciter) -> Bool {
        isRunning && self.reciter == reciter
    }

    // MARK: - Estimates and disk state (nonisolated: safe off-main)

    /// Bitrate in kbps from the EveryAyah folder name ("…_128kbps").
    nonisolated static func bitrate(folder: String) -> Int? {
        guard let range = folder.range(of: #"(\d+)kbps"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        return Int(folder[range].prefix { $0.isNumber })
    }

    /// Approximate size of the whole Quran for this reciter: bitrate ×
    /// ~6.5 hours, rounded to 10 MB. An estimate only — real totals vary
    /// with the reciter's pace.
    nonisolated public static func estimatedBytes(for reciter: Reciter) -> Int64 {
        let kbps = Double(bitrate(folder: reciter.folder) ?? 64)
        let bytes = kbps * 1000 / 8 * typicalTotalSeconds
        return Int64((bytes / 10_000_000).rounded()) * 10_000_000
    }

    /// Ayahs of the surah not yet in permanent storage.
    nonisolated static func missingAyahs(reciter: Reciter, surah: Int) -> [Int] {
        let count = AudioSources.ayahCounts[surah - 1]
        return (1...count).filter {
            !FileManager.default.fileExists(
                atPath: AudioCache.downloadedURL(reciter: reciter, surah: surah, ayah: $0).path)
        }
    }

    /// Surahs fully in permanent storage (one stat per ayah — call off-main).
    nonisolated public static func downloadedSurahCount(reciter: Reciter) -> Int {
        (1...surahCount).filter { missingAyahs(reciter: reciter, surah: $0).isEmpty }.count
    }

    /// The reciter's folders: permanent downloads, then the playback cache.
    nonisolated public static func folders(reciter: Reciter) -> [URL] {
        [AudioCache.downloadsDirectory.appendingPathComponent(reciter.cacheFolder, isDirectory: true),
         AudioCache.directory.appendingPathComponent(reciter.cacheFolder, isDirectory: true)]
    }

    nonisolated static func size(of directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// Everything on disk for this reciter, downloaded and cached (off-main).
    nonisolated public static func diskBytes(reciter: Reciter) -> Int64 {
        folders(reciter: reciter).reduce(0) { $0 + size(of: $1) }
    }

    // MARK: - Control

    /// Starts (or resumes) the whole-Quran download. No-op while any job runs.
    public func start(reciter: Reciter) {
        guard task == nil else { return }
        self.reciter = reciter
        stopRequested = false
        isStopping = false
        phase = .running(surah: 1)
        task = Task { await self.run(reciter) }
    }

    /// Stops after the files currently in flight finish.
    public func stop() {
        guard task != nil else { return }
        stopRequested = true
        isStopping = true
    }

    /// Removes every downloaded and cached file of this reciter, stopping its
    /// download first.
    public func delete(reciter: Reciter) async {
        if self.reciter == reciter {
            if let task {
                stop()
                await task.value
            }
            phase = .idle
            downloadedBytes = 0
        }
        await Task.detached {
            for folder in Self.folders(reciter: reciter) {
                try? FileManager.default.removeItem(at: folder)
            }
        }.value
        revision += 1
    }

    private func run(_ reciter: Reciter) async {
        downloadedBytes = await Task.detached {
            Self.size(of: Self.folders(reciter: reciter)[0])
        }.value
        var failedSurah: Int?
        surahs: for surah in 1...Self.surahCount {
            if stopRequested { break }
            let missing = await Task.detached {
                Self.missingAyahs(reciter: reciter, surah: surah)
            }.value
            guard !missing.isEmpty else { continue }
            phase = .running(surah: surah)
            // Three files at a time, like SurahDownloader; Stop is honoured
            // between batches, i.e. once the files in flight have landed.
            for start in stride(from: 0, to: missing.count, by: 3) {
                if stopRequested { break surahs }
                let batch = missing[start..<min(start + 3, missing.count)]
                let sizes = await withTaskGroup(of: Int64?.self) { group in
                    for ayah in batch {
                        group.addTask { await Self.fetch(reciter: reciter, surah: surah, ayah: ayah) }
                    }
                    var results: [Int64?] = []
                    for await size in group { results.append(size) }
                    return results
                }
                downloadedBytes += sizes.compactMap { $0 }.reduce(0, +)
                if sizes.contains(where: { $0 == nil }) {
                    failedSurah = surah
                    break surahs
                }
            }
            revision += 1
        }
        if let failedSurah {
            phase = .failed(surah: failedSurah)
        } else {
            phase = stopRequested ? .idle : .finished
        }
        task = nil
        stopRequested = false
        isStopping = false
        revision += 1
    }

    /// One ayah into permanent storage, retried twice with a pause (a
    /// suspended app or a brief drop fails a request without the host being
    /// down). Returns the file size, nil when no host delivered it.
    nonisolated private static func fetch(reciter: Reciter, surah: Int, ayah: Int) async -> Int64? {
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(3 * attempt)) }
            if let url = await AudioCache.ensureLocal(
                reciter: reciter, surah: surah, ayah: ayah, persistent: true) {
                return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return nil
    }
}

/// The "Download all surahs" row for one reciter: estimate, confirmation,
/// live progress with Stop, and resume. Used by the reciter picker and the
/// Storage screen.
public struct WholeQuranDownloadRow: View {
    let reciter: Reciter
    let isArabicUI: Bool
    @State private var manager = QuranDownloadManager.shared
    /// Surahs already fully on disk; nil until counted.
    @State private var onDisk: Int?
    @State private var confirming = false

    public init(reciter: Reciter, isArabicUI: Bool) {
        self.reciter = reciter
        self.isArabicUI = isArabicUI
    }

    private var total: Int { QuranDownloadManager.surahCount }
    private var isMine: Bool { manager.reciter == reciter }
    private var runningMine: Bool { manager.isRunning(for: reciter) }
    private var busyElsewhere: Bool { manager.isRunning && !isMine }
    private var complete: Bool { !runningMine && onDisk == total }
    private var name: String { reciter.displayName(arabicUI: isArabicUI) }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var estimate: String { Self.size(QuranDownloadManager.estimatedBytes(for: reciter)) }

    public var body: some View {
        HStack(spacing: 12) {
            Button {
                confirming = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: complete ? "checkmark.circle" : "arrow.down.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(busyElsewhere ? NoorColor.inkSecondary : NoorColor.accentPrimary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(complete ? "All surahs downloaded" : "Download all surahs")
                            .font(.noorScaled(15, weight: .semibold))
                            .foregroundStyle(NoorColor.inkPrimary)
                        subtitle
                            .font(.noorScaled(12))
                            .foregroundStyle(NoorColor.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if runningMine, case .running(let surah) = manager.phase {
                            ProgressView(value: Double(surah - 1), total: Double(total))
                                .tint(NoorColor.accentPrimary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(runningMine || busyElsewhere || complete)
            if runningMine {
                Button {
                    manager.stop()
                } label: {
                    Image(systemName: "stop.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(manager.isStopping ? NoorColor.inkSecondary : NoorColor.accentPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(manager.isStopping)
                .accessibilityLabel(Text("Stop download"))
            }
        }
        .task(id: "\(reciter.rawValue)-\(manager.revision)") {
            let reciter = reciter
            onDisk = await Task.detached {
                QuranDownloadManager.downloadedSurahCount(reciter: reciter)
            }.value
        }
        .alert(Text("Download all surahs?"), isPresented: $confirming) {
            Button("Download") { manager.start(reciter: reciter) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if manager.isOnMobileData {
                Text("All \(total) surahs recited by \(name), about \(estimate). The size is an estimate. Surahs already on this device are skipped, and you can stop at any time.")
                    + Text(verbatim: "\n\n")
                    + Text("You are on mobile data. Connect to Wi-Fi to avoid using your data plan.")
            } else {
                Text("All \(total) surahs recited by \(name), about \(estimate). The size is an estimate. Surahs already on this device are skipped, and you can stop at any time.")
            }
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if runningMine, case .running(let surah) = manager.phase {
            if manager.isStopping {
                Text("Stopping after the current file…")
            } else {
                Text("Surah \(surah) of \(total)") + Text(verbatim: " · ")
                    + Text("\(Self.size(manager.downloadedBytes)) downloaded")
            }
        } else if busyElsewhere, let other = manager.reciter {
            Text("Another reciter is downloading: \(other.displayName(arabicUI: isArabicUI))")
        } else if complete {
            Text("Available offline")
        } else if isMine, case .failed(let surah) = manager.phase {
            Text("Stopped at surah \(surah): the audio server could not be reached. Tap to resume.")
        } else if let onDisk, onDisk > 0 {
            Text("\(onDisk) of \(total) surahs on this device") + Text(verbatim: " · ")
                + Text("About \(estimate) in total (approximate)")
        } else {
            Text("About \(estimate) in total (approximate)")
        }
    }
}

#if DEBUG
#Preview("Whole-Quran row — EN LTR") {
    List { WholeQuranDownloadRow(reciter: .dosaryWarsh, isArabicUI: false) }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("Whole-Quran row — AR RTL") {
    List { WholeQuranDownloadRow(reciter: .dosaryWarsh, isArabicUI: true) }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}
#endif
