import ContentDB
import DesignSystem
import QuranAudio
import QuranReader
import SwiftUI

/// Phase 0 root: verify the bundled Quran DB, then render Surah Al-Fatiha.
/// Replaced by real navigation (Home / Reader / Prayer tabs) in Phase 1.
struct RootView: View {
    enum LoadState {
        case loading
        case ready(QuranDatabase)
        case failed(String)
    }

    @State private var state: LoadState = .loading
    /// The main shell's reciter. Lives here so a language or font change
    /// (which re-identifies the shell below) does not end the recitation.
    @State private var player = QuranAudioPlayer()
    @State private var showSplash = true
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("app.language") private var storedLanguage = "system"
    /// NOOR_LANG env overrides (screenshots/UI tests — sim defaults race).
    private var language: String {
        ProcessInfo.processInfo.environment["NOOR_LANG"] ?? storedLanguage
    }
    @AppStorage("app.theme") private var theme = "system"
    @Environment(\.scenePhase) private var scenePhase
    /// Interface font family (Settings → App font). Shared key with Android.
    @AppStorage(NoorAppFont.defaultsKey) private var uiFontRaw = NoorAppFont.fallback.rawValue
    @AppStorage(KidsMode.enabledKey) private var kidsEnabled = false
    /// "Who is reading?" is due: set on EVERY entry into kids mode (launch
    /// with it on, the Settings toggle, an import or iCloud flipping the
    /// key) when there is more than one child. Lives here, above the
    /// `.id(language|font)` re-identification below, so a language change
    /// inside kids mode never asks again.
    @State private var choosingChild = false

    /// The resolved interface language — one type owns the direction, the
    /// endonym, the formatting locale and the face (see `NoorLanguage`).
    private var resolvedLanguage: NoorLanguage { NoorLanguage.resolve(language) }

    private var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    var body: some View {
        Group {
            switch state {
            case .loading:
                NoorColor.bgPrimary.ignoresSafeArea()
            case .ready(let database):
                // Kids mode replaces the whole app shell: no tabs, no
                // Settings, nothing to wander into.
                if kidsEnabled && choosingChild {
                    KidsChildSwitcher(isEntry: true, onDone: { choosingChild = false })
                } else if kidsEnabled {
                    KidsShellView(database: database, exitKids: { kidsEnabled = false })
                } else {
                    MainTabView(database: database, player: player)
                }
            case .failed(let message):
                ContentUnavailableView(
                    "Content unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(verbatim: message)
                )
            }
        }
        .background(NoorColor.bgPrimary)
        // Live language switch via environment only (never AppleLanguages —
        // process/environment direction mismatch mirrors the rendering).
        // .id forces a full re-layout so the direction flip is immediate.
        // The font family is part of the identity for the same reason as the
        // language: NoorFont's tokens are read imperatively, so only a full
        // re-layout makes a change land everywhere at once.
        //
        // It is applied to the app shell ONLY, and deliberately BEFORE the
        // overlay: onboarding is the one screen whose whole job is to change
        // this identity. Inside it, the id changed on every tap of the
        // language grid, so SwiftUI tore the onboarding down and built a new
        // one — `step` went back to the first card and the tap read as
        // "nothing happened". Onboarding carries its own locale and
        // direction (see OnboardingView) and so needs no re-identification.
        .id("\(language)|\(uiFontRaw)")
        // Kids mode has its own player and no pill for this one: entering it
        // must not leave the main recitation running with nothing to stop it.
        .onChange(of: kidsEnabled) { _, enabled in
            if enabled { player.stop() }
        }
        .overlay {
            if !onboarded && !showSplash {
                OnboardingView(done: Binding(
                    get: { onboarded },
                    set: { onboarded = $0 }))
                    .transition(.opacity)
                    .zIndex(1)
            }
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        // Not `Locale.current` even for "system": the resolved language is
        // the one whose strings are shown, so it must also be the one that
        // formats the numbers and dates beside them.
        .environment(\.locale, resolvedLanguage.locale)
        // App-wide default face — text that sets no font of its own (and
        // there is plenty) follows the setting through this.
        .environment(\.font, NoorFont.body)
        .onChange(of: "\(uiFontRaw)|\(language)", initial: true) { _, _ in
            NoorAppFont.invalidateCache()
            NoorLanguage.invalidateCache()
            // The language is in here too because it can change the FACE:
            // an Urdu interface is drawn in Nastaliq whatever family is
            // chosen, and the UIKit chrome has to be told.
            NoorAppFont.applyChromeAppearance()
        }
        .environment(\.layoutDirection, resolvedLanguage.layoutDirection)
        .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
        // The automatic mushaf download starts once the main app is on
        // screen — after onboarding, never during it — and re-runs on every
        // launch until all 604 pages are on disk.
        .onChange(of: "\(onboarded)|\(showSplash)|\(isReady)", initial: true) { _, _ in
            guard onboarded, !showSplash, isReady else { return }
            MushafBackgroundDownloader.shared.startIfEnabled()
        }
        // Leaving the screen widens the download window so the transfer
        // daemon keeps going without waking the app for every page.
        .onChange(of: kidsEnabled, initial: true) { _, enabled in
            // Screenshot/UI-test launches that open a kids surface directly
            // (NOOR_KIDS_OPEN / PLAY / GATE / SETTINGS / TAB) skip it.
            let env = ProcessInfo.processInfo.environment
            let hooked = ["NOOR_KIDS_OPEN", "NOOR_KIDS_PLAY", "NOOR_KIDS_GATE",
                          "NOOR_KIDS_SETTINGS", "NOOR_KIDS_TAB", "NOOR_KIDS_SKIP_PICKER"]
                .contains { env[$0] != nil }
            choosingChild = enabled && !hooked
                && KidsMode.needsChildPicker(profileCount: KidsMode.roster().profiles.count)
        }
        .onChange(of: scenePhase) { _, phase in
            MushafBackgroundDownloader.shared.isInBackground = (phase == .background)
        }
        .task {
            let start = ContinuousClock.now
            do {
                let database = try QuranDatabase()
                // Off the main thread — a blocked main thread freezes the
                // splash animation mid-draw.
                try await Task.detached(priority: .userInitiated) {
                    try database.verifyIntegrity()
                }.value
                state = .ready(database)
            } catch {
                state = .failed("The bundled Quran database failed verification: \(error)")
            }
            // Guarantee the intro a full animation window (calm fade, §5).
            let elapsed = start.duration(to: .now)
            let remaining = .seconds(2.2) - elapsed
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
            withAnimation(.easeInOut(duration: 0.5)) { showSplash = false }
        }
    }
}
