# RideDeck – project notes for Claude

Personal iPhone companion app for a **Royal Enfield Himalayan 450**, built for one rider in Nepal (Kathmandu, UTC+05:45). Not affiliated with Royal Enfield. Replaces the official RE app's features the owner cares about, without its "screen must stay on during navigation" problem.

## How it gets built and installed
- The owner develops on Windows/VS Code without relying on a local Mac build. **Builds run on GitHub Actions** (`.github/workflows/build-ipa.yml`, `macos-15`, latest Xcode), producing an **unsigned `RideDeck.ipa`** artifact.
- Installed with **Sideloadly** using a **free Apple ID** (7-day signing; Sideloadly's automatic refresh keeps it alive). No paid developer account → no special entitlements (no multicast, no App Groups, no push).
- **Versioning:** the workflow sets `MARKETING_VERSION` = `APP_VERSION` (workflow env, "1.0") + `.` + `github.run_number` and `CURRENT_PROJECT_VERSION` = run number, so the artifact is `RideDeck-ipa-1.0.N` containing `RideDeck-1.0.N.ipa`. The app shows it in Settings → App version. The pbxproj still says 1.0 / 1 (local builds).
- Failed builds upload a `build-errors` artifact (`errors.txt`, `build.log`). Ask the owner for `errors.txt` when a build fails.
- Repo: github.com/devendrapali/ride-deck (public).
- The code was written without a compiler. When changing code, be careful with braces (a stray `}` broke one build) and with YAML (a `: ` inside a plain scalar broke the workflow).
- The workflow builds the shared scheme `RideDeck` (`xcshareddata/xcschemes/RideDeck.xcscheme`) with `-derivedDataPath build/DerivedData`; needed because of the Swift package below. The .app is at `build/DerivedData/Build/Products/Release-iphoneos/`.
- **Local checks on the owner's Mac** (Command Line Tools only, no iOS SDK): the app type-checks against Mac Catalyst (`-target arm64-apple-ios17.0-macabi`, `-Fsystem $SDK/System/iOSSupport/System/Library/Frameworks`, `-I $SDK/System/iOSSupport/usr/lib/swift`) with a stub `GoogleMaps` module. SwiftData macros aren't available there, so strip `@Model`/`@Query` in a scratch copy. `SoftH264Core.swift` is pure Swift: test it with swiftc + ffmpeg (decoded output must equal the encoder's reconstruction bit-exactly).
- CI builds **Release (-O, whole-module)** with Xcode 26, whose type checker gives up on long arithmetic inside nested closures ("unable to type-check this expression in reasonable time" broke build 12ab825 in `SoftH264Core.loadBGRA`). Keep hot math in small static helpers with explicit types, and check locally with `-O -Xfrontend -warn-long-expression-type-checking=100 -Xfrontend -warn-long-function-bodies=100`.

## Project layout
- `RideDeck.xcodeproj` – hand-written, objectVersion 77, uses **file-system synchronized folders**: new `.swift` files dropped into `RideDeck/`, `Shared/` or `RideDeckWidgets/` are picked up automatically. Don't add per-file entries.
- `project.yml` – XcodeGen fallback that recreates the project.
- Swift package: **Google Maps SDK for iOS** (`github.com/googlemaps/ios-maps-sdk`, product `GoogleMaps`, up to next major from 11.0.0; 11.x needs iOS 17). Added by hand in the pbxproj (XCRemoteSwiftPackageReference + product dependency + Frameworks build file) and in project.yml.
- `Config/App-Info.plist`, `Config/Widgets-Info.plist` – merged with generated Info.plist (`GENERATE_INFOPLIST_FILE = YES`).
- Targets: **RideDeck** (app, iOS 17, Swift 5 language mode, portrait, iPhone only) and **RideDeckWidgetsExtension** (Live Activity). `BASE_BUNDLE_ID` build setting = `com.yourname.ridedeck`; widget = `$(BASE_BUNDLE_ID).widgets`.
- `RideDeck/App` – `RideDeckApp` (root TabView: Home, Ride, Garage, Trips, More) and `AppModel` (coordinator: recorder + navigation + dash + Live Activity, 1 Hz tick).
- `RideDeck/Models/Models.swift` – SwiftData: Bike, Ride (track as JSON in external storage), MaintenanceItem, ServiceRecord, FuelEntry, Expense, Trip, DocumentItem, DashImage, EmergencyContact.
- `RideDeck/Services` – AppSettings (UserDefaults keys in `SettingsKey`, Google key in Keychain, `Fmt` formatting), LocationService (shared CLLocationManager, background updates), RideRecorder, NotificationService.
- `RideDeck/Navigation` – RoutesAPI (Google **Routes API** `computeRoutes`, `X-Goog-FieldMask`, `X-Ios-Bundle-Identifier` header; `PlannedRoute` carries query `stops` + friendly `names`), NavigationEngine (snaps GPS to the polyline, next maneuver, off-route → reroute; reuses a fresh preview route via `preplanned`), VoiceGuide (AVSpeech, ducks music), GoogleMapsLink (hand-off URLs), PlacesAPI (Places API (New) text search + Geocoding reverse geocode, REST), MapTiles (`MapTileStore`: Google **Map Tiles API** 2D roadmap tiles, dark style, session token in UserDefaults, cache in Caches/MapTiles/dark-v1, purged after 14 days; prefetches a corridor at z15+z16 when a route is set).
- `RideDeck/Dash` – the Himalayan dash connection (see below).
- `RideDeck/Views` – all SwiftUI screens. Ride tab = `RoutePlannerView` (Google map: tap/POI tap = destination, long-press = add stop, drag pins, search, route preview, Start navigation); also used as a sheet during a ride. `GoogleMapView` wraps `GMSMapView`; `MapsSDK.configureIfPossible()` gives the key to the SDK once per launch (RideDeckApp.init, Settings, planner). `Common.swift` has shared helpers (PhotoPickerButton, StatBox, DecimalField, DocumentScanner, MessageComposer, GPX export, TrackSketch).
- `ThirdParty/` – Apache-2.0 notice + licence for better-dash. Keep these.

## Owner's requirements (agreed)
1. Himalayan 450 Tripper dash connection like the official app.
2. Ride log, service/maintenance tracker, fuel & spending, trip planning, customizable dashboard with own images.
3. Navigation must not need the phone screen on (battery/heat) – **the dash must keep working with the phone locked** (the main reason for the app). **Use Google for maps/routing only** – no Apple Maps/MapKit/CLGeocoder. Owner approved (2026-12-17) the Google map planner and a Google map on the dash; the key needs Routes API, Maps SDK for iOS, Map Tiles API, Places API (New), Geocoding API.
4. Extras chosen: document wallet with expiry reminders, lock-screen ride stats (Live Activity), maintenance reminders, emergency SOS (Nepal: Police 100, Ambulance 102, Traffic 103).
5. Dash screens: Google map with route (`DashScreen.routeSketch`, titled "Map"; heading-up, zoom 15–16.8 by speed, needs Google attribution drawn), turn arrow + distance, speed/time/trip stats, own images. Starting navigation switches the dash to the map.

## Dash connection (experimental, NOT yet tested on the bike)
Swift port of **better-dash** (github.com/OpenMotoDash/better-dash, Apache-2.0) – read its README/`tripper_app_like_nav.py` for protocol details.
- Phone joins the dash Wi-Fi (`RE_xxxx`, password `12345678`); dash at `192.168.1.1`.
- Control: UDP out to port 2000, listen on 2002. "K1G " packets with a rolling sequence byte after the magic and a length prefix (`K1GProtocol.swift`).
- Pairing: dash sends RSA modulus (07 00) + exponent (07 03); phone replies with RSA-PKCS1(SSID ‖ random 32-byte AES key) = 128 bytes. **SSID must match exactly** – the user types it in Dash settings (reading the SSID needs an entitlement a free account may not have).
- Then: nav context, empty lists, route card ×4, `q3c.g` projection heartbeat at the frame rate, `q3c.z2` start nav, 1 Hz active-nav TLVs (maneuver always `0x0B` "continue" – only known code), 1 Hz heartbeat (0044) + metadata (0030), ack `09 06 … 55` with L2, joystick events `09 00 00 01 {13 right,14 left,15 down,18 click}` acked and used to switch screens.
- Video: 526×300 H.264 Baseline 4.1, CAVLC, ~4 fps, keyframe every second. Two encoders behind `DashVideoEncoder` (`DashVideo.swift`), chosen by `SettingsKey.dashEncoder`: **software (default)** = `SoftH264Core` (pure Swift CPU encoder: SPS/PPS byte-identical to VideoToolbox's `27420029ab404213f568`/`28ce3c80`, POC type 0, one slice, deblocking off, IDR = all Intra 4×4, P = P_Skip + Intra 4×4, simple QP rate control, ~250–500 kbit/s) – works with the phone locked; **hardware** = VideoToolbox (~200 kbit/s), which iOS stops while locked. RTP to dash port 5000, payload type 96, single-NAL or FU-A only (no STAP-A); on IDR send one compound payload `SPS + 00000001 + PPS + 00000001 + IDR`; SPS constraint byte forced to `0x00`.
- iOS specifics: sockets bound to `en0` (IP_BOUND_IF=25). Mode "auto" tries broadcast `192.168.1.255` like the Mac code and falls back to unicast if iOS blocks broadcast (free accounts can't get the multicast entitlement). First connect triggers the Local Network permission prompt – reconnect after allowing.
- Locked phone: the app keeps running in the background thanks to background location updates during a ride/navigation; rendering (CoreGraphics + cached tiles) and the software encoder only need CPU. Ride Mode (black screen) still exists but is optional.
- Diagnostics: Dash screen → "Run protocol self-test" (compares packet bytes with the Python reference) and "Connection log" (shareable). Ask the owner for this log when debugging the dash.
- `DashLink` threading: control sends are lock-protected; the receive thread handles packets directly (an earlier queue-based design deadlocked during pairing – don't reintroduce `queue.sync` on the receive path).

## Google routing notes
- Owner's key works. **Two-wheeler routing isn't offered in Nepal**: Google returns 200 with no routes. `RoutesAPI.computeRoute` falls back to `DRIVE` on HTTP 400 *and* on empty results (`RoutesAPIError.noRoute`).
- Routes API Basic SKU (TRAFFIC_UNAWARE), polyline HIGH_QUALITY, waypoints accept addresses or "lat, lng".

## Status / next steps
- App installs and runs without crashing on the owner's iPhone.
- Pending: first CI build of the map planner + Maps SDK package; first real test of the dash connection on the bike (get the connection log) – including whether the dash accepts the software-encoded stream and keeps going with the phone locked; tune dash layout/safe-area for the round TFT; then polish.
- Ideas not built yet: mapping more dash maneuver codes (needs captures from the official app); motion-compensated P-frames in SoftH264Core if bitrate is a problem.
- Reference repos the owner shared: github.com/devendrapali/better-dash (protocol, tile-map idea) and github.com/devendrapali/open-dash (no dash code any more – it removed all dash/projection features).

## History (what was done and why)
- **2026-12-17 – dash test plan.** Gave the owner a step-by-step bike test: self-test first (all PASS), clear log, join `RE_xxxx`, exact SSID, allow Local Network then reconnect, watch Connecting → Pairing → Connected, check Frames sent / joystick / safe-area grid, share the Connection log. Not run yet.
- **2026-12-17 – map planner + Google map on the dash + locked-phone video** (uncommitted at the end of the session; owner was asked about pushing a branch to run CI).
  - Why the CPU encoder: the official RE app needs the screen on, and iOS usually stops VideoToolbox while the phone is locked. The fix is not "casting a map view" (a GMSMapView can't render in the background) but drawing the dash picture with CoreGraphics from cached Google tiles and encoding it with `SoftH264Core` on the CPU.
  - Verified locally: encoder output decodes bit-exactly in ffmpeg and Apple's decoder (QP 0–51); SPS/PPS match VideoToolbox byte-for-byte; dash map frames rendered via Catalyst and checked (heading-up rotation correct); full app type-checks (Catalyst + GoogleMaps stub); GoogleMaps calls checked against the real 11.4.0 headers.
  - Not verified: the GitHub Actions build (workflow changed from `-target` to the shared scheme), and everything on the bike.
  - Test harnesses lived in the session scratchpad (gone). To recreate the encoder test: encode synthetic BGRA frames with `SoftH264Core`, write Annex B (SPS, PPS, slices), decode with `ffmpeg -f rawvideo -pix_fmt yuv420p`, and compare with `recY/recU/recV` cropped to 526×300.
  - Owner action needed: enable Maps SDK for iOS, Map Tiles API, Places API (New), Geocoding API on the key (and add them to its API restrictions).
- **2026-12-17 – first test of the map build.** App runs; routing and route line work, but the planner map was grey (no roads/labels) and dropped pins showed raw coordinates → key had Routes API only (Maps SDK for iOS and Geocoding not enabled). Added `GoogleKeyCheck` (Settings → "Save and test key" now also checks Places, Geocoding and Map Tiles; Maps SDK for iOS can't be probed). Owner didn't want voice on by default: `voiceGuidance` now defaults to **off**.
- **2026-12-17 – maintenance list from the manual + number fields.** Owner's workshop services every **5,000 km / 6 months** (manual: 10,000 km / 12 months) – use the owner's figure. `MaintenanceItem.suggestions` (Models.swift) holds the suggested items (from the manual's Periodical maintenance table, pp. 122–127, at `~/Documents/My Custom iOS App/Ride Deck/royal-enfield-new-himalayan-450-owners-manual-uk-english.pdf`); they are only starting values, editable per item. Existing installs get missing items once via `suggestionsVersion` (UserDefaults `maintenanceSuggestionsVersion`), matched by name, nothing removed; untouched old default intervals are moved to the new ones. To add suggestions later: append to the list and bump `suggestionsVersion`. `DecimalField` (Common.swift) is text-based: 0 shows as a placeholder, focus selects all, empty saves 0.
