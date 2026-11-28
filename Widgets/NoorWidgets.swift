import AppIntents
import PrayerTimes
import SwiftUI
import DesignSystem
import WidgetKit

// MARK: - Configuration

enum CityChoice: String, AppEnum {
    case appSetting = "App setting"
    case makkah = "Makkah", madinah = "Madinah", cairo = "Cairo", riyadh = "Riyadh",
         dubai = "Dubai", sharjah = "Sharjah", istanbul = "Istanbul", london = "London",
         newYork = "New York", karachi = "Karachi", jakarta = "Jakarta",
         kualaLumpur = "Kuala Lumpur"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "City")
    // AppIntents metadata extraction requires a literal dictionary here.
    static let caseDisplayRepresentations: [CityChoice: DisplayRepresentation] = [
        .appSetting: "App setting", .makkah: "Makkah", .madinah: "Madinah",
        .cairo: "Cairo", .riyadh: "Riyadh", .dubai: "Dubai", .sharjah: "Sharjah",
        .istanbul: "Istanbul", .london: "London", .newYork: "New York",
        .karachi: "Karachi", .jakarta: "Jakarta", .kualaLumpur: "Kuala Lumpur",
    ]
}

struct PrayerWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Prayer Times"
    static let description = IntentDescription("Next prayer countdown.")

    @Parameter(title: "City", default: .appSetting)
    var city: CityChoice
}

// MARK: - Shared app settings (via the app group)

enum WidgetSettings {
    static var isArabic: Bool {
        let lang = NoorShared.defaults.string(forKey: "app.language") ?? "system"
        if lang == "ar" { return true }
        if lang == "en" { return false }
        return Locale.current.language.languageCode?.identifier == "ar"
    }

    static func location(for choice: CityChoice) -> PrayerLocation {
        if choice == .appSetting {
            return PrayerLocation.current(defaults: NoorShared.defaults)
        }
        return CityPreset.named(choice.rawValue).location
    }

    static var method: CalculationMethodChoice {
        CalculationMethodChoice(
            rawValue: NoorShared.defaults.string(forKey: "prayer.method") ?? "") ?? .moonsightingCommittee
    }

    static var madhab: MadhabChoice {
        MadhabChoice(rawValue: NoorShared.defaults.string(forKey: "prayer.madhab") ?? "") ?? .shafi
    }

    static func prayerName(_ entry: PrayerDay.Entry, arabic: Bool) -> String {
        guard arabic else { return String(localized: entry.name) }
        switch entry.prayer {
        case .fajr: return "الفجر"
        case .dhuhr: return "الظهر"
        case .asr: return "العصر"
        case .maghrib: return "المغرب"
        case .isha: return "العشاء"
        case .sunrise: return "الشروق"
        default: return String(localized: entry.name)
        }
    }

    static func cityLabel(_ location: PrayerLocation, arabic: Bool) -> String {
        location.displayName(arabicUI: arabic)
    }
}

// MARK: - Timeline

struct PrayerEntry: TimelineEntry {
    let date: Date
    let cityName: String
    let nextName: String
    let nextTime: Date
    let passedCount: Int
    /// The day's timeline: the five prayers with Shorouk after Fajr.
    let times: [WidgetPrayerRow]
    let isArabic: Bool
}

struct WidgetPrayerRow: Identifiable {
    let name: String
    let time: Date
    let isNext: Bool
    /// Shorouk: listed, never the "next prayer" (as in the app).
    let isSunrise: Bool
    var id: Date { time }
}

struct PrayerProvider: AppIntentTimelineProvider {
    private func entry(for choice: CityChoice, at date: Date) -> PrayerEntry? {
        let location = WidgetSettings.location(for: choice)
        let arabic = WidgetSettings.isArabic
        let method = WidgetSettings.method
        let madhab = WidgetSettings.madhab
        let defaults = NoorShared.defaults
        guard let day = PrayerDay.compute(location: location, method: method, madhab: madhab,
                                          date: date, defaults: defaults)
        else { return nil }
        // After Isha the next prayer is tomorrow's Fajr — and the rows show
        // tomorrow too, so the highlighted row is the one in the header.
        let tomorrow = day.next(at: date) == nil
            ? PrayerDay.compute(location: location, method: method, madhab: madhab,
                                date: date.addingTimeInterval(86400), defaults: defaults)
            : nil
        let shown = tomorrow ?? day
        let next = day.next(at: date) ?? tomorrow?.entries.first
        guard let next else { return nil }
        return PrayerEntry(
            date: date,
            cityName: WidgetSettings.cityLabel(location, arabic: arabic),
            nextName: WidgetSettings.prayerName(next, arabic: arabic),
            nextTime: next.time,
            passedCount: tomorrow == nil ? day.passedCount(at: date) : 0,
            times: shown.timelineEntries.map {
                WidgetPrayerRow(name: WidgetSettings.prayerName($0, arabic: arabic),
                                time: $0.time,
                                isNext: $0.prayer == next.prayer,
                                isSunrise: $0.prayer == .sunrise)
            },
            isArabic: arabic)
    }

