# Ai Sky

A Dark Sky–style weather app for iPhone, with Precip-style rainfall tracking, radar, air quality, and Home Screen + Lock Screen widgets.

## Features

**Forecast** (swipe between your places)
- Current temperature, **feels-like (real feel)** with an explanation ("Humidity is making it feel warmer"), today's high/low
- **Next hour, minute by minute**: Dark Sky's precipitation graph with LIGHT / MED / HEAVY guides and plain-English summaries like *"Light rain starting in 12 min, stopping 25 min later."*
- Next 48 hours: a condition-colored timeline with sunrise/sunset, rain chances, and charts for temperature, feels-like, precipitation, wind, UV, and humidity
- 10-day forecast with temperature range bars and a weekly summary; tap any day for its hourly charts and stats
- **Precipitation (Precip-style)**: rain totals for the past hour, 24 hours, 7 days, and 30 days; today so far; the next hour, 24 hours, and 7 days; when it last rained; a 3-week daily rainfall chart
- **Air quality**: US EPA or European AQI, the main pollutant, health advice, a 5-day outlook, PM2.5/PM10/O₃/NO₂/SO₂/CO readings, and pollen where it's available
- Details: humidity and dew point, wind with a compass and gusts, UV index with sun-protection hours, sunrise/sunset arc, pressure trend, visibility, cloud cover, and moon phase
- Government weather alerts (NWS for U.S. places, or worldwide with Apple Weather)

**Rainfall history** (Precip-style; tap *Rainfall History* on the Precipitation card)
- Totals for the past 7 days, 30 days, this month, this year, 12 months, or **any date range back to 1940**
- Compared with the **1991–2020 normal** for the same days, and with the same days last year
- Daily, weekly, or monthly bars with normal markers, and a running-total chart against normal
- Wet days, the wettest day, and the longest dry spell. Tap any wet day to see it hour by hour.

**Time Machine** (Dark Sky-style; tap *Time Machine* on the 10-day forecast)
- The weather on **any date since 1940**, or up to two weeks ahead: conditions, high/low, feels-like, hourly temperature, precipitation, and wind, humidity, sunrise/sunset, and moon phase
- Step day by day, pick a date, or jump to this day 1, 10, 25, or 50 years ago

**Radar** (its own tab)
- Animated precipitation radar with play/pause, a timeline scrubber, and a color legend
- High-resolution **NOAA NEXRAD** over the contiguous U.S. and **RainViewer** everywhere else (chosen automatically, or pick one)
- **Forecast radar** over the contiguous U.S.: the past 50 minutes of NEXRAD, then the NOAA **HRRR** model's forecast reflectivity every 15 minutes for the next 2 hours. The timeline marks *Now*; forecast frames are in the rain color and labeled *Forecast · 30 min*.
- Fast: one radar layer draws the current frame from decoded tiles in memory, the tiles you're looking at load first, the other frames prefetch once the map settles, and playback waits for a frame's tiles instead of flashing an empty map. Each segment of the timeline fills in as its frame finishes loading.
- Your saved places are pinned with their current temperatures. Tap a pin to open its forecast.
- **Touch and hold anywhere on the map** to see that spot's rainfall history or open it in the Time Machine, or to save it to your places.

