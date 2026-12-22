import Foundation

/// Rain that was measured, not modeled: NOAA Stage IV, a radar analysis corrected by rain gauges.
/// It replaces the weather-model estimates wherever it exists.
public struct MeasuredRainfall: Sendable, Equatable {
    /// Measured hours only; hours not analyzed yet are absent, never zero.
    public var hours: [PrecipitationSample]
    /// mm by calendar day, "2026-12-21".
    public var dailyAmounts: [String: Double]

    public init(hours: [PrecipitationSample] = [], dailyAmounts: [String: Double] = [:]) {
        self.hours = hours
        self.dailyAmounts = dailyAmounts
    }

    public var isEmpty: Bool { hours.isEmpty && dailyAmounts.isEmpty }

    /// One total per local day. A day whose every hour was measured is the sum of its hours, which
    /// follows the place's own midnight. Other days use the daily product, whose days start at
    /// midnight Central time.
    public func dailyTotals(calendar: Calendar) -> [PrecipitationSample] {
        var totals: [Date: Double] = [:]
        for (key, amount) in dailyAmounts {
            if let date = Self.date(from: key, calendar: calendar) {
                totals[date] = amount
            }
        }
        for (day, hours) in Dictionary(grouping: hours, by: { calendar.startOfDay(for: $0.date) }) {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            // 23 or 25 hours when the clocks change.
            let expected = Int((next.timeIntervalSince(day) / 3600).rounded())
            if Set(hours.map(\.date)).count >= expected {
                totals[day] = hours.reduce(0) { $0 + $1.amount }
            }
        }
        return totals
            .map { PrecipitationSample(date: $0.key, amount: $0.value, isMeasured: true) }
            .sorted { $0.date < $1.date }
    }

    static func date(from key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Daily `estimates` with every measured day replaced. Open-Meteo stamps days on the other side
    /// of a clock change an hour off midnight, so days are matched by the local day they fall on.
    public static func overlayDays(_ measured: [PrecipitationSample], on estimates: [PrecipitationSample], calendar: Calendar) -> [PrecipitationSample] {
        func onItsDay(_ sample: PrecipitationSample) -> PrecipitationSample {
            var result = sample
            result.date = calendar.startOfDay(for: sample.date.addingTimeInterval(12 * 3600))
            return result
        }
        return overlay(measured.map(onItsDay), on: estimates.map(onItsDay))
    }

    /// `estimates` with every sample that was measured replaced. Snowfall is kept: Stage IV reports
    /// only the liquid amount.
    static func overlay(_ measured: [PrecipitationSample], on estimates: [PrecipitationSample]) -> [PrecipitationSample] {
        var byDate: [Date: PrecipitationSample] = [:]
        for sample in estimates {
            byDate[sample.date] = sample
        }
        for sample in measured {
            var merged = sample
            merged.snowfall = byDate[sample.date]?.snowfall ?? sample.snowfall
            byDate[sample.date] = merged
        }
        return byDate.values.sorted { $0.date < $1.date }
    }
}

extension PrecipitationHistory {
    /// This history with measured amounts in place of estimates. The newest hour or two, which
    /// haven't been analyzed yet, stay estimates.
    public func applying(_ measured: MeasuredRainfall, calendar: Calendar, now: Date) -> PrecipitationHistory {
        let oldest = min(hourly.first?.date ?? now, now.addingTimeInterval(-7 * 24 * 3600))
        let hours = measured.hours.filter { $0.date >= oldest && $0.date.addingTimeInterval(3600) <= now }
        let today = calendar.startOfDay(for: now)
        let oldestDay = calendar.date(byAdding: .day, value: -OpenMeteoClient.historyDays, to: today) ?? today
        let days = measured.dailyTotals(calendar: calendar).filter { $0.date >= oldestDay && $0.date < today }
        return PrecipitationHistory(
            hourly: MeasuredRainfall.overlay(hours, on: hourly),
            daily: MeasuredRainfall.overlayDays(days, on: daily, calendar: calendar)
        )
    }

    /// End of the newest measured hour, when nearly all of the week before it was measured too.
    /// `nil` means the totals are mostly estimates and must not be called measured.
    public var measuredThrough: Date? {
        guard let last = hourly.last(where: { $0.isMeasured == true }) else { return nil }
        let week = hourly.filter { $0.date <= last.date && $0.date > last.date.addingTimeInterval(-7 * 24 * 3600) }
        let measuredCount = week.filter { $0.isMeasured == true }.count
        guard measuredCount * 20 >= week.count * 19 else { return nil }
        return last.date.addingTimeInterval(3600)
    }
}

extension HistoricalDay {
    /// A past day with measured rain in place of the model's. Conditions and temperatures stay.
    func applyingMeasured(hours measuredHours: [PrecipitationSample], total: Double?) -> HistoricalDay {
        guard let total else { return self }
        var day = self
        let amounts = Dictionary(measuredHours.map { ($0.date, $0.amount) }, uniquingKeysWith: { $1 })
        for index in day.hours.indices {
            guard let amount = amounts[day.hours[index].date] else { continue }
            day.hours[index].precipitationAmount = amount
            if amount == 0 {
                day.hours[index].precipitationKind = .none
            } else if day.hours[index].precipitationKind == .none {
                day.hours[index].precipitationKind = day.hours[index].temperature <= 0 ? .snow : .rain
            }
        }
        day.summary?.precipitationAmount = total
        if !day.hours.isEmpty, day.hours.allSatisfy({ amounts[$0.date] != nil }) {
            day.summary?.precipitationHours = Double(day.hours.filter { ($0.precipitationAmount ?? 0) > 0 }.count)
        }
        day.hasMeasuredRainfall = true
        return day
    }
}