    func placeholder(in context: Context) -> PrayerEntry {
        entry(for: .appSetting, at: .now)
            ?? PrayerEntry(date: .now, cityName: "Makkah", nextName: "Fajr",
                           nextTime: .now.addingTimeInterval(3600), passedCount: 0,
                           times: [], isArabic: false)
    }

    func snapshot(for configuration: PrayerWidgetIntent, in context: Context) async -> PrayerEntry {
        entry(for: configuration.city, at: .now) ?? placeholder(in: context)
    }

    func timeline(for configuration: PrayerWidgetIntent, in context: Context) async -> Timeline<PrayerEntry> {
        let now = Date()
        var entries: [PrayerEntry] = []
        var cursor = now
        for _ in 0..<6 {
            guard let entry = entry(for: configuration.city, at: cursor) else { break }
            entries.append(entry)
            cursor = entry.nextTime.addingTimeInterval(1)
        }
        return Timeline(entries: entries.isEmpty ? [placeholder(in: context)] : entries,
                        policy: .after(cursor))
    }
}

// MARK: - Theme (design 1i: small on paper, medium on Tahajjud dark)

enum WidgetTheme {
    static let paper = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.059, green: 0.082, blue: 0.071, alpha: 1)   // #0F1512
            : UIColor(red: 0.980, green: 0.965, blue: 0.933, alpha: 1)   // #FAF6EE
    })
    static let ink = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.929, green: 0.906, blue: 0.855, alpha: 1)   // #EDE7DA
            : UIColor(red: 0.122, green: 0.161, blue: 0.200, alpha: 1)   // #1F2933
    })
    static let inkSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.604, green: 0.643, blue: 0.620, alpha: 1)   // #9AA49E
            : UIColor(red: 0.361, green: 0.400, blue: 0.439, alpha: 1)   // #5C6670
    })
    static let green = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.310, green: 0.702, blue: 0.627, alpha: 1)   // #4FB3A0
            : UIColor(red: 0.055, green: 0.420, blue: 0.361, alpha: 1)   // #0E6B5C
    })
    static let gold = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.847, green: 0.698, blue: 0.369, alpha: 1)   // #D8B25E
            : UIColor(red: 0.725, green: 0.541, blue: 0.184, alpha: 1)   // #B98A2F
    })
    // "Emerald night" — the prayer widget, same on Android (NoorWidgets.kt):
    // a deep emerald gradient, gold for what matters now, cream for the rest.
    static let emeraldTop = Color(red: 0.075, green: 0.267, blue: 0.231)     // #13443B
    static let emeraldBottom = Color(red: 0.031, green: 0.129, blue: 0.110)  // #08211C
    static let nightGold = Color(red: 0.847, green: 0.698, blue: 0.369)      // #D8B25E
    static let cream = Color(red: 0.953, green: 0.922, blue: 0.867)          // #F3EBDD

    // Fixed Tahajjud tones for the always-dark medium widget (design 1i).
    static let darkBG = Color(red: 0.059, green: 0.082, blue: 0.071)
    static let darkInk = Color(red: 0.929, green: 0.906, blue: 0.855)
    static let darkSecondary = Color(red: 0.604, green: 0.643, blue: 0.620)
    static let teal = Color(red: 0.310, green: 0.702, blue: 0.627)
}

// MARK: - Views ("emerald night")

/// The prayer widget's background: emerald gradient, a soft gold glow in
/// the top corner and the app's star lattice at a whisper.
struct EmeraldNightBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [WidgetTheme.emeraldTop, WidgetTheme.emeraldBottom],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [WidgetTheme.nightGold.opacity(0.16), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 170)
            IslamicLattice(tint: WidgetTheme.nightGold.opacity(0.07), tile: 44)
        }
    }
}

/// Hour and minute only — "5:12" fits six across where "5:12 AM" will not.
private let shortTime = Date.FormatStyle().hour(.defaultDigits(amPM: .omitted)).minute()

/// Small: next prayer + live countdown, then the whole day as a list.
struct NextPrayerSmallView: View {
    let entry: PrayerEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(verbatim: entry.nextName)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(WidgetTheme.cream)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(entry.nextTime, style: .timer)
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(WidgetTheme.nightGold)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 64, alignment: .trailing)
            }
            Rectangle()
                .fill(WidgetTheme.nightGold.opacity(0.28))
                .frame(height: 0.5)
            VStack(spacing: 1) {
                ForEach(entry.times) { item in
                    row(item)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.layoutDirection, entry.isArabic ? .rightToLeft : .leftToRight)
    }

    private func row(_ item: WidgetPrayerRow) -> some View {
        let passed = item.time <= entry.date && !item.isNext
        return HStack(spacing: 4) {
            if item.isSunrise {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(WidgetTheme.nightGold.opacity(0.8))
            }
            Text(verbatim: item.name)
                .font(.system(size: 11, weight: item.isNext ? .bold : .medium))
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(item.time, format: shortTime)
                .font(.system(size: 11, weight: item.isNext ? .bold : .medium).monospacedDigit())
        }
        .foregroundStyle(item.isNext ? WidgetTheme.nightGold : WidgetTheme.cream)
        .opacity(passed ? 0.45 : 1)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(item.isNext ? WidgetTheme.nightGold.opacity(0.16) : .clear,
                    in: RoundedRectangle(cornerRadius: 5))
    }
}