**Location library**
- Save **up to 20 places** (your current location doesn't count toward the 20). Search by city, address, ZIP code, or landmark.
- Reorder, rename ("Home", "Cabin"), and delete places. The list shows each place's current conditions and local time.

**Widgets** (each widget can show your current location or any saved place)

| Widget | Home Screen | Lock Screen |
|---|---|---|
| Conditions | small, medium, large | circular (temp gauge), rectangular, inline |
| Next Hour | small, medium | rectangular (with minute graph), inline |
| Air Quality | small | circular (AQI gauge), rectangular, inline |
| Rainfall | small, medium | rectangular |
| My Places | medium (3 places), large (6 places) | Not available |

**Notifications (optional)**: "Rain starting soon" and severe-weather alerts for the places you choose.

## Looks

Pick one of six looks in **Settings > Look**. They show the same forecast and features (the headline or yesterday comparison, the next hour with its rate and resolution, 48 hours with conditions and sunrise and sunset, the week in a sentence and 10 days), each with its own layout for the top of the forecast and its own tab bar. Editorial and Horizon open on fewer hours and expand to all 48. Everything else (radar, places, settings, sheets, charts) follows the look's colors, type and surfaces, and so do the widgets.

| Look | Page | Type | Signature |
|---|---|---|---|
| **Instrument** (default) | Graphite | Barlow, Barlow Condensed | A 270° range dial with an orange needle, flat bordered panels, condensed caps labels, cobalt for rain |
| **Liquid** | Condition sky | SF Pro | Liquid Glass cards and the system Liquid Glass tab bar; the Apple-style option |
| **Obsidian** | True black | Geist, Geist Mono | Hairline rules instead of cards, a huge ultralight temperature, one accent that only means rain |
| **Editorial** | Warm paper | Newsreader, Instrument Sans | A serif headline sentence ("Rain arrives in eighteen minutes and is gone by ten past four."), table-like hours |
| **Horizon** | Deep navy | Manrope | The next 12 hours (up to 48) as a vertical ribbon: condition bands, a temperature curve, sunset marker, rain chances |
| **Chroma '74** | Cream | Bricolage Grotesque, DM Mono | Big color blocks, a retro stripe, color-coded hour tiles and a pill tab bar |

Instrument and Obsidian read times as a 24-hour clock, like their mockups.

Liquid's glass follows the sky: each card gets a sheen under its content, sized from that sky so white text keeps at least 4.5:1 (7:1 by design), deep blue on clear and partly cloudy skies and black on gray ones (clouds, fog, rain, snow, storms). Over the bright clouds of a blue day sky, a soft glow in a deeper shade of the sky's own top color sits behind the hero so its small text keeps 4.5:1. See `LiquidGlass` in AiSkyKit; the smoke test captures Liquid on each kind of sky (`liquid-sky-*`).

**Fonts.** All bundled typefaces are under the SIL Open Font License 1.1; their licenses are in `Fonts/Licenses/` and in the app under **Settings > About > Typefaces and Licenses**. The files in `Fonts/` are static instances cut from the Google Fonts variable fonts (only the weights and optical sizes the looks use), so every face has a fixed PostScript name. The app registers them with `UIAppFonts`; the widget extension bundles a subset (see `LookFonts.widget`). Debug builds log any face that doesn't resolve, and the CI smoke test fails on it.

**Adding a look**
1. Add a case to `Look` (`Packages/AiSkyKit/Sources/AiSkyKit/Settings/Look.swift`) and its `LookTokens` in `UI/LookTokens.swift`: colors, faces, surface style, radii, spacing.
2. Bundle any new fonts in `Fonts/` with their license, list them in `LookFonts.all` (and `LookFonts.widget` if widgets use them), add them to both targets' resources in the Xcode project and to `UIAppFonts` in `Config/AiSky-Info.plist` (and the widget's plist).
3. Create `AiSky/Looks/<Name>/` with the hero, next hour, hourly and daily views, and add them to the switches in `ForecastView.swift` (`LookHero`, `LookNextHour`, `LookHourly`, `LookDaily`), plus a tab bar in `LookChrome.swift` and a preview in `LookPicker.swift`.
4. Add the id to the look loop in `.github/scripts/smoke-test.sh`; CI then publishes its screenshots to the `ci-screenshots` branch.

## What you need

> **No Mac?** GitHub can build Ai Sky for you and deliver it through Apple's TestFlight app. This
> needs the paid Apple Developer Program ($99/year). Follow **[TESTFLIGHT.md](TESTFLIGHT.md)**
> instead of the steps below.

