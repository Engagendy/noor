import SwiftUI
import XCTest
@testable import PrayerTimes

final class PrayerClockTests: XCTestCase {
    private typealias Clock = PrayerClock<EmptyView>

    /// Each tick must land just past a whole minute, because prayer times
    /// are rounded to the minute and that is when "next prayer" flips.
    func testTickLandsJustPastTheNextMinute() {
        let base = Date(timeIntervalSinceReferenceDate: 60 * 1_000_000)
        for offset in [0.0, 0.5, 17.25, 59.9] {
            let start = base.addingTimeInterval(offset)
            let wake = start.addingTimeInterval(Clock.secondsToNextMinute(from: start))
            let intoMinute = wake.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
            XCTAssertGreaterThan(intoMinute, 0, "offset \(offset)")
            XCTAssertLessThan(intoMinute, 0.1, "offset \(offset)")
            XCTAssertLessThanOrEqual(wake.timeIntervalSince(start), 60.05, "offset \(offset)")
        }
    }

    /// A Dhuhr at 12:15 is "next" at 12:14:59 and no longer at the 12:15 tick.
    func testNextPrayerFlipsAtTheTick() throws {
        let day = try XCTUnwrap(PrayerDay.compute(
            location: CityPreset.named("Cairo").location, method: .egyptian, madhab: .shafi))
        let dhuhr = day.entries[1]
        let before = dhuhr.time.addingTimeInterval(-1)
        XCTAssertEqual(day.next(at: before)?.prayer, .dhuhr)
        let tick = before.addingTimeInterval(Clock.secondsToNextMinute(from: before))
        XCTAssertEqual(day.next(at: tick)?.prayer, .asr)
    }
}