/// Medium: the next prayer and countdown on top, the whole day as six tiles.
struct TodayPrayersMediumView: View {
    let entry: PrayerEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.isArabic ? "الصلاة القادمة" : "NEXT PRAYER")
                        .font(.system(size: 10, weight: .bold))
                        .noorTracking(1.1, arabic: entry.isArabic)
                        .foregroundStyle(WidgetTheme.nightGold.opacity(0.85))
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: entry.nextName)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(WidgetTheme.cream)
                        Text(entry.nextTime, style: .timer)
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(WidgetTheme.nightGold)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 3) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(WidgetTheme.nightGold)
                    Text(verbatim: entry.cityName)
                        .font(.system(size: 11))
                        .foregroundStyle(WidgetTheme.cream.opacity(0.62))
                        .lineLimit(1)
                }
            }
            HStack(spacing: 4) {
                ForEach(entry.times) { item in
                    tile(item)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.layoutDirection, entry.isArabic ? .rightToLeft : .leftToRight)
    }

    private func tile(_ item: WidgetPrayerRow) -> some View {
        let passed = item.time <= entry.date && !item.isNext
        return VStack(spacing: 3) {
            HStack(spacing: 2) {
                if item.isSunrise {
                    Image(systemName: "sun.max.fill").font(.system(size: 7))
                }
                Text(verbatim: item.name)
                    .font(.system(size: 10, weight: item.isNext ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(item.isNext ? WidgetTheme.nightGold : WidgetTheme.cream.opacity(0.7))
            Text(item.time, format: shortTime)
                .font(.system(size: 14, weight: item.isNext ? .bold : .semibold).monospacedDigit())
                .foregroundStyle(item.isNext ? WidgetTheme.nightGold : WidgetTheme.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(item.isNext ? WidgetTheme.nightGold.opacity(0.18) : WidgetTheme.cream.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(WidgetTheme.nightGold.opacity(item.isNext ? 0.55 : 0), lineWidth: 1)
        )
        .opacity(passed ? 0.5 : 1)
    }
}

// MARK: - Widgets

struct NextPrayerWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "NoorNextPrayer", intent: PrayerWidgetIntent.self, provider: PrayerProvider()
        ) { entry in
            NextPrayerWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Prayer")
        .description("Countdown to the next prayer.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
        #else
        .supportedFamilies([.systemSmall, .systemMedium])
        #endif
    }
}

struct NextPrayerWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PrayerEntry

    var body: some View {
        content
            .widgetURL(URL(string: "noor://prayer"))
            // Times, digits, and timers follow the app language too.
            .environment(\.locale, entry.isArabic ? Locale(identifier: "ar") : .current)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium:
            TodayPrayersMediumView(entry: entry)
                .containerBackground(for: .widget) { EmeraldNightBackground() }
        #if os(iOS)
        case .accessoryRectangular:
            LockRectangularView(entry: entry)
                .containerBackground(.clear, for: .widget)
        case .accessoryCircular:
            LockCircularView(entry: entry)
                .containerBackground(.clear, for: .widget)
        case .accessoryInline:
            // Inline: single line next to the clock.
            Text(verbatim: "\(entry.nextName) \(entry.nextTime.formatted(date: .omitted, time: .shortened))")
                .containerBackground(.clear, for: .widget)
        #endif
        default:
            NextPrayerSmallView(entry: entry)
                .containerBackground(for: .widget) { EmeraldNightBackground() }
        }
    }
}

#if os(iOS)
/// Lock screen rectangular: prayer name, time, live countdown.
struct LockRectangularView: View {
    let entry: PrayerEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: entry.isArabic ? "الصلاة القادمة" : "NEXT PRAYER")
                .font(.system(size: 11, weight: .semibold))
                .opacity(0.75)
            HStack(spacing: 6) {
                Text(verbatim: entry.nextName)
                    .font(.system(size: 16, weight: .bold))
                Text(entry.nextTime, style: .time)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .opacity(0.9)
            }
            Text(entry.nextTime, style: .timer)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .opacity(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.layoutDirection, entry.isArabic ? .rightToLeft : .leftToRight)
    }
}

/// Lock screen circular: gauge of the day's prayers + next prayer name.
struct LockCircularView: View {
    let entry: PrayerEntry

    var body: some View {
        Gauge(value: Double(entry.passedCount), in: 0...5) {
            Image(systemName: "moon.stars.fill")
        } currentValueLabel: {
            VStack(spacing: 0) {
                Text(verbatim: String(entry.nextName.prefix(6)))
                    .font(.system(size: 11, weight: .bold))
                    .minimumScaleFactor(0.6)
                Text(entry.nextTime, style: .time)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .minimumScaleFactor(0.6)
            }
        }
        .gaugeStyle(.accessoryCircular)
    }
}
#endif

@main
struct NoorWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NextPrayerWidget()
        DailyAyahWidget()
        PrayerLiveActivity()
    }
}