- A **Mac with Xcode 16 or newer** (Xcode 26 recommended)
- An **iPhone running iOS 17 or newer**
- An **Apple ID**. A free one works. The paid [Apple Developer Program](https://developer.apple.com/programs/) ($99/year) is recommended: apps you install with a free Apple ID expire after 7 days, and only paid accounts can turn on Apple Weather (see below).

## Put it on your iPhone

1. **Get the code.** In Terminal, run:
   ```sh
   git clone https://github.com/lasmith1689-sys/Ai-sky.git
   cd Ai-sky
   open AiSky.xcodeproj
   ```
2. **Set your signing info.** In Xcode, open `Config/Shared.xcconfig`:
   - `AISKY_BUNDLE_ID_PREFIX`: change it if Xcode says the bundle identifier isn't available. Any unique reverse-DNS name works, for example `com.yourname`.
   - `DEVELOPMENT_TEAM`: your Team ID. You can also leave it blank and choose your team for **both** the `AiSky` and `AiSkyWidgetsExtension` targets under *Signing & Capabilities*.
3. **Prepare your iPhone.** Connect it with a cable, or use the same Wi-Fi network after you've paired it once. Then turn on **Settings ▸ Privacy & Security ▸ Developer Mode** and restart when asked.
4. In Xcode's toolbar, choose the **AiSky** scheme and your iPhone, then press **Run** (⌘R).
5. **Free Apple ID only:** the first launch shows "Untrusted Developer". Go to **Settings ▸ General ▸ VPN & Device Management**, tap your Apple ID, and tap **Trust**.
6. In the app, allow location access, or search for places in the **Locations** tab.

### Add widgets
- **Home Screen:** touch and hold an empty area, tap **Edit ▸ Add Widget**, and search for **Ai Sky**. To choose which place a widget shows, touch and hold the widget and tap **Edit Widget**.
- **Lock Screen:** touch and hold the Lock Screen, tap **Customize ▸ Lock Screen**, tap the widget area, and choose **Ai Sky**.

## Turn on Apple Weather (optional, recommended)

Apple Weather is the service Dark Sky became after Apple bought it. It adds **true minute-by-minute rain forecasts** and **worldwide government alerts**. It needs a paid Apple Developer Program membership.

1. In `Config/Shared.xcconfig`, set `AISKY_ENABLE_WEATHERKIT = YES`.
2. Sign in at [developer.apple.com ▸ Certificates, Identifiers & Profiles ▸ Identifiers](https://developer.apple.com/account/resources/identifiers/list) and open your app's identifier (for example `com.lasmith1689.AiSky`). Xcode creates it the first time you run the app. Turn on **WeatherKit** on the **Capabilities** tab *and* on the **App Services** tab, then save.
3. Run the app again. Apple can take about 30 minutes to activate WeatherKit for a new app. Until then the app uses Open-Meteo and shows a note at the bottom of the forecast.

You can switch sources any time in **Settings ▸ Weather Data ▸ Forecast Source**. Without WeatherKit, the next-hour graph uses Open-Meteo's 15-minute data; in the U.S. that comes from NOAA's HRRR model.

## Where the data comes from

| Data | Source | Notes |
|---|---|---|
| Forecasts, feels-like, 15-minute precipitation, rainfall history | [Open-Meteo](https://open-meteo.com/) | Free, no API key, CC BY 4.0, for non-commercial use |
| Minute-by-minute forecasts, alerts (optional) | Apple Weather (WeatherKit) | Paid developer account |
| Measured rainfall (contiguous U.S.) | NOAA Stage IV (radar corrected by rain gauges) via [Iowa Environmental Mesonet](https://mesonet.agron.iastate.edu/api/) | Hourly for the past week, one to two hours behind; daily back to 2002. Replaces the model estimates on the forecast, in widgets, Rainfall History and the Time Machine. Normals there are NCEI 1991–2020 station normals |
| Air quality and pollen | Open-Meteo (Copernicus CAMS models) | Pollen covers Europe only |
| Weather history (Time Machine, rainfall history, normals) | Open-Meteo [forecast](https://open-meteo.com/en/docs) (last 3 months) and [historical](https://open-meteo.com/en/docs/historical-weather-api) APIs (ERA5, ERA5-Land, ECMWF IFS reanalysis) | 1940 onwards; values are averages over a 9–25 km grid, not a local station's readings |
| U.S. alerts | [National Weather Service](https://www.weather.gov/) | Used when Apple Weather is off |
| Radar (U.S.) | NOAA NEXRAD mosaic via [Iowa Environmental Mesonet](https://mesonet.agron.iastate.edu/ogc/) | Updated every 5 minutes, past 50 minutes. Each frame is requested by its own UTC time (`ridge::USCOMP-N0Q-YYYYMMDDHHMI`), so cached tiles are never stale |
| Forecast radar (U.S.) | NOAA HRRR simulated reflectivity via [Iowa Environmental Mesonet](https://mesonet.agron.iastate.edu/GIS/model.phtml) | Every 15 minutes, next 2 hours, from the newest run the IEM has processed (about 2 hours after the run starts); skipped if that run is over 6 hours old |
| Radar (worldwide) | [RainViewer](https://www.rainviewer.com/api.html) | Free tier since January 2026: past 2 hours, no forecast, native zoom up to 7 (the app enlarges tiles when you zoom in further), 100 requests a minute, personal use |

Known limits:
- **Background alerts are best-effort.** iOS decides how often apps refresh in the background (usually every 15–60 minutes), so a "rain soon" alert can arrive late. Keep **Background App Refresh** on for Ai Sky.
- **Widgets refresh roughly every 20–60 minutes**, as iOS allows. They reuse the app's latest forecast when it's recent, and otherwise download fresh data from Open-Meteo. The app itself fetches a new forecast whenever you open it (unless the one on screen is under a minute old), and every 5 minutes while it stays open; the time at the top reads "Updating…" until the new forecast arrives.
- **Past rainfall totals are measured only in the contiguous U.S.**, and the newest hour or two there are still estimates. Elsewhere, before 2002, or when the Mesonet is unreachable, they come from weather models and reanalysis; the card then says *Estimated*. Even measured totals are averages over about 4–12 km, so your own gauge can differ.
- **Normals are downloaded once per place** (30 years of daily data, about 150 KB) and kept on your phone.

## Project layout

```
AiSky.xcodeproj          Xcode project (app + widget extension + shared package)
Config/                  Shared.xcconfig (bundle ID, team, WeatherKit switch), Info.plists, entitlements
AiSky/                   The iOS app (SwiftUI)
  State/                 App state, weather cache, location + search
  Services/              Background refresh, notifications
  Views/                 Forecast, Radar, Locations, Settings screens
  Looks/                 The six looks: shared chrome and each look's forecast sections
  Debug/                 Debug-only widget gallery the CI smoke test photographs
Fonts/                   Bundled typefaces (static instances) and their OFL licenses
AiSkyWidgets/            WidgetKit extension (Home Screen + Lock Screen widgets, timelines)
WidgetViews/             The widgets' views and entries, built into the extension and the app
Packages/AiSkyKit/       Shared Swift package: models, API clients, caching, summaries, charts
  Tests/                 Unit tests with sample API responses
```

## Tests

```sh
swift test --package-path Packages/AiSkyKit
```

GitHub Actions runs these tests on every push, builds the app and widgets for the iOS Simulator, and runs the tests there too. The **TestFlight** workflow also builds the App Store version on every push, and uploads it to TestFlight once the App Store Connect secrets from [TESTFLIGHT.md](TESTFLIGHT.md) are added.

## Troubleshooting

- **"Failed to register bundle identifier" or "No profiles for…"**: change `AISKY_BUNDLE_ID_PREFIX` in `Config/Shared.xcconfig` to something unique, and make sure a team is selected for both targets.
- **Widgets don't list your saved places**: the app and the widget extension must share the same App Group. It's derived automatically from `AISKY_BUNDLE_ID_PREFIX`, so if you changed bundle IDs by hand in Xcode, change them back or keep the prefixes matching.
- **"Apple Weather was unavailable" note**: WeatherKit isn't enabled for your App ID yet (see above), or it's still activating.
- **The app stopped opening after a week**: that's how free Apple ID installs work. Run it from Xcode again, or join the Apple Developer Program.
