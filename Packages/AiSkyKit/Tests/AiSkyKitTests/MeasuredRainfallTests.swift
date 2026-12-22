import Foundation
import XCTest
@testable import AiSkyKit

/// The IEM fixtures hold values the live services returned for Montclair, NJ on December 22, 2026.
final class MeasuredRainfallTests: XCTestCase {
    /// 2026-12-22 13:41 UTC (8:41 AM EST), when the fixtures were read.
    let now = ISO8601DateFormatter().date(from: "2026-12-22T13:41:36Z")!
    let montclair = WeatherLocation(
        id: "montclair", name: "Montclair", subtitle: "NJ", latitude: 40.8259, longitude: -74.209, countryCode: "US"
    )
    var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("aisky-measured-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private var newYork: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func date(_ text: String) -> Date { Self.date(text) }
    private static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        newYork.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// `hour` gives inches for the hour starting at a date, or nil when it wasn't analyzed yet.
    private static func hourlyJSON(_ utcDay: String, _ hour: (Date) -> Double?) -> Data {
        let start = date("\(utcDay)T00:00:00Z")
        let formatter = ISO8601DateFormatter()
        let rows = (1...24).map { index -> String in
            let end = start.addingTimeInterval(Double(index) * 3600)
            let value = hour(end.addingTimeInterval(-3600)).map { "\($0)" } ?? "null"
            return "{\"end_valid\":\"\(formatter.string(from: end))\",\"precip_in\":\(value)}"
        }
        return Data("{\"data\":[\(rows.joined(separator: ","))]}".utf8)
    }

    // MARK: Decoding

    func testHoursNotAnalyzedYetAreMissingRatherThanDry() throws {
        let hours = try MeasuredRainfallClient.hours(from: Fixtures.data("iem-stage4-today"))
        XCTAssertEqual(hours.count, 12, "the 12 null hours are dropped")
        XCTAssertEqual(hours.first?.date, date("2026-12-22T00:00:00Z"), "stamped at the end of the hour")
        XCTAssertEqual(hours.last?.date, date("2026-12-22T11:00:00Z"))
        XCTAssertTrue(hours.allSatisfy { $0.isMeasured == true && $0.amount == 0 })
    }

    func testDailyAmountsAndNormals() throws {
        let days = try MeasuredRainfallClient.days(from: Fixtures.data("iem-multiday"))
        XCTAssertEqual(days.count, 21)
        let storm = try XCTUnwrap(days.first { $0.key == "2026-12-14" })
        XCTAssertEqual(storm.amount ?? 0, 1.96 * 25.4, accuracy: 0.001)
        XCTAssertEqual(storm.normal ?? 0, 0.14 * 25.4, accuracy: 0.001)
        XCTAssertEqual(days.compactMap(\.amount).reduce(0, +) / 25.4, 3.64, accuracy: 0.001)
    }

    func testOneHundredthOfAnInchCountsAsAWetDay() {
        XCTAssertGreaterThanOrEqual(MeasuredRainfallClient.millimeters(0.01), RainfallRecord.measurable)
    }

    func testRequests() {
        let hourly = MeasuredRainfallClient.hourlyURL(for: montclair, utcDay: "2026-12-22")
        XCTAssertEqual(query(hourly, "lat"), "40.83")
        XCTAssertEqual(query(hourly, "lon"), "-74.21")
        XCTAssertEqual(query(hourly, "valid"), "2026-12-22")
        XCTAssertEqual(query(hourly, "tz"), "UTC")
        let daily = MeasuredRainfallClient.dailyURL(for: montclair, from: "2026-11-20", to: "2026-12-22")
        XCTAssertEqual(query(daily, "sdate"), "2026-11-20")
        XCTAssertEqual(query(daily, "edate"), "2026-12-22")
    }

    func testOnlyTheContiguousUnitedStatesIsMeasured() {
        XCTAssertTrue(MeasuredRainfallClient.covers(montclair))
        let toronto = WeatherLocation(id: "t", name: "Toronto", subtitle: "", latitude: 43.65, longitude: -79.38, countryCode: "CA")
        let honolulu = WeatherLocation(id: "h", name: "Honolulu", subtitle: "", latitude: 21.31, longitude: -157.86, countryCode: "US")
        XCTAssertFalse(MeasuredRainfallClient.covers(toronto))
        XCTAssertFalse(MeasuredRainfallClient.covers(honolulu))
    }

    // MARK: December 31

    func testYearEndFallsBackToTheOtherGridWithoutItsForecastHours() async throws {
        let client = MeasuredRainfallClient { url, _ in
            guard url.path.hasSuffix("hourly.py") else { return Data(#"{"data":[]}"#.utf8) }
            let rows = (0..<24).map { String(format: #"{"valid_utc":"2026-12-31T%02d:00Z","hourly_precip_in":0.1}"#, $0) }
            return Data("{\"data\":[\(rows.joined(separator: ","))]}".utf8)
        }
        let during = try await client.hours(for: montclair, utcDay: "2026-12-31", now: date("2026-12-31T15:30:00Z"))
        XCTAssertEqual(during.last?.date, date("2026-12-31T11:00:00Z"), "nothing newer than three hours")
        let after = try await client.hours(for: montclair, utcDay: "2026-12-31", now: date("2027-01-02T00:00:00Z"))
        XCTAssertEqual(after.count, 24)
        let ordinary = try await client.hours(for: montclair, utcDay: "2026-12-30", now: date("2027-01-02T00:00:00Z"))
        XCTAssertTrue(ordinary.isEmpty)
    }

    // MARK: Merging

    /// Estimates say 1 mm every hour for a week; `hours` replace what they cover.
    private func history(measured hours: [PrecipitationSample], daily: [String: Double] = [:]) -> PrecipitationHistory {
        let end = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        let estimates = (1...168).map { PrecipitationSample(date: end.addingTimeInterval(-Double($0) * 3600), amount: 1, snowfall: 0.2) }
        let days = (1...20).map { PrecipitationSample(date: newYork.date(byAdding: .day, value: -$0, to: day(2026, 12, 22))!, amount: 24, snowfall: 4.8) }
        return PrecipitationHistory(hourly: estimates, daily: days)
            .applying(MeasuredRainfall(hours: hours, dailyAmounts: daily), calendar: newYork, now: now)
    }

    private func dryHours(from start: String, to end: String) -> [PrecipitationSample] {
        stride(from: date(start).timeIntervalSince1970, to: date(end).timeIntervalSince1970, by: 3600).map {
            PrecipitationSample(date: Date(timeIntervalSince1970: $0), amount: 0, isMeasured: true)
        }
    }

    func testMeasuredHoursReplaceEstimatesAndTheNewestHourStaysAnEstimate() {
        let result = history(measured: dryHours(from: "2026-12-14T00:00:00Z", to: "2026-12-22T12:00:00Z"))
        XCTAssertEqual(result.hourly.last?.date, date("2026-12-22T12:00:00Z"))
        XCTAssertEqual(result.hourly.last?.amount, 1)
        XCTAssertNil(result.hourly.last?.isMeasured)
        XCTAssertEqual(result.hourly.dropLast().map(\.amount).reduce(0, +), 0)
        XCTAssertEqual(result.hourly.dropLast().last?.snowfall, 0.2, "snowfall still comes from the model")
        XCTAssertEqual(result.measuredThrough, date("2026-12-22T12:00:00Z"))
    }

    func testMostlyEstimatedTotalsAreNotCalledMeasured() {
        let result = history(measured: dryHours(from: "2026-12-22T00:00:00Z", to: "2026-12-22T12:00:00Z"))
        XCTAssertNil(result.measuredThrough)
        XCTAssertNil(history(measured: []).measuredThrough)
    }

    func testAFullyMeasuredDayIsTheSumOfItsLocalHours() {
        var hours = dryHours(from: "2026-12-14T00:00:00Z", to: "2026-12-22T12:00:00Z")
        // 11 PM on the 20th in New York is already the 21st in UTC.
        let index = hours.firstIndex { $0.date == date("2026-12-21T04:00:00Z") }!
        hours[index].amount = 5
        let result = history(measured: hours, daily: ["2026-12-20": 0, "2026-12-21": 5, "2026-12-05": 1.778])
        func amount(_ d: Int) -> Double? { result.daily.first { $0.date == day(2026, 12, d) }?.amount }
        XCTAssertEqual(amount(20), 5, "its own midnight decides")
        XCTAssertEqual(amount(21), 0)
        XCTAssertEqual(amount(5), 1.778, "older days use the daily product")
        XCTAssertEqual(amount(4), 24, "days without a measurement keep the estimate")
    }

    func testDaysAcrossAClockChangeAreReplacedNotDuplicated() {
        // Open-Meteo stamps a July day with December's UTC offset: 05:00Z instead of 04:00Z.
        let estimate = PrecipitationSample(date: date("2026-07-04T05:00:00Z"), amount: 9, snowfall: 0)
        let measured = PrecipitationSample(date: day(2026, 7, 4), amount: 2, isMeasured: true)
        let merged = MeasuredRainfall.overlayDays([measured], on: [estimate], calendar: newYork)
        XCTAssertEqual(merged.map(\.amount), [2])
        var record = RainfallRecord(calendar: newYork)
        record.merge(merged)
        XCTAssertEqual(record.days[day(2026, 7, 4)]?.isMeasured, true)
    }

    func testTotalsReportHowFarTheyAreMeasured() {
        var snapshot = SampleData.snapshot(now: now, location: montclair)
        snapshot.timeZoneIdentifier = "America/New_York"
        XCTAssertNil(PrecipitationTotals.compute(for: snapshot, now: now).measuredThrough)
        snapshot.precipitationHistory = history(measured: dryHours(from: "2026-12-14T00:00:00Z", to: "2026-12-22T12:00:00Z"))
        let totals = PrecipitationTotals.compute(for: snapshot, now: now)
        XCTAssertEqual(totals.measuredThrough, date("2026-12-22T12:00:00Z"))
        XCTAssertEqual(totals.past24Hours ?? 0, 1, accuracy: 0.001, "only the unmeasured hour is estimated")
    }

    func testSamplesSavedBeforeThisVersionStillDecode() throws {
        let old = Data(#"{"date":0,"amount":1.5,"snowfall":0}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(PrecipitationSample.self, from: old).isMeasured)
    }

    // MARK: Store

    private actor Requests {
        var urls: [URL] = []
        func add(_ url: URL) { urls.append(url) }
        func count(_ suffix: String) -> Int { urls.filter { $0.path.hasSuffix(suffix) }.count }
    }

    private func makeStore(_ requests: Requests, failing: Bool = false) -> MeasuredRainfallStore {
        let current = now
        let daily = try? Fixtures.data("iem-multiday")
        let json: @Sendable (String) -> Data = { utcDay in
            Self.hourlyJSON(utcDay) { $0.addingTimeInterval(3600) <= current.addingTimeInterval(-3600) ? 0.01 : nil }
        }
        return MeasuredRainfallStore(client: MeasuredRainfallClient { url, _ in
            await requests.add(url)
            if failing { throw URLError(.timedOut) }
            if url.path.hasSuffix("multiday.py") { return daily ?? Data() }
            let day = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "valid" }?.value
            return json(day ?? "")
        }, directory: directory)
    }

    func testStoreAsksOncePerDayThenOnlyForDaysThatCanChange() async throws {
        let requests = Requests()
        let store = makeStore(requests)
        let first = await store.rainfall(for: montclair, now: now)
        XCTAssertEqual(first?.dailyAmounts.count, 21)
        XCTAssertGreaterThan(first?.hours.count ?? 0, 168)
        var count = await requests.count("stage4.py")
        XCTAssertEqual(count, MeasuredRainfallStore.hourlyDays)

        _ = await store.rainfall(for: montclair, now: now.addingTimeInterval(300))
        count = await requests.count("stage4.py")
        XCTAssertEqual(count, MeasuredRainfallStore.hourlyDays, "nothing is stale after five minutes")

        _ = await store.rainfall(for: montclair, now: now.addingTimeInterval(31 * 60))
        count = await requests.count("stage4.py")
        XCTAssertEqual(count, MeasuredRainfallStore.hourlyDays + 1, "only today's hours can be new")
        count = await requests.count("multiday.py")
        XCTAssertEqual(count, 1)
    }

    func testAnotherProcessReusesTheHoursOnDisk() async {
        _ = await makeStore(Requests()).rainfall(for: montclair, now: now)
        let widget = Requests()
        _ = await makeStore(widget).rainfall(for: montclair, now: now.addingTimeInterval(60))
        let count = await widget.count("stage4.py")
        XCTAssertEqual(count, 0)
    }

    func testFailuresKeepEstimatesAndPauseTheService() async {
        let requests = Requests()
        let store = makeStore(requests, failing: true)
        let result = await store.rainfall(for: montclair, now: now)
        XCTAssertNil(result)
        let before = await requests.urls.count
        _ = await store.rainfall(for: montclair, now: now.addingTimeInterval(60))
        let during = await requests.urls.count
        XCTAssertEqual(during, before)
        _ = await store.rainfall(for: montclair, now: now.addingTimeInterval(11 * 60))
        let after = await requests.urls.count
        XCTAssertGreaterThan(after, before)
    }

    func testPlacesWithoutMeasurementsAreNeverAskedFor() async {
        let requests = Requests()
        let london = WeatherLocation(id: "l", name: "London", subtitle: "", latitude: 51.5, longitude: -0.12, countryCode: "GB")
        let result = await makeStore(requests).rainfall(for: london, now: now)
        XCTAssertNil(result)
        let count = await requests.urls.count
        XCTAssertEqual(count, 0)
    }

    func testTheSameDayHasOneTotalEverywhere() async throws {
        let store = makeStore(Requests())
        let measured = await store.rainfall(for: montclair, now: now)
        let rainfall = try XCTUnwrap(measured)
        let onTheCard = rainfall.dailyTotals(calendar: newYork)
        let inHistory = await store.dailyTotals(for: montclair, range: day(2026, 12, 1)...day(2026, 12, 22), calendar: newYork, now: now)
        XCTAssertEqual(inHistory.count, 21, "today isn't a finished day")
        for sample in inHistory {
            XCTAssertEqual(onTheCard.first { $0.date == sample.date }?.amount ?? -1, sample.amount, accuracy: 0.0001)
        }
    }
}

final class DayConditionTests: XCTestCase {
    private func hours(cloud: (Int) -> Double, condition: SkyCondition = .cloudy) -> [HourlyForecast] {
        (0..<24).map { hour in
            var forecast = HourlyForecast(
                date: Date(timeIntervalSince1970: Double(hour) * 3600), condition: condition,
                isDaylight: (7..<18).contains(hour), temperature: 15
            )
            forecast.cloudCover = cloud(hour)
            return forecast
        }
    }

    /// The day in CI's October 20 screenshots: a "Cloudy" icon above "Clear throughout the day."
    func testACloudyNightDoesNotMakeASunnyDayCloudy() {
        let sunny = hours { $0 < 5 ? 1 : 0.05 }
        XCTAssertEqual(DayCondition.representative(reported: .cloudy, amount: 0, chance: 0, hours: sunny), .clear)
        let gray = hours { _ in 0.95 }
        XCTAssertEqual(DayCondition.representative(reported: .cloudy, amount: 0, chance: 0, hours: gray), .cloudy)
    }

    func testRealRainIsKeptAndATraceIsNot() {
        let clear = hours { _ in 0.05 }
        XCTAssertEqual(DayCondition.representative(reported: .rain, amount: 3, chance: 0.2, hours: clear), .rain)
        XCTAssertEqual(DayCondition.representative(reported: .thunderstorms, amount: 0.1, chance: 0.4, hours: clear), .thunderstorms)
        XCTAssertEqual(DayCondition.representative(reported: .drizzle, amount: 0.1, chance: 0.1, hours: clear), .clear)
        XCTAssertEqual(DayCondition.representative(reported: .rain, amount: nil, chance: nil, hours: clear), .rain)
        // CI's December 22 screenshot: "Drizzle" and 20% above "Mostly cloudy throughout the day."
        let gray = hours { _ in 0.8 }
        XCTAssertEqual(DayCondition.representative(reported: .drizzle, amount: 0.5, chance: 0.2, hours: gray), .mostlyCloudy)
        XCTAssertEqual(DayCondition.representative(reported: .drizzle, amount: 0.5, chance: nil, hours: gray), .drizzle)
    }

    func testMorningFogDoesNotNameTheDay() {
        var brief = hours { _ in 0.3 }
        brief[7].condition = .fog
        XCTAssertEqual(DayCondition.representative(reported: .fog, amount: 0, chance: 0, hours: brief), .mostlyClear)
        let lasting = hours(cloud: { _ in 1 }, condition: .fog)
        XCTAssertEqual(DayCondition.representative(reported: .fog, amount: 0, chance: 0, hours: lasting), .fog)
    }

    func testAPartlyKnownDayKeepsTheReportedCondition() {
        let morning = Array(hours { _ in 0.05 }.prefix(12))
        XCTAssertEqual(DayCondition.representative(reported: .cloudy, amount: 0, chance: 0, hours: morning), .cloudy)
    }
}
