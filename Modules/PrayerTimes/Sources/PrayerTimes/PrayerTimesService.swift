import Adhan
import Foundation

/// Phase 0 stub — on-device prayer time calculation via adhan-swift.
/// Fully implemented (methods, madhab, notifications) in Phase 1.
public struct PrayerTimesService: Sendable {
    public init() {}

    public func prayerTimes(
        latitude: Double,
        longitude: Double,
        date: Date = .now,
        calendar: Calendar = .current,
        method: CalculationMethod = .moonsightingCommittee,
        madhab: Madhab = .shafi,
        parameters: CalculationParameters? = nil
    ) -> PrayerTimes? {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        // `parameters` wins when given: a method with no adhan preset (MAC).
        var params = parameters ?? method.params
        params.madhab = madhab
        return PrayerTimes(
            coordinates: Coordinates(latitude: latitude, longitude: longitude),
            date: components,
            calculationParameters: params
        )
    }
}
