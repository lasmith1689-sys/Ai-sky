import Foundation

/// Picks the one condition that stands for a whole day.
///
/// Open-Meteo's daily weather code is the most severe condition of the day, so one cloudy hour at
/// 3 AM makes a sunny day "Cloudy". This looks at the daylight hours instead, and keeps the
/// reported code only when it describes something that matters: real precipitation or lasting fog.
enum DayCondition {
    static func representative(
        reported: SkyCondition,
        amount: Double?,
        chance: Double?,
        hours: [HourlyForecast]
    ) -> SkyCondition {
        let daytime = hours.filter(\.isDaylight)
        let clouds = daytime.compactMap(\.cloudCover)
        // Too little of the day is known (the last forecast day, polar winter) to overrule the code.
        guard hours.count >= 20, daytime.count >= 6, clouds.count >= 6 else { return reported }

        if reported.isPrecipitation {
            // An unlikely trace doesn't name the day. Past days have no chance, only an amount.
            let matters = chance.map { $0 >= 0.3 || (amount ?? 0) >= 1 } ?? ((amount ?? 1) >= 0.25)
            if matters { return reported }
        } else if reported.family == .fog {
            let foggy = daytime.filter { $0.condition.family == .fog }.count
            if foggy * 3 >= daytime.count { return reported }
        }
        return SkyCondition(wmoCode: 3, cloudCover: clouds.reduce(0, +) / Double(clouds.count))
    }
}
