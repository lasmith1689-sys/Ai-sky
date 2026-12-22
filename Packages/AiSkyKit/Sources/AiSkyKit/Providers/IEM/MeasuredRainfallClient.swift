import Foundation

/// Measured rainfall for the contiguous U.S. from the Iowa Environmental Mesonet (public domain):
///
/// * Hourly NOAA Stage IV: radar corrected by rain gauges on a 4 km grid, usually one to two hours
///   behind. Hours that haven't been analyzed are `null`.
/// * Daily totals from the same analysis after its adjustment to PRISM's gauge network, with the
///   NCEI 1991–2020 station normal for each day.
///
/// The hourly service splits its files by year and has no answer for December 31, so that day comes
/// from the same hours on the Mesonet's 12 km grid.
///
/// The services keep answers for an hour, so asking more often doesn't bring newer numbers.
public struct MeasuredRainfallClient: Sendable {
    public static let hourlyEndpoint = URL(string: "https://mesonet.agron.iastate.edu/json/stage4.py")!
    static let yearEndEndpoint = URL(string: "https://mesonet.agron.iastate.edu/iemre/hourly.py")!
    public static let dailyEndpoint = URL(string: "https://mesonet.agron.iastate.edu/iemre/multiday.py")!
    /// Stage IV starts in 2002; earlier days of the daily product are reanalysis, not measurements.
    public static let firstDay = "2002-01-01"

    typealias Load = @Sendable (URL, TimeInterval) async throws -> Data

    /// The forecast waits for the short requests, and estimates stand in when they're slow.
    static let quick: TimeInterval = 8
    /// Years of days take the service a while, and only Rainfall History waits for them.
    static let patient: TimeInterval = 40

    let load: Load

    public init() {
        load = { try await HTTPClient(timeout: $1).data(from: $0) }
    }

    init(load: @escaping Load) {
        self.load = load
    }

    public static func covers(_ location: WeatherLocation) -> Bool {
        location.isLikelyInUnitedStates
            && GeoMath.isInContiguousUnitedStates(latitude: location.latitude, longitude: location.longitude)
    }

    struct Day: Sendable, Equatable {
        /// "2026-12-21"
        var key: String
        /// mm
        var amount: Double?
        /// 1991–2020 average, mm.
        var normal: Double?
    }

    /// Measured hours of one UTC day.
    func hours(for location: WeatherLocation, utcDay: String, now: Date) async throws -> [PrecipitationSample] {
        let hours = try Self.hours(from: await load(Self.hourlyURL(for: location, utcDay: utcDay), Self.quick))
        guard hours.isEmpty, utcDay.hasSuffix("-12-31") else { return hours }
        // This grid is filled ahead with forecasts, which measured hours replace within an hour or
        // two; take only hours old enough to be measured.
        return try Self.yearEndHours(from: await load(Self.yearEndURL(for: location, utcDay: utcDay), Self.quick))
            .filter { $0.date.addingTimeInterval(3600) <= now.addingTimeInterval(-3 * 3600) }
    }

    /// Daily totals for `first...last` ("2026-12-21"). The service ends at yesterday.
    func days(for location: WeatherLocation, from first: String, to last: String, timeout: TimeInterval) async throws -> [Day] {
        try Self.days(from: await load(Self.dailyURL(for: location, from: first, to: last), timeout))
    }

    // MARK: Requests

    static func hourlyURL(for location: WeatherLocation, utcDay: String) -> URL {
        url(hourlyEndpoint, location, [URLQueryItem(name: "valid", value: utcDay), URLQueryItem(name: "tz", value: "UTC")])
    }

    static func yearEndURL(for location: WeatherLocation, utcDay: String) -> URL {
        url(yearEndEndpoint, location, [URLQueryItem(name: "date", value: utcDay), URLQueryItem(name: "tz", value: "UTC")])
    }

    static func dailyURL(for location: WeatherLocation, from first: String, to last: String) -> URL {
        url(dailyEndpoint, location, [URLQueryItem(name: "sdate", value: first), URLQueryItem(name: "edate", value: last)])
    }

    private static func url(_ endpoint: URL, _ location: WeatherLocation, _ items: [URLQueryItem]) -> URL {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "lat", value: coordinate(location.latitude)),
            URLQueryItem(name: "lon", value: coordinate(location.longitude)),
        ] + items
        return components.url!
    }

    /// About 1 km, finer than either grid.
    private static func coordinate(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: Decoding

    private struct HourlyResponse: Decodable {
        struct Hour: Decodable {
            var end_valid: String
            var precip_in: Double?
        }
        var data: [Hour]
    }

    private struct YearEndResponse: Decodable {
        struct Hour: Decodable {
            /// End of the hour, "2026-12-31T06:00Z".
            var valid_utc: String
            var hourly_precip_in: Double?
        }
        var data: [Hour]
    }

    private struct DailyResponse: Decodable {
        struct Day: Decodable {
            var date: String
            var daily_precip_in: Double?
            var climate_daily_precip_in: Double?
        }
        var data: [Day]
    }

    static func hours(from data: Data) throws -> [PrecipitationSample] {
        let formatter = ISO8601DateFormatter()
        return try decode(HourlyResponse.self, from: data).data.compactMap { hour in
            guard let amount = hour.precip_in, amount >= 0, let end = formatter.date(from: hour.end_valid) else { return nil }
            return PrecipitationSample(date: end.addingTimeInterval(-3600), amount: millimeters(amount), isMeasured: true)
        }
    }

    static func yearEndHours(from data: Data) throws -> [PrecipitationSample] {
        let formatter = ISO8601DateFormatter()
        return try decode(YearEndResponse.self, from: data).data.compactMap { hour in
            // ISO8601DateFormatter needs seconds.
            let stamp = hour.valid_utc.replacingOccurrences(of: "Z", with: ":00Z")
            guard let amount = hour.hourly_precip_in, amount >= 0, let end = formatter.date(from: stamp) else { return nil }
            return PrecipitationSample(date: end.addingTimeInterval(-3600), amount: millimeters(amount), isMeasured: true)
        }
    }

    static func days(from data: Data) throws -> [Day] {
        try decode(DailyResponse.self, from: data).data.map {
            Day(key: $0.date, amount: $0.daily_precip_in.map(millimeters), normal: $0.climate_daily_precip_in.map(millimeters))
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw WeatherServiceError.decoding(String(describing: error))
        }
    }

    /// Rounded so 0.01 in is exactly 0.254 mm, the threshold for a wet day.
    static func millimeters(_ inches: Double) -> Double {
        (inches * 25_400).rounded() / 1000
    }
}
