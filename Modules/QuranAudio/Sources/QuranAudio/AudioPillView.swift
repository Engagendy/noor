import DesignSystem
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Compact floating player pill (design 1c): reciter, ayah reference,
/// previous/play/next, stop. Shown over the reader while audio plays.
public struct AudioPillView: View {
    @Bindable var player: QuranAudioPlayer
    @Environment(\.locale) private var locale
    @State private var showReciterPicker = false
    @State private var showModePicker = false

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    /// A Warsh recitation is shown with a badge while it plays (not during the
    /// translated reading, which has its own voice name).
    private var showsWarshBadge: Bool {
        !player.isPlayingTranslation && player.reciter.riwayah == .warsh
    }

    public init(player: QuranAudioPlayer) {
        self.player = player
    }

    private var modeIcon: String {
        switch player.mode {
        case .continuous: "repeat"
        case .repeatAyah: "repeat.1"
        case .pageOnly: "doc.text"
        case .memorize: "brain.head.profile"
        }
    }

    /// VoiceOver value of the playback-mode button.
    private var modeName: LocalizedStringKey {
        switch player.mode {
        case .continuous: "Continuous"
        case .repeatAyah: "Repeat ayah"
        case .pageOnly: "This page only"
        case .memorize: "Memorize a range"
        }
    }

    /// Mode name, plus "Repetition 2 of 3" while one is being counted.
    private var modeValue: Text {
        guard let progress = player.repeatProgress else { return Text(modeName) }
        return Text(modeName) + Text(verbatim: ", ")
            + Text("Repetition \(progress.current) of \(progress.total)")
    }

