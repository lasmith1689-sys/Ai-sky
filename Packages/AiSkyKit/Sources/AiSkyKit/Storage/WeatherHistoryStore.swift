import Foundation

/// Fetches and caches rainfall history, climate normals and Time Machine days.
///
/// In the contiguous U.S., rain since 2002 is measured (see ``MeasuredRainfallStore``) and normals
/// come from weather stations; elsewhere, and whenever that fails, both are Open-Meteo's estimates.
///
/// Normals never change, so they are kept on disk; daily totals and days are kept in memory.
public actor WeatherHistoryStore {
    public static let shared = WeatherHistoryStore(
        directory: SharedStore.shared.cachesDirectory.appendingPathComponent("History", isDirectory: true)
    )

    /// Recent daily totals can still be revised, so refetch after a while.
    static let dailyMaxAge: TimeInterval = 3 * 3600
    /// Days at least this old are final; newer ones (and forecasts) expire.
    static let settledAge: TimeInterval = 3 * 24 * 3600
    static let recentDayMaxAge: TimeInterval = 30 * 60

    private struct CachedRange {
        var range: ClosedRange<Date>
        var fetchedAt: Date
        var samples: [PrecipitationSample]
    }

    private let client: WeatherHistoryClient
    private let measured: MeasuredRainfallStore
    private let directory: URL
    private var ranges: [String: [CachedRange]] = [:]
    private var normals: [String: PrecipitationNormals] = [:]
    private var days: [String: (fetchedAt: Date, day: HistoricalDay)] = [:]

    public init(client: WeatherHistoryClient = WeatherHistoryClient(), measured: MeasuredRainfallStore = .shared, directory: URL) {
        self.client = client
        self.measured = measured
        self.directory = directory
    }

    /// Daily precipitation totals for the local days in `range`.
    public func dailyPrecipitation(
        for location: WeatherLocation,
        range: ClosedRange<Date>,
        calendar: Calendar,
        now: Date = Date()
    ) async throws -> [PrecipitationSample] {
        let key = Self.coordinateKey(location)
        if let cached = ranges[key]?.first(where: {
            $0.range.contains(range.lowerBound) && $0.range.contains(range.upperBound)
                && now.timeIntervalSince($0.fetchedAt) < Self.dailyMaxAge
        }) {
            return cached.samples.filter { range.contains($0.date) }
        }
        let client = self.client
        async let measuredTotals = measured.dailyTotals(for: location, range: range, calendar: calendar, now: now)
        async let estimatedTotals = capture {
            try await client.dailyPrecipitation(
                latitude: location.latitude,
                longitude: location.longitude,
                from: range.lowerBound,
                to: range.upperBound,
                calendar: calendar,
                today: now
            )
        }
        let measurements = await measuredTotals
        let samples: [PrecipitationSample]
        switch await estimatedTotals {
        case .success(let estimates):
            samples = MeasuredRainfall.overlayDays(measurements, on: estimates, calendar: calendar)
        case .failure(let error):
            // Measurements alone will do when they cover the whole range.
            let days = calendar.dateComponents([.day], from: range.lowerBound, to: range.upperBound).day ?? 0
            guard !measurements.isEmpty, measurements.count >= days else { throw error }
            samples = measurements
        }
        var entries = ranges[key, default: []].filter { now.timeIntervalSince($0.fetchedAt) < Self.dailyMaxAge }
        entries.append(CachedRange(range: range, fetchedAt: now, samples: samples))
        ranges[key] = Array(entries.suffix(6))
        return samples
    }

    /// 1991–2020 normals, from disk when available.
    public func precipitationNormals(for location: WeatherLocation) async throws -> PrecipitationNormals {
        let key = Self.coordinateKey(location)
        if let cached = normals[key] {
            return cached
        }
        if MeasuredRainfallClient.covers(location) {
            let file = directory.appendingPathComponent("normals-station-\(key).json")
            if let data = try? Data(contentsOf: file),
               let stored = try? JSONDecoder().decode(PrecipitationNormals.self, from: data) {
                normals[key] = stored
                return stored
            }
            if let fetched = try? await measured.normals(for: location) {
                normals[key] = fetched
                save(fetched, to: file)
                return fetched
            }
            // Fall back to reanalysis without remembering it in memory, so the next visit asks again.
            return try await reanalysisNormals(for: location, key: key)
        }
        let fetched = try await reanalysisNormals(for: location, key: key)
        normals[key] = fetched
        return fetched
    }

    private func reanalysisNormals(for location: WeatherLocation, key: String) async throws -> PrecipitationNormals {
        let file = directory.appendingPathComponent("normals-\(key).json")
        if let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode(PrecipitationNormals.self, from: data) {
            return stored
        }
        let fetched = try await client.precipitationNormals(latitude: location.latitude, longitude: location.longitude)
        save(fetched, to: file)
        return fetched
    }

    private func save(_ normals: PrecipitationNormals, to file: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(normals) {
            try? data.write(to: file, options: .atomic)
        }
    }

    /// One day of weather for the Time Machine.
    public func day(
        for location: WeatherLocation,
        date: Date,
        calendar: Calendar,
        now: Date = Date()
    ) async throws -> HistoricalDay {
        let dayStart = calendar.startOfDay(for: date)
        let key = "\(Self.coordinateKey(location))-\(WeatherHistoryClient.dayString(dayStart, calendar: calendar))"
        if let cached = days[key] {
            let settled = now.timeIntervalSince(dayStart) > Self.settledAge
            if settled || now.timeIntervalSince(cached.fetchedAt) < Self.recentDayMaxAge {
                return cached.day
            }
        }
        var day = try await client.day(for: location, date: dayStart, calendar: calendar, today: now)
        if !day.isForecast, !day.isToday, let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) {
            let total = await measured.dailyTotals(for: location, range: dayStart...dayStart, calendar: calendar, now: now).first
            if let total {
                let hours = await measured.hours(for: location, from: dayStart, to: dayEnd, now: now)
                day = day.applyingMeasured(hours: hours, total: total.amount)
            }
        }
        if days.count > 60 {
            days.removeAll()
        }
        days[key] = (now, day)
        return day
    }

    /// About 1 km: close enough to share cached history between nearby coordinates.
    static func coordinateKey(_ location: WeatherLocation) -> String {
        String(format: "%.2f_%.2f", locale: Locale(identifier: "en_US_POSIX"), location.latitude, location.longitude)
    }
}
