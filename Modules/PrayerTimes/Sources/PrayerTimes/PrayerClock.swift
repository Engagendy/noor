import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A minute-accurate "now" for prayer screens, used instead of
/// `TimelineView(.everyMinute)`.
///
/// Why not TimelineView: its periodic schedule is driven by the render
/// loop, and once the app has been backgrounded (or the tab was off
/// screen) it can stop firing and never resume — the next-prayer card then
/// stays on a prayer whose time has already passed until the app is
/// killed and relaunched (user report, iPhone 16 Plus, 2.5.0).
///
/// This clock owns `now` as state and refreshes it:
/// - on every minute boundary (prayer times are rounded to the minute, so
///   that is exactly when "next" flips);
/// - every time the scene becomes active (back from background / lock);
/// - on a significant time change (midnight, time-zone or clock change).
/// `Task.sleep` runs on the continuous clock, so an overdue tick fires as
/// soon as the app is running again rather than a full minute later.
public struct PrayerClock<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()
    private let content: (Date) -> Content

    public init(@ViewBuilder content: @escaping (Date) -> Content) {
        self.content = content
    }

    public var body: some View {
        content(now)
            // Restarted on every phase change: re-syncs immediately, and
            // only ticks while the scene is active.
            .task(id: scenePhase) {
                now = Date()
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    let seconds = Self.secondsToNextMinute(from: Date())
                    try? await Task.sleep(for: .seconds(seconds))
                    if Task.isCancelled { break }
                    now = Date()
                }
            }
            #if canImport(UIKit)
            .task {
                for await _ in NotificationCenter.default.notifications(
                    named: UIApplication.significantTimeChangeNotification) {
                    now = Date()
                }
            }
            #endif
    }

    /// Time until just past the next whole minute (the small margin keeps
    /// the tick from landing a hair before the boundary).
    static func secondsToNextMinute(from date: Date) -> Double {
        let elapsed = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        return 60 - elapsed + 0.05
    }
}