    public var body: some View {
        if let current = player.current {
            HStack(spacing: 12) {
                // Icon AND name open the reciter picker (system Menu follows
                // the process language, breaking RTL — custom sheet instead).
                // Icon + name open the reciter picker (a system Menu follows
                // the process language, breaking RTL — custom sheet instead).
                // The reference below is its OWN target: after scrolling away,
                // tapping it takes the reader back to the ayah being recited
                // (Android does the same, via the player's resync counter).
                Button { showReciterPicker = true } label: {
                    Image(systemName: "person.wave.2")
                        .font(.system(size: 15))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(NoorColor.accentPrimary.opacity(0.15)))
                        // 44 pt target around the 38 pt disc.
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlayingTranslation
                                    ? "Translation audio: \(player.translationVoice.displayName(arabicUI: isArabicUI))"
                                    : "Reciter: \(player.reciter.displayName)")

                VStack(alignment: .leading, spacing: 1) {
                    // During the translated reading the voice's name replaces
                    // the reciter's.
                    Button { showReciterPicker = true } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: player.isPlayingTranslation
                                 ? player.translationVoice.displayName(arabicUI: isArabicUI)
                                 : player.reciter.displayName(arabicUI: isArabicUI))
                                .font(.noorScaled(14, weight: .semibold))
                                .foregroundStyle(NoorColor.inkPrimary)
                                .lineLimit(1)
                            // The mushaf text follows Hafs; a Warsh recitation
                            // differs from it, so say so next to the name.
                            if showsWarshBadge {
                                Text("Warsh")
                                    .font(.noorScaled(10, weight: .semibold))
                                    .foregroundStyle(NoorColor.accentPrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(NoorColor.accentPrimary.opacity(0.15)))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showsWarshBadge
                                        ? Text(verbatim: player.reciter.displayName(arabicUI: isArabicUI) + ". ")
                                          + Text("The mushaf text shown follows Hafs; the recitation follows Warsh.")
                                        : Text(verbatim: player.isPlayingTranslation
                                               ? player.translationVoice.displayName(arabicUI: isArabicUI)
                                               : player.reciter.displayName(arabicUI: isArabicUI)))
                    Button { player.requestResync() } label: {
                        Text("\(player.surahTitle) · \(String(localized: "Ayah \(current.ayah)", locale: locale))")
                            .font(.noorScaled(11.5, weight: .medium))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .lineLimit(1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Go to the ayah being recited")
                }
                Spacer(minLength: 4)

                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 14))
                        .frame(width: 38, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Previous ayah")

                Button { player.togglePlayPause() } label: {
                    ZStack {
                        Circle().fill(NoorColor.accentPrimary)
                        // While the ayah is still downloading there is nothing
                        // to start, so a transport icon here would be a button
                        // that does nothing — show the wait instead. Android's
                        // pill has always done this.
                        if player.isBuffering && player.isPlaying {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(NoorColor.bgPrimary)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(NoorColor.bgPrimary)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(player.isBuffering && player.isPlaying ? "Loading recitation"
                                    : player.isPlaying ? "Pause" : "Play")
                .accessibilityValue(player.isPlaying ? Text("Playing") : Text("Paused"))

                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 14))
                        .frame(width: 38, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Next ayah")

                Button { showModePicker = true } label: {
                    HStack(spacing: 3) {
                        Image(systemName: modeIcon)
                            .font(.system(size: 14))
                        // "2/3" while a counted repetition runs, so the
                        // count is visible without opening the sheet.
                        if let progress = player.repeatProgress {
                            Text(verbatim: "\(progress.current)/\(progress.total)")
                                .font(.noorScaled(11, weight: .semibold).monospacedDigit())
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(player.mode == .continuous ? NoorColor.inkSecondary : NoorColor.accentPrimary)
                    .frame(minWidth: 38, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Playback mode")
                .accessibilityValue(modeValue)

                Button { player.stop() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Stop")
            }
            .buttonStyle(.plain)
            .foregroundStyle(NoorColor.inkSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(NoorColor.bgElevated)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            )
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            // The pill itself is forced LTR (control order), so derive the
            // sheets' direction from the UI language, not the inherited env.
            .sheet(isPresented: $showReciterPicker) {
                ReciterPickerSheet(
                    selection: Binding(
                        get: { player.reciter.rawValue },
                        set: { player.reciter = Reciter(rawValue: $0) ?? .alafasy }),
                    translationSelection: Binding(
                        get: { player.translationVoice.rawValue },
                        set: { player.translationVoice = TranslationVoice(rawValue: $0) ?? .none }),
                    isArabicUI: isArabicUI)
                    .environment(\.locale, locale)
                    .noorInterfaceDirection()
            }
            .sheet(isPresented: $showModePicker) {
                PlaybackModeSheet(player: player)
                    .environment(\.locale, locale)
                    .noorInterfaceDirection()
            }
        }
    }
}

/// RTL-correct reciter list (sheets don't inherit layoutDirection; the
/// presenter re-applies it).
public struct ReciterPickerSheet: View {
    @Binding var selection: String
    /// Raw `TranslationVoice`; nil hides the "Translation audio" section.
    private var translationSelection: Binding<String>?
    let isArabicUI: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    /// Drives the pushed "Translation audio" list (pinned row at the top).
    @State private var showTranslationPicker = false

    public init(selection: Binding<String>, translationSelection: Binding<String>? = nil,
                isArabicUI: Bool) {
        _selection = selection
        self.translationSelection = translationSelection
        self.isArabicUI = isArabicUI
    }

    private var query: String { searchText.trimmingCharacters(in: .whitespaces) }

    private func filtered(_ riwayah: Riwayah) -> [Reciter] {
        let all = Reciter.all(riwayah: riwayah)
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.arabicName.localizedCaseInsensitiveContains(query)
                || $0.englishName.localizedCaseInsensitiveContains(query)
        }
    }

    private var hafs: [Reciter] { filtered(.hafs) }
    private var warsh: [Reciter] { filtered(.warsh) }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(hafs) { reciter in reciterRow(reciter) }
                }
                if !warsh.isEmpty {
                    Section {
                        ForEach(warsh) { reciter in reciterRow(reciter) }
                    } header: {
                        Text("Warsh riwayah")
                    } footer: {
                        Text("The mushaf text shown follows Hafs; the recitation follows Warsh.")
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .safeAreaInset(edge: .top) {
                VStack(spacing: 0) {
                    // Pinned above the search field so the translated reading
                    // is the first thing seen — it used to sit under 43
                    // reciters and went undiscovered.
                    if let translationSelection {
                        translationEntryRow(translationSelection)
                    }
                    // Whole-Quran download for the selected reciter (shared
                    // job: it keeps running after the sheet closes).
                    if let current = Reciter(rawValue: selection) {
                        WholeQuranDownloadRow(reciter: current, isArabicUI: isArabicUI)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 11).fill(NoorColor.bgElevated))
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    }
                    searchField
                }
                .background(NoorColor.bgPrimary)
            }
            .navigationDestination(isPresented: $showTranslationPicker) {
                if let translationSelection {
                    translationPicker(translationSelection)
                }
            }
            .navigationTitle(Text("Reciter"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Reciter search box (custom placeholder: the system one ignores the
    /// RTL environment and anchors to the process language).
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(NoorColor.inkSecondary)
                .accessibilityHidden(true)
            TextField("", text: $searchText)
                .textFieldStyle(.plain)
                .font(.noorScaled(15))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if searchText.isEmpty {
                        Text("Search reciters")
                            .font(.noorScaled(15))
                            .foregroundStyle(NoorColor.inkSecondary.opacity(0.8))
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Search reciters")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(NoorColor.inkSecondary)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 11).fill(NoorColor.bgElevated))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

extension ReciterPickerSheet {
    private func reciterRow(_ reciter: Reciter) -> some View {
        Button {
            selection = reciter.rawValue
            dismiss()
        } label: {
            HStack(spacing: 12) {
                if !reciter.flag.isEmpty {
                    Text(verbatim: reciter.flag)
                        .font(.noorScaled(18))
                        .accessibilityHidden(true)
                }
                Text(verbatim: reciter.displayName(arabicUI: isArabicUI))
                    .font(.noorScaled(16, weight: selection == reciter.rawValue ? .semibold : .regular))
                    .foregroundStyle(NoorColor.inkPrimary)
                if reciter.qfTimingId != nil {
                    // Supports word-by-word follow-along.
                    Text(isArabicUI ? "تتبع الكلمات" : "word tracking")
                        .font(.noorScaled(10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(NoorColor.accentPrimary.opacity(0.12)))
                        .foregroundStyle(NoorColor.accentPrimary)
                }
                Spacer(minLength: 4)
                if selection == reciter.rawValue {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selection == reciter.rawValue ? .isSelected : [])
        .listRowBackground(Color.clear)
    }

    /// Pinned entry point: label + current value + chevron. Tinted with the
    /// accent token while a translation is on, secondary ink when off.
    private func translationEntryRow(_ selection: Binding<String>) -> some View {
        let voice = TranslationVoice(rawValue: selection.wrappedValue) ?? .none
        let tint = voice == .none ? NoorColor.inkSecondary : NoorColor.accentPrimary
        return Button {
            showTranslationPicker = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "character.bubble")
                    .font(.system(size: 15))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                Text("Translation audio")
                    .font(.noorScaled(16, weight: .semibold))
                    .foregroundStyle(NoorColor.inkPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                // Language only — the full "language · voice" pair is shown
                // in the pushed list and would truncate the label here.
                Text(verbatim: voice.shortName(arabicUI: isArabicUI))
                    .font(.noorScaled(14, weight: voice == .none ? .regular : .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                // chevron.forward mirrors automatically in RTL.
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NoorColor.inkSecondary.opacity(0.6))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 11)
            .fill(voice == .none ? NoorColor.bgElevated : NoorColor.accentPrimary.opacity(0.12)))
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Translation audio"))
        .accessibilityValue(Text(verbatim: voice.displayName(arabicUI: isArabicUI)))
        .accessibilityAddTraits(.isButton)
    }

    /// The six options, pushed from the pinned row (keeps the sheet's medium
    /// detent usable — six inline rows would swallow the reciter list).
    @ViewBuilder
    private func translationPicker(_ selection: Binding<String>) -> some View {
        List {
            Section {
                ForEach(TranslationVoice.allCases) { voice in
                    voiceRow(voice, selection: selection)
                }
            } footer: {
                Text("Reads each ayah in the chosen language right after the Arabic.")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Translation audio"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// Translated-reading option; "Off" first. Picking one pops back to the
    /// reciter list so the updated value is visible on the pinned row.
    private func voiceRow(_ voice: TranslationVoice, selection: Binding<String>) -> some View {
        let isOn = selection.wrappedValue == voice.rawValue
        return Button {
            selection.wrappedValue = voice.rawValue
            showTranslationPicker = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: voice == .none ? "speaker.slash" : "character.bubble")
                    .font(.system(size: 15))
                    .foregroundStyle(voice == .none ? NoorColor.inkSecondary : NoorColor.accentPrimary)
                    .frame(width: 24)
                Text(verbatim: voice.displayName(arabicUI: isArabicUI))
                    .font(.noorScaled(16, weight: isOn ? .semibold : .regular))
                    .foregroundStyle(NoorColor.inkPrimary)
                Spacer(minLength: 4)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                }
            }
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

#if DEBUG
#Preview("Reciter sheet — EN LTR") {
    ReciterPickerSheetPreviewHost(isArabicUI: false, voice: .none)
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("Reciter sheet — AR RTL") {
    ReciterPickerSheetPreviewHost(isArabicUI: true, voice: .english)
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}

/// Holds the two bindings so the preview can exercise selection.
private struct ReciterPickerSheetPreviewHost: View {
    let isArabicUI: Bool
    @State var reciter = Reciter.alafasy.rawValue
    @State var voice: String

    init(isArabicUI: Bool, voice: TranslationVoice) {
        self.isArabicUI = isArabicUI
        _voice = State(initialValue: voice.rawValue)
    }

    var body: some View {
        ReciterPickerSheet(selection: $reciter, translationSelection: $voice,
                           isArabicUI: isArabicUI)
    }
}
#endif

/// RTL-correct playback-mode picker.
struct PlaybackModeSheet: View {
    @Bindable var player: QuranAudioPlayer
    @Environment(\.dismiss) private var dismiss

    private let options: [(QuranAudioPlayer.PlaybackMode, LocalizedStringKey, String)] = [
        (.continuous, "Continuous", "arrow.forward"),
        (.repeatAyah, "Repeat ayah", "repeat.1"),
        (.pageOnly, "This page only", "doc.text"),
    ]
    @State private var showMemorize = false
    /// Local mirror so chip highlights update instantly on tap.
    @State private var selectedRate: Double = 1.0
    /// The custom sleep-timer row is open.
    @State private var showCustomSleep = false
    /// Last custom length, in minutes (shared key with Android).
    @AppStorage("audio.sleepCustom") private var customSleepMinutes = 45

    /// − ×3 + under "Repeat ayah". Touching it selects the mode and keeps
    /// the sheet open, so the count can be walked up or down in one visit.
    private var repeatCountRow: some View {
        let count = player.repeatCount
        let range = QuranAudioPlayer.repeatCountRange
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Times per ayah")
                    .font(.noorScaled(14))
                    .foregroundStyle(NoorColor.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // − value + reads the same in both directions, like the
                // transport controls.
                HStack(spacing: 6) {
                    repeatStepButton("minus", label: "Fewer repetitions", enabled: count != 0) {
                        setRepeatCount(count <= range.lowerBound ? 0 : count - 1)
                    }
                    Text(verbatim: count == 0 ? "∞" : "×\(count)")
                        .font(.noorScaled(17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(player.mode == .repeatAyah ? NoorColor.accentPrimary
                                                                    : NoorColor.inkPrimary)
                        .frame(minWidth: 46)
                        .accessibilityLabel(count == 0 ? Text("Until stopped") : Text(verbatim: "×\(count)"))
                    repeatStepButton("plus", label: "More repetitions", enabled: count < range.upperBound) {
                        setRepeatCount(count == 0 ? range.lowerBound : count + 1)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            Text("Each ayah plays this many times, then the next. ∞ repeats until you stop.")
                .font(.noorScaled(12))
                .foregroundStyle(NoorColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 38)
    }

    /// − 45 + Start: any length from 5 minutes to 3 hours, in 5-minute steps.
    private var customSleepRow: some View {
        let minutes = min(max(customSleepMinutes, 5), 180)
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                repeatStepButton("minus", label: "Less time", enabled: minutes > 5) {
                    customSleepMinutes = max(5, minutes - 5)
                }
                Text("\(minutes) minutes")
                    .font(.noorScaled(15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(NoorColor.inkPrimary)
                    .frame(minWidth: 96)
                repeatStepButton("plus", label: "More time", enabled: minutes < 180) {
                    customSleepMinutes = min(180, minutes + 5)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            Spacer(minLength: 4)
            Button {
                customSleepMinutes = minutes
                player.setSleepTimer(minutes: minutes)
                showCustomSleep = false
            } label: {
                Text("Start")
                    .font(.noorScaled(14, weight: .semibold))
                    .foregroundStyle(NoorColor.bgPrimary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 36)
                    .background(Capsule().fill(NoorColor.accentPrimary))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 22)
    }

    private func setRepeatCount(_ count: Int) {
        player.repeatCount = count
        player.mode = .repeatAyah
    }

    private func repeatStepButton(_ symbol: String, label: LocalizedStringKey, enabled: Bool,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(enabled ? NoorColor.accentPrimary : NoorColor.inkSecondary.opacity(0.4))
                .frame(width: 44, height: 44)
                .background(Circle().fill(NoorColor.bgElevated).padding(4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
              VStack(alignment: .leading, spacing: 14) {
                ForEach(options, id: \.0) { option in
                    Button {
                        player.mode = option.0
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.2)
                                .font(.system(size: 15))
                                .foregroundStyle(NoorColor.accentPrimary)
                                .frame(width: 26)
                            Text(option.1)
                                .font(.noorScaled(16, weight: player.mode == option.0 ? .semibold : .regular))
                                .foregroundStyle(NoorColor.inkPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if player.mode == option.0 {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(NoorColor.accentPrimary)
                            }
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(player.mode == option.0 ? .isSelected : [])
                    if option.0 == .repeatAyah { repeatCountRow }
                    Divider()
                }
                // Playback speed
                HStack(spacing: 8) {
                    Image(systemName: "speedometer")
                        .font(.system(size: 14))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .accessibilityLabel("Playback speed")
                    ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { speed in
                        let isOn = abs(selectedRate - speed) < 0.01
                        Button {
                            selectedRate = speed
                            player.rate = Float(speed)
                            player.persistRate()
                        } label: {
                            Text(verbatim: speed == 1.0 ? "1×" : String(format: "%g×", speed))
                                .font(.noorScaled(13, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(isOn ? NoorColor.accentPrimary : NoorColor.bgElevated))
                                .foregroundStyle(isOn ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                    Spacer()
                }
                // Sleep timer
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz")
                        .font(.system(size: 14))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .accessibilityLabel("Sleep timer")
                    ForEach([15, 30, 60], id: \.self) { minutes in
                        Button {
                            player.setSleepTimer(minutes: minutes)
                        } label: {
                            Text(verbatim: "\(minutes)")
                                .font(.noorScaled(13, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(NoorColor.bgElevated))
                                .foregroundStyle(NoorColor.inkPrimary)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(minutes) minutes"))
                    }
                    Button {
                        showCustomSleep.toggle()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(showCustomSleep ? NoorColor.accentPrimary : NoorColor.bgElevated))
                            .foregroundStyle(showCustomSleep ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Custom sleep timer")
                    .accessibilityAddTraits(showCustomSleep ? .isSelected : [])
                    Button {
                        player.stopAfterSurah.toggle()
                    } label: {
                        Text("End of surah")
                            .font(.noorScaled(13, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(player.stopAfterSurah ? NoorColor.accentPrimary : NoorColor.bgElevated))
                            .foregroundStyle(player.stopAfterSurah ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(player.stopAfterSurah ? .isSelected : [])
                    if let deadline = player.sleepDeadline {
                        Button {
                            player.setSleepTimer(minutes: nil)
                        } label: {
                            HStack(spacing: 3) {
                                Text(deadline, style: .timer)
                                    .font(.noorScaled(12, weight: .semibold).monospacedDigit())
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                            }
                            .foregroundStyle(NoorColor.accentGold)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Cancel sleep timer")
                    }
                    Spacer()
                }
                if showCustomSleep { customSleepRow }
                Button {
                    showMemorize = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 16))
                        Text("Memorize a range")
                            .font(.noorScaled(15, weight: .semibold))
                        Spacer()
                        if player.mode == .memorize {
                            Image(systemName: "checkmark")
                                .accessibilityHidden(true)
                                .font(.system(size: 14, weight: .semibold))
                        }
                    }
                    .foregroundStyle(NoorColor.accentPrimary)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.accentPrimary.opacity(0.1)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
              .padding(16)
            }
            .background(NoorColor.bgPrimary)
            .sheet(isPresented: $showMemorize) {
                MemorizeRangeSheet(player: player)
            }
            .onAppear { selectedRate = Double(player.rate) }
            .navigationTitle(Text("Playback mode"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(520), .large])
    }
}


/// Configure the memorize loop: ayah range and repeats per ayah.
struct MemorizeRangeSheet: View {
    @Bindable var player: QuranAudioPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var start = 1
    @State private var end = 5
    @State private var perAyah = 3
    /// 0 = keep looping until stopped.
    @State private var loops = 0

    var body: some View {
        NavigationStack {
            Form {
                Stepper(value: $start, in: 1...max(1, player.currentAyahCount)) {
                    HStack {
                        Text("From ayah")
                        Spacer()
                        Text(verbatim: "\(start)").foregroundStyle(NoorColor.accentPrimary)
                    }
                }
                Stepper(value: $end, in: start...max(start, player.currentAyahCount)) {
                    HStack {
                        Text("To ayah")
                        Spacer()
                        Text(verbatim: "\(end)").foregroundStyle(NoorColor.accentPrimary)
                    }
                }
                Stepper(value: $perAyah, in: 1...20) {
                    HStack {
                        Text("Repeat each ayah")
                        Spacer()
                        Text(verbatim: "×\(perAyah)").foregroundStyle(NoorColor.accentPrimary)
                    }
                }
                Stepper(value: $loops, in: 0...20) {
                    HStack {
                        Text("Repeat the range")
                        Spacer()
                        Text(verbatim: loops == 0 ? "∞" : "×\(loops)")
                            .foregroundStyle(NoorColor.accentPrimary)
                            .accessibilityLabel(loops == 0 ? Text("Until stopped") : Text(verbatim: "×\(loops)"))
                    }
                }
                Button {
                    player.startMemorize(start: start, end: end, perAyah: perAyah, loops: loops)
                    dismiss()
                } label: {
                    Text("Start memorizing")
                        .font(.noorScaled(16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
            }
            .scrollContentBackground(.hidden)
            .background(NoorColor.bgPrimary)
            .navigationTitle(Text("Memorize a range"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                start = player.memorizeStart
                end = min(max(start, player.memorizeEnd), max(1, player.currentAyahCount))
                perAyah = player.memorizePerAyah
                loops = player.memorizeLoops
                if let current = player.current {
                    start = current.ayah
                    end = min(current.ayah + 4, max(1, player.currentAyahCount))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
