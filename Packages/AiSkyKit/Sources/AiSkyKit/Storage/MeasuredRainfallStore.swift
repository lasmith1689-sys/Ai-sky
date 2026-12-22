import Foundation

/// Fetches and caches measured rainfall. Every failure is silent: callers keep their estimates.
public actor MeasuredRainfallStore {
    public static let shared = MeasuredRainfallStore(
        directory: SharedStore.shared.cachesDirectory.appendingPathComponent("Measured", isDirectory: true)
    )

    /// UTC days of hourly data to keep: a full week plus the partial days at both ends.
    static let hourlyDays = 9
    /// How long to leave the service alone after it fails.
    static let backoff: TimeInterval = 10 * 60
    static let dailyMaxAge: TimeInterval = 3 * 3600

    struct CachedDay: Codable {
        var fetchedAt: Date
        var hours: [PrecipitationSample]
    }

    private struct CachedRange {
        var first: String
        var last: String
        var fetchedAt: Date
        var days: [MeasuredRainfallClient.Day]
    }

    private let client: MeasuredRainfallClient
    private let directory: URL
    /// By place, then by UTC day.
    private var hourly: [String: [String: CachedDay]] = [:]
    private var daily: [String: [CachedRange]] = [:]
    private var failedAt: Date?

    public init(client: MeasuredRainfallClient = MeasuredRainfallClient(), directory: URL) {
        self.client = client
        self.directory = directory
    }

    // MARK: Forecast screen and widgets

    /// The past week by the hour and the past month by the day, or `nil` where nothing is measured.
    public func rainfall(for location: WeatherLocation, now: Date = Date()) async -> MeasuredRainfall? {
        guard MeasuredRainfallClient.covers(location) else { return nil }
        let first = Self.utcDay(now.addingTimeInterval(-Double(OpenMeteoClient.historyDays + 2) * 86_400))
        async let measuredHours = self.recentHours(for: location, now: now)
        async let measuredDays = self.days(for: location, from: first, to: Self.utcDay(now), now: now, timeout: MeasuredRainfallClient.quick)
        let result = MeasuredRainfall(hours: await measuredHours, dailyAmounts: Self.amounts(await measuredDays))
        return result.isEmpty ? nil : result
    }

    // MARK: Rainfall history and Time Machine

    /// Measured totals for the local days in `range`, up to yesterday. The same day has the same
    /// total here and on the forecast screen.
    public func dailyTotals(
        for location: WeatherLocation,
        range: ClosedRange<Date>,
        calendar: Calendar,
        now: Date = Date()
    ) async -> [PrecipitationSample] {
        guard MeasuredRainfallClient.covers(location) else { return [] }
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return [] }
        let first = max(WeatherHistoryClient.dayString(range.lowerBound, calendar: calendar), MeasuredRainfallClient.firstDay)
        let last = WeatherHistoryClient.dayString(min(range.upperBound, yesterday), calendar: calendar)
        guard first <= last else { return [] }
        async let measuredDays = self.days(for: location, from: first, to: last, now: now, timeout: MeasuredRainfallClient.patient)
        var measured = MeasuredRainfall()
        if range.upperBound > now.addingTimeInterval(-Double(Self.hourlyDays) * 86_400) {
            measured.hours = await recentHours(for: location, now: now)
        }
        measured.dailyAmounts = Self.amounts(await measuredDays)
        return measured.dailyTotals(calendar: calendar).filter { $0.date >= range.lowerBound && $0.date <= min(range.upperBound, yesterday) }
    }

    /// Measured hours in `start..<end`.
    func hours(for location: WeatherLocation, from start: Date, to end: Date, now: Date = Date()) async -> [PrecipitationSample] {
        guard MeasuredRainfallClient.covers(location) else { return [] }
        if start > now.addingTimeInterval(-Double(Self.hourlyDays - 1) * 86_400) {
            return await recentHours(for: location, now: now).filter { $0.date >= start && $0.date < end }
        }
        var samples: [PrecipitationSample] = []
        for day in Self.utcDays(from: start, to: end) {
            samples += (try? await client.hours(for: location, utcDay: day, now: now)) ?? []
        }
        return samples.filter { $0.date >= start && $0.date < end }
    }

    /// NCEI 1991–2020 station normals.
    func normals(for location: WeatherLocation) async throws -> PrecipitationNormals {
        guard MeasuredRainfallClient.covers(location) else { throw WeatherServiceError.noData }
        // Any leap year: it has a normal for every calendar day.
        let days = try await client.days(for: location, from: "2024-01-01", to: "2024-12-31", timeout: MeasuredRainfallClient.patient)
        let means = days.map(\.normal)
        guard means.count == 366, means.compactMap({ $0 }).count >= 360 else { throw WeatherServiceError.noData }
        return PrecipitationNormals(
            dailyMeans: PrecipitationNormals.smoothed(means, radius: 7),
            firstYear: 1991,
            lastYear: 2020,
            isStationBased: true
        )
    }

    // MARK: Hours

    /// Every measured hour of the past week or so. Days that fail to refresh keep their last answer.
    func recentHours(for location: WeatherLocation, now: Date) async -> [PrecipitationSample] {
        let key = WeatherHistoryStore.coordinateKey(location)
        let wanted = Self.utcDays(from: now.addingTimeInterval(-Double(Self.hourlyDays - 1) * 86_400), to: now)
        let cached = cachedHours(key)
        let stale: [String] = isPaused(now) ? [] : wanted.filter { day in
            guard let entry = cached[day] else { return true }
            return !(0..<Self.maxAge(ofUTCDay: day, now: now)).contains(now.timeIntervalSince(entry.fetchedAt))
        }
        if !stale.isEmpty {
            let client = self.client
            let fetched = await withTaskGroup(of: (String, [PrecipitationSample]?).self) { group in
                for day in stale {
                    group.addTask { (day, try? await client.hours(for: location, utcDay: day, now: now)) }
                }
                var result: [String: [PrecipitationSample]] = [:]
                for await (day, hours) in group {
                    if let hours { result[day] = hours }
                }
                return result
            }
            if fetched.isEmpty {
                recordFailure(now)
            } else {
                failedAt = nil
                var days = cachedHours(key)
                for (day, hours) in fetched {
                    days[day] = CachedDay(fetchedAt: now, hours: hours)
                }
                hourly[key] = days.filter { wanted.contains($0.key) }
                save(key)
            }
        }
        let days = cachedHours(key)
        return wanted.flatMap { days[$0]?.hours ?? [] }
    }

    /// New hours arrive through the day; a finished day is corrected with gauge reports over the
    /// next days.
    static func maxAge(ofUTCDay day: String, now: Date) -> TimeInterval {
        guard let start = MeasuredRainfall.date(from: day, calendar: utc) else { return 0 }
        let sinceEnd = now.timeIntervalSince(start) - 86_400
        if sinceEnd < 3 * 3600 { return 30 * 60 }
        if sinceEnd < 3 * 86_400 { return 6 * 3600 }
        return 24 * 3600
    }

    // MARK: Days

    private func days(for location: WeatherLocation, from first: String, to last: String, now: Date, timeout: TimeInterval) async -> [MeasuredRainfallClient.Day] {
        let key = WeatherHistoryStore.coordinateKey(location)
        let fresh = daily[key, default: []].filter { (0..<Self.dailyMaxAge).contains(now.timeIntervalSince($0.fetchedAt)) }
        if let hit = fresh.first(where: { $0.first <= first && $0.last >= last }) {
            return hit.days.filter { $0.key >= first && $0.key <= last }
        }
        guard !isPaused(now) else { return [] }
        do {
            let days = try await client.days(for: location, from: first, to: last, timeout: timeout)
            daily[key] = Array((fresh + [CachedRange(first: first, last: last, fetchedAt: now, days: days)]).suffix(6))
            return days
        } catch {
            return []
        }
    }

    private static func amounts(_ days: [MeasuredRainfallClient.Day]) -> [String: Double] {
        var amounts: [String: Double] = [:]
        for day in days {
            if let amount = day.amount { amounts[day.key] = amount }
        }
        return amounts
    }

    // MARK: Backoff

    private func isPaused(_ now: Date) -> Bool {
        // A failure dated after `now` means the clock moved back; don't wait for it to catch up.
        failedAt.map { (0..<Self.backoff).contains(now.timeIntervalSince($0)) } ?? false
    }

    private func recordFailure(_ now: Date) {
        // iOS ending a background refresh says nothing about the service.
        if !Task.isCancelled { failedAt = now }
    }

    // MARK: Disk

    private func file(_ key: String) -> URL { directory.appendingPathComponent("hours-\(key).json") }

    private func cachedHours(_ key: String) -> [String: CachedDay] {
        if let days = hourly[key] { return days }
        guard let data = try? Data(contentsOf: file(key)),
              let days = try? JSONDecoder().decode([String: CachedDay].self, from: data) else {
            return [:]
        }
        hourly[key] = days
        return days
    }

    private func save(_ key: String) {
        guard let days = hourly[key], let data = try? JSONEncoder().encode(days) else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: .atomic)
        // Places visited once shouldn't pile up.
        let files = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, Date().timeIntervalSince(modified) > 14 * 86_400 {
                try? manager.removeItem(at: file)
            }
        }
    }

    // MARK: UTC days

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    static func utcDay(_ date: Date) -> String {
        WeatherHistoryClient.dayString(date, calendar: utc)
    }

    static func utcDays(from start: Date, to end: Date) -> [String] {
        var days: [String] = []
        var day = utc.startOfDay(for: start)
        while day <= end {
            days.append(utcDay(day))
            day = day.addingTimeInterval(86_400)
        }
        return days
    }
}
