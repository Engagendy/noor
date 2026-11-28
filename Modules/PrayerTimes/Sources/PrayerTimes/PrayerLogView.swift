import DesignSystem
import SwiftUI

extension PrayerMark {
    /// Calm wording, no judgement: unmarked is simply "not marked".
    public var title: LocalizedStringResource {
        switch self {
        case .unmarked: "Not marked"
        case .prayed: "Prayed"
        case .missed: "Missed"
        }
    }
}

/// One small mark: filled = prayed, gold = missed, outline = not marked.
/// Missed is deliberately not red — this is a quiet ledger, not a verdict.
struct PrayerMarkDot: View {
    let mark: PrayerMark
    var size: CGFloat = 8

    var body: some View {
        Group {
            switch mark {
            case .prayed: Circle().fill(NoorColor.accentPrimary)
            case .missed: Circle().fill(NoorColor.accentGold.opacity(0.75))
            case .unmarked: Circle().strokeBorder(NoorColor.inkSecondary.opacity(0.4), lineWidth: 1)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Five dots for one day (shared by the log grid and the Today screen).
public struct PrayerDotsRow: View {
    let marks: [PrayerMark]
    var size: CGFloat = 8
    var spacing: CGFloat = 4

    public init(marks: [PrayerMark], size: CGFloat = 8, spacing: CGFloat = 4) {
        self.marks = marks
        self.size = size
        self.spacing = spacing
    }

    public var body: some View {
        // Fajr→Isha reads in the layout direction, like the hero's labels.
        HStack(spacing: spacing) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                PrayerMarkDot(mark: mark, size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Prayer log: a five-week grid (tap a day to edit it), the make-up (qada)
/// counts, and a quiet "days with all five" stat. All data stays on device.
public struct PrayerLogView: View {
    let store: PrayerLogStore

    @AppStorage("prayer.city") private var cityName = "Makkah"
    @AppStorage("prayer.cityId") private var cityId = 0
    @AppStorage("prayer.useCustom") private var useCustomLocation = false
    @AppStorage("prayer.method") private var methodRaw = CalculationMethodChoice.moonsightingCommittee.rawValue
    @AppStorage("prayer.madhab") private var madhabRaw = MadhabChoice.shafi.rawValue

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var appDirection
    @State private var editingDay: DayRef?
    @State private var showCounts = false

    struct DayRef: Identifiable { let date: Date; var id: Date { date } }

    public init(store: PrayerLogStore) { self.store = store }

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = locale
        return calendar
    }

    public var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                let now = context.date
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("Only prayers you mark are counted. Tap a day to add or change its prayers.")
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                        monthGrid(now: now)
                        statsCard(now: now)
                        qadaSection
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .background(NoorColor.bgPrimary)
            }
            .navigationTitle(Text("Prayer log"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $editingDay) { ref in
                PrayerDayEditor(store: store, date: ref.date, canMark: { canMark($0, on: ref.date, now: .now) })
                    .environment(\.locale, locale)
                    .environment(\.layoutDirection, appDirection)
            }
            .sheet(isPresented: $showCounts) {
                QadaCountsEditor(store: store)
                    .environment(\.locale, locale)
                    .environment(\.layoutDirection, appDirection)
            }
        }
    }

    // MARK: Gating

    /// A prayer can be marked once its time has started: any earlier day is
    /// open, today only up to the prayers that have begun, the future never.
    private func canMark(_ prayer: FardPrayer, on date: Date, now: Date) -> Bool {
        let key = PrayerLog.dayKey(for: date)
        let todayKey = PrayerLog.dayKey(for: now)
        if key < todayKey { return true }
        if key > todayKey { return false }
        guard let day = PrayerDay.compute(
            location: PrayerLocation.current(),
            method: CalculationMethodChoice(rawValue: methodRaw) ?? .moonsightingCommittee,
            madhab: MadhabChoice(rawValue: madhabRaw) ?? .shafi,
            date: now),
              let entry = day.entries.first(where: { FardPrayer($0.prayer) == prayer })
        else { return false }
        return entry.time <= now
    }

    // MARK: Grid

    /// Five weeks ending with the week that contains today, aligned to the
    /// calendar's first weekday so the weekday header is honest.
    private func gridDays(now: Date) -> [[Date]] {
        let today = calendar.startOfDay(for: now)
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today),
              let start = calendar.date(byAdding: .day, value: -28, to: thisWeek.start)
        else { return [] }
        return (0..<5).map { week in
            (0..<7).compactMap { day in
                calendar.date(byAdding: .day, value: week * 7 + day, to: start)
            }
        }
    }

    private func monthGrid(now: Date) -> some View {
        let weeks = gridDays(now: now)
        let todayKey = PrayerLog.dayKey(for: now)
        return VStack(spacing: 6) {
            if let first = weeks.first {
                HStack(spacing: 6) {
                    ForEach(first, id: \.self) { date in
                        Text(verbatim: date.formatted(.dateTime.weekday(.narrow).locale(locale)))
                            .font(.noorScaled(11, weight: .semibold))
                            .foregroundStyle(NoorColor.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                    }
                }
            }
            ForEach(weeks.indices, id: \.self) { week in
                HStack(spacing: 6) {
                    ForEach(weeks[week], id: \.self) { date in
                        dayCell(date, todayKey: todayKey)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ date: Date, todayKey: String) -> some View {
        let key = PrayerLog.dayKey(for: date)
        let isFuture = key > todayKey
        let isToday = key == todayKey
        let marks = store.log.marks(on: key)
        let prayed = marks.filter { $0 == .prayed }.count
        Button {
            editingDay = DayRef(date: date)
        } label: {
            VStack(spacing: 5) {
                Text(verbatim: date.formatted(.dateTime.day().locale(locale)))
                    .font(.noorScaled(13, weight: isToday ? .bold : .semibold))
                    .foregroundStyle(isToday ? NoorColor.accentPrimary : NoorColor.inkPrimary)
                VStack(spacing: 3) {
                    PrayerDotsRow(marks: Array(marks.prefix(3)), size: 5, spacing: 3)
                    PrayerDotsRow(marks: Array(marks.suffix(2)), size: 5, spacing: 3)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(NoorColor.bgElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isToday ? NoorColor.accentPrimary.opacity(0.5) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .opacity(isFuture ? 0.35 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("prayerlog.day.\(key)")
        .accessibilityLabel(Text(verbatim: date.formatted(
            .dateTime.weekday(.wide).day().month(.wide).locale(locale))))
        .accessibilityValue(Text("\(prayed) of 5 prayed"))
    }

    // MARK: Stats

    private func statsCard(now: Date) -> some View {
        let todayKey = PrayerLog.dayKey(for: now)
        func keys(_ component: Calendar.Component) -> [String] {
            guard let interval = calendar.dateInterval(of: component, for: now) else { return [] }
            var result: [String] = []
            var date = interval.start
            while date < interval.end {
                let key = PrayerLog.dayKey(for: date)
                if key <= todayKey { result.append(key) }
                guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
                date = next
            }
            return result
        }
        let week = store.log.completeDays(in: keys(.weekOfYear))
        let month = store.log.completeDays(in: keys(.month))
        return VStack(alignment: .leading, spacing: 8) {
            Text("Days with all five prayed")
                .font(.noorScaled(15, weight: .semibold))
                .foregroundStyle(NoorColor.inkPrimary)
            HStack(spacing: 24) {
                statFigure(week, label: "This week")
                statFigure(month, label: "This month")
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .noorCard()
        .accessibilityElement(children: .combine)
    }

    private func statFigure(_ value: Int, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number.locale(locale))
                .font(.noorScaled(24, weight: .semibold).monospacedDigit())
                .foregroundStyle(NoorColor.accentPrimary)
            Text(label)
                .font(NoorFont.caption)
                .foregroundStyle(NoorColor.inkSecondary)
        }
    }

    // MARK: Qada

    private var qadaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Make-up prayers (qada)")
                    .font(NoorFont.sectionHeader)
                    .foregroundStyle(NoorColor.inkPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    showCounts = true
                } label: {
                    Text("Edit counts")
                        .font(.noorScaled(14, weight: .semibold))
                        .foregroundStyle(NoorColor.accentPrimary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                ForEach(FardPrayer.allCases) { prayer in
                    let owed = store.log.owed(prayer)
                    HStack(spacing: 12) {
                        Text(prayer.name)
                            .font(.noorScaled(16))
                            .foregroundStyle(NoorColor.inkPrimary)
                        Spacer()
                        Text(owed, format: .number.locale(locale))
                            .font(.noorScaled(18, weight: .semibold).monospacedDigit())
                            .foregroundStyle(owed == 0 ? NoorColor.inkSecondary : NoorColor.inkPrimary)
                            .accessibilityIdentifier("qada.count.\(prayer.rawValue)")
                            .accessibilityLabel(Text(prayer.name) + Text(verbatim: ", ")
                                                + Text("\(owed) to make up"))
                        Button {
                            store.madeUpOne(prayer)
                        } label: {
                            Text("Made up one")
                                .font(.noorScaled(13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .foregroundStyle(owed == 0 ? NoorColor.inkSecondary.opacity(0.5)
                                                           : NoorColor.accentPrimary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(owed == 0)
                        .accessibilityIdentifier("qada.madeUp.\(prayer.rawValue)")
                        .accessibilityLabel(Text("Made up one") + Text(verbatim: ", ") + Text(prayer.name))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .overlay(alignment: .top) {
                        if prayer != .fajr { Divider().opacity(0.4) }
                    }
                }
            }
            .noorCard()
        }
    }
}

/// Edit one day's five prayers. A prayer whose time has not started yet is
/// shown but disabled.
struct PrayerDayEditor: View {
    let store: PrayerLogStore
    let date: Date
    let canMark: (FardPrayer) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        let key = PrayerLog.dayKey(for: date)
        NavigationStack {
            List {
                ForEach(FardPrayer.allCases) { prayer in
                    let enabled = canMark(prayer)
                    Picker(selection: Binding(
                        get: { store.log.mark(prayer, on: key) },
                        set: { store.set($0, for: prayer, on: key) }
                    )) {
                        Text("Not marked").tag(PrayerMark.unmarked)
                        Text("Prayed").tag(PrayerMark.prayed)
                        Text("Missed").tag(PrayerMark.missed)
                    } label: {
                        Text(prayer.name)
                            .font(.noorScaled(16))
                            .foregroundStyle(NoorColor.inkPrimary)
                    }
                    .frame(minHeight: 44)
                    .disabled(!enabled)
                    .accessibilityIdentifier("dayeditor.\(prayer.rawValue)")
                }
            }
            .navigationTitle(Text(verbatim: date.formatted(
                .dateTime.weekday(.wide).day().month(.wide).locale(locale))))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Manual owed counts — for older debts from before using the app.
struct QadaCountsEditor: View {
    let store: PrayerLogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(FardPrayer.allCases) { prayer in
                        Stepper(value: Binding(
                            get: { store.log.owed(prayer) },
                            set: { store.setOwed($0, for: prayer) }
                        ), in: 0...PrayerLog.maxQada) {
                            HStack {
                                Text(prayer.name)
                                Spacer()
                                Text(store.log.owed(prayer), format: .number.locale(locale))
                                    .monospacedDigit()
                                    .foregroundStyle(NoorColor.inkSecondary)
                            }
                        }
                    }
                } footer: {
                    Text("Set how many of each prayer you still owe, including from before using Noor.")
                }
            }
            .navigationTitle(Text("Edit counts"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

#Preview("Prayer log") {
    PrayerLogView(store: PrayerLogStore(defaults: UserDefaults(suiteName: "preview.prayerlog")!))
}

#Preview("Prayer log RTL") {
    PrayerLogView(store: PrayerLogStore(defaults: UserDefaults(suiteName: "preview.prayerlog")!))
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar"))
}
