import AVFoundation
import Foundation
import MediaPlayer
import Observation

/// Plays one athkar recording at a time (a single dhikr or a whole chapter).
/// Shared app-wide so a card in one screen and the chapter pill agree on
/// what is playing. Mirrors the Quran player's session handling: playback
/// category only while playing, pause on interruption / route loss.
@Observable
@MainActor
public final class AthkarAudioPlayer {
    public static let shared = AthkarAudioPlayer()

    /// Identifier of the recording being loaded or played (dhikr id or a
    /// chapter key); nil when idle.
    public private(set) var nowPlaying: String?
    /// True from tap until the file is on disk and the player has started.
    public private(set) var isLoading = false
    public private(set) var isPlaying = false
    /// 0…1 through the current recording.
    public private(set) var progress: Double = 0
    /// Identifier whose recording could not be fetched (offline, not cached);
    /// cleared on the next play request.
    public private(set) var failed: String?

    /// Set by the app: called just before playback starts so any other
    /// voice (the Quran reciter) is paused — features cannot import each
    /// other, so the app wires this hook.
    public var pauseOthers: (() -> Void)?

    /// Set by the app: called once a recording has ended or been stopped by
    /// the user, so a recitation paused underneath gets the lock screen
    /// back. Not called when the recitation itself is what stopped us.
    public var didRelease: (() -> Void)?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var observersInstalled = false
    /// Bumped on every request so a stale download cannot start playback.
    private var requestSerial = 0

    private init() {}

    /// Starts `file` for `id`; tapping the already-playing id pauses/resumes.
    public func play(file: String, id: String) {
        if nowPlaying == id, player != nil, !isLoading {
            toggle()
            return
        }
        stopPlayer()
        failed = nil
        nowPlaying = id
        isLoading = true
        requestSerial += 1
        let serial = requestSerial
        Task { [weak self] in
            let local = await AthkarAudioStore.ensureLocal(file: file)
            guard let self, self.requestSerial == serial else { return }
            self.isLoading = false
            guard let local else {
                self.nowPlaying = nil
                self.failed = id
                return
            }
            self.start(url: local)
        }
    }

    public func toggle() {
        guard let player, nowPlaying != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            deactivateSession()
        } else {
            pauseOthers?()
            activateSession()
            player.play()
            isPlaying = true
        }
        updateNowPlaying()
    }

    /// The recitation is starting: fall silent WITHOUT giving the audio
    /// session back — it is the reciter's now, and deactivating it here
    /// would switch the session off underneath the player about to start
    /// (see `stop()`).
    public func stopForOtherAudio() {
        guard player != nil || isLoading || nowPlaying != nil else { return }
        requestSerial += 1
        stopPlayer()
        nowPlaying = nil
        isLoading = false
    }

    public func stop() {
        // Only a player that actually took the session may give it back.
        // The app calls stop() defensively whenever the RECITER starts
        // ("never two voices"); with nothing of ours playing, the old
        // unconditional deactivateSession() switched off the shared
        // AVAudioSession underneath the reciter's running AVPlayer. Same
        // process, so no interruption notification — the engine just
        // stopped ~0.5 s after every resume, and AVFoundation mirrored
        // rate 0 on the main queue with no app frame in the stack. That was
        // the "pause then resume does nothing" report, caught by KVO on the
        // device.
        let ownedSession = player != nil || isLoading
        requestSerial += 1
        stopPlayer()
        nowPlaying = nil
        isLoading = false
        if ownedSession {
            deactivateSession()
            // Ours to clear; a paused recitation re-publishes its own entry
            // from `didRelease`.
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            didRelease?()
        }
    }

    // MARK: - Internals

    private func start(url: URL) {
        pauseOthers?()
        activateSession()
        installSessionObservers()
        installRemoteCommands()
        let avPlayer = AVPlayer(url: url)
        player = avPlayer
        progress = 0
        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4), queue: .main
        ) { [weak self] time in
            let duration = avPlayer.currentItem?.duration.seconds ?? 0
            let fraction = duration.isFinite && duration > 0 ? time.seconds / duration : 0
            Task { @MainActor in self?.progress = min(max(fraction, 0), 1) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: avPlayer.currentItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        avPlayer.play()
        isPlaying = true
        updateNowPlaying()
    }

    // MARK: Lock screen / Control Center

    /// While a recording is loaded the lock screen is OURS: it used to keep
    /// showing the paused recitation, whose "pause" could not reach this
    /// player and whose "play" started the reciter on top of the recording.
    private func updateNowPlaying() {
        guard nowPlaying != nil, let player else { return }
        var info: [String: Any] = [
            // Interface text, not Quran: the section's own Arabic name, as
            // the recitation's entry uses Arabic names on the lock screen.
            MPMediaItemPropertyTitle: "الأذكار",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        let elapsed = player.currentTime().seconds
        if let duration = player.currentItem?.duration.seconds,
           duration.isFinite, duration > 0, elapsed.isFinite {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, min(elapsed, duration))
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private var commandsInstalled = false

    /// Answers play / pause only while a recording is loaded; otherwise the
    /// commands belong to the recitation, which registers its own targets.
    private func installRemoteCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player != nil, !self.isPlaying else { return }
                self.toggle()
            }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player != nil, self.isPlaying else { return }
                self.toggle()
            }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player != nil else { return }
                self.toggle()
            }
            return .success
        }
    }

    private func stopPlayer() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
        progress = 0
    }

    private func activateSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    /// Releases the session only when nothing else in the app is playing.
    private func deactivateSession() {
        #if os(iOS)
        guard AVAudioSession.sharedInstance().isOtherAudioPlaying == false else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func installSessionObservers() {
        guard !observersInstalled else { return }
        observersInstalled = true
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.pauseFromSystem() }
        }
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor in self?.pauseFromSystem() }
        }
        #endif
    }

    /// Mirrors a pause the system already performed (call, Siri, unplugged
    /// headphones) into our state so the button shows "Play" again.
    private func pauseFromSystem() {
        guard isPlaying else { return }
        player?.pause()
        isPlaying = false
        updateNowPlaying()
    }
}
