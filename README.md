# Moto Deck – a personal companion app for the Royal Enfield Himalayan 450

Moto Deck (project name: RideDeck) is an iPhone app (iOS 17+) for the Himalayan 450. It does the jobs of the official Royal Enfield app and adds a garage, a ride log and a document wallet.

**Why it exists:** the official app only keeps navigation on the Tripper dash while the phone screen stays on. That drains the battery and heats the phone. Moto Deck draws the dash picture itself and keeps sending it **with the phone locked in your pocket**. It uses **Google Maps** for the map, search and routes.

> Personal project, not affiliated with Royal Enfield or Google. The dash connection is **experimental** and has not been tested on a bike yet (see [Status](#status)).

---

## Contents

1. [Features](#features)
2. [How to use it](#how-to-use-it)
3. [Install it (no Mac needed)](#install-it-no-mac-needed)
4. [Google Maps API key](#google-maps-api-key)
5. [Will Google charge me?](#will-google-charge-me)
6. [Connect to the Himalayan dash](#connect-to-the-himalayan-dash)
7. [Updating the app without losing data](#updating-the-app-without-losing-data)
8. [Troubleshooting](#troubleshooting)
9. [Status](#status)
10. [For developers](#for-developers)
11. [Licences and safety](#licences-and-safety)

---

## Features

### Navigation
- **Plan on a Google map:**
  - Tap anywhere, or tap a place, to set the destination.
  - Long-press to add stops, drag pins to move them, or search for a place.
  - Map styles: Standard, Dark, Satellite, Terrain, Hybrid. Traffic can be turned on.
  - You see the route, distance and time before you start.
- **Turn-by-turn from Google:**
  - Routes come from the Google Routes API. Two-wheeler routing is used where Google offers it; in Nepal it isn't offered, so the app uses car routing and shows "car route".
  - The app reroutes when you leave the route.
- **Spoken directions:** optional and **off by default**. Turn them on in More → Settings; they play through the phone or your helmet intercom.
- **Google Maps hand-off:** "Record ride + navigate in Google Maps app" records your ride while the Google Maps app does the navigating.

### Himalayan 450 Tripper dash (experimental)
- **Pairing:** the app pairs with the Tripper TFT over the bike's Wi-Fi and streams a 526×300 picture to it.
- **Four dash screens:**
  - Google map with your route: heading-up, and zooms with your speed.
  - Big turn arrow with the distance to the turn.
  - Speed, time and trip stats.
  - Your own pictures.
- **Changing screens:** use the handlebar joystick. Starting navigation switches the dash to the map.
- **Works with the phone locked:**
  - The dash picture is drawn and video-encoded on the phone's CPU, so the screen doesn't need to be on.
  - The map along your route is downloaded when navigation starts and kept for 14 days.

### Riding
- **Ride log:** distance, time, speed and a route sketch. Export GPX or view the ride in Google Maps.
- **Lock-screen stats:** a Live Activity and the Dynamic Island show speed, distance, time and the next turn.
- **Ride Mode:** an optional black screen that saves battery while the app keeps running. Press and hold to exit.
- **Rides without a route:** "Start ride without navigation" just records.

### Garage
- **Maintenance plan:** each item has a km interval and a time interval, and reminds you at whichever comes first.
  - It starts with the items from the Himalayan 450 owner's manual: engine oil, oil filter, spark plug, air filter, coolant, throttle body, clutch cable, brake pads, brake fluid, chain and sprocket, chain lube, tyre pressure and more.
  - The regular service defaults to **5,000 km or 6 months**, whichever comes first. The manual says 10,000 km / 12 months.
  - These are only starting values: tap any item to change its interval. Swipe right on an item to mark it done today.
- **Service history:** date, odometer, workshop, cost and notes. Ticking what was done also resets those items in the maintenance plan.
- **Fuel log:** km/L is calculated between full-tank fills.
- **Expenses and spending summary:** parts, gear, insurance, tax, tolls and more, with totals for the last 6 and 12 months.

### Trips, documents and safety
- **Trip planner:** save trips with stops in order, then use "Ride it now with the dash".
- **Document wallet:**
  - Store your licence, bluebook, insurance and other papers. Add them by camera scan or from photos.
  - Expiry reminders and an optional Face ID lock.
  - Stored only on the phone.
- **SOS:** hold the button to text your Google Maps location to your emergency contacts. There are also one-tap calls to Nepal **Police 100**, **Ambulance 102** and **Traffic 103**.

### Home screen
- **Custom dashboard:** your own header photo, a bike badge, and tiles you choose and reorder ("Customize").

**Privacy:** all your data (rides, garage, documents) is stored only on your iPhone. The only data that leaves the phone is your Google requests (map, search, routes), which go straight to Google with your own key.

---

## How to use it

The app has five tabs: **Home, Ride, Garage, Trips, More**.

### First launch
1. Allow **Location**. Choose "Always" if you want rides and the dash to keep working with the phone locked.
2. Allow **Notifications** for maintenance and document reminders.
3. Go to **More → Settings**, paste your Google API key, and tap **Save and test key**. See [Google Maps API key](#google-maps-api-key).
4. In **Garage**, tap your bike at the top and enter your current **Odometer** reading. Maintenance reminders count from it.

### Navigate somewhere
1. Open the **Ride** tab.
2. Set the destination: tap the map, tap a place, or use **Search a place**. Long-press to add a stop on the way, and drag a pin to move it.
3. Check the distance and time in the card at the bottom.
4. Leave **Show on Himalayan dash** on if you're connected to the bike.
5. Tap **Start navigation**, then lock the phone and put it away.
6. When you arrive, tap **End ride** to save it to your ride history (the clock button at the top right of the Ride tab).

Start navigation while you still have mobile data, so the map for the route can be downloaded.

### Keep the maintenance plan up to date
1. Open **Garage → All maintenance items**.
2. Tap an item to set:
   - **Every … km** and **Or every … days**. Use 0 to ignore one of them.
   - **Last done**: the odometer reading and date of the last service.
3. After a service, swipe right on an item to mark it **Done** today. Or add the visit in **Service history** and tick what was done there.
4. Number fields start empty with a grey "0". Just type the value; if you leave a field empty, it saves 0.

### Log fuel and spending
- **Garage → Fuel log:** add each fill-up. Tick **Filled to the top** on full fills to get accurate km/L.
- **Garage → Other expenses:** parts, gear, insurance and so on. **Spending summary** shows the totals.

### Documents and SOS
- **More → Document wallet:** add a document, scan it with the camera, and set the expiry date to get a reminder.
- **More → Emergency SOS:** add your emergency contacts once. In an emergency, hold the SOS button.

---

## Install it (no Mac needed)

The app is built by GitHub Actions and installed with **Sideloadly** using a free Apple ID.

1. Fork or upload this repository to your GitHub account. A public repository gets Mac build minutes for free.
2. Open the **Actions** tab. Every push to `main` starts the **Build unsigned IPA** workflow. You can also run it by hand with **Run workflow**. It takes about 5–10 minutes.
3. When the run is green, open it and download **RideDeck-ipa-1.0.N**. N is the build number, and a higher number means a newer build. Unzip it to get **RideDeck-1.0.N.ipa**.
4. In **Sideloadly**, drop in the .ipa, enter your Apple ID and press **Start**. Keep **automatic refresh** ticked, because a free Apple ID signs apps for 7 days only.
5. On the iPhone: **Settings → General → VPN & Device Management** → trust your Apple ID. Also turn on **Settings → Privacy & Security → Developer Mode**.

If a build fails (red run), download the **build-errors** artifact. `errors.txt` lists the compile errors.

**Versions:** every build gets its own version, `1.0` plus GitHub's run number (e.g. `1.0.24`). The installed version is shown in **More → Settings → App version**. For a bigger release, change `APP_VERSION` at the top of `.github/workflows/build-ipa.yml` (e.g. to `"1.1"`).

### Or build in Xcode on a Mac
1. Open **RideDeck.xcodeproj** in Xcode 16 or newer.
2. In **Build Settings**, change `BASE_BUNDLE_ID` from `com.yourname.ridedeck` to something of your own.
3. Pick your **Team** under **Signing & Capabilities** for both the **RideDeck** and **RideDeckWidgetsExtension** targets.
4. Connect the iPhone and press **Run**.

If the project won't open, run `xcodegen` in this folder to recreate it from `project.yml`.

---

## Google Maps API key

The app needs **your own** Google Maps Platform key. It is stored in the iPhone Keychain and is never put in the code.

1. Go to <https://console.cloud.google.com> and create a project. A billing account is required, but the free trial works.
2. Go to **APIs & Services → Library** and enable these five APIs:

   | API | Used for |
   |---|---|
   | **Maps SDK for iOS** | the map in the app |
   | **Routes API** | routes and rerouting |
   | **Map Tiles API** | the map on the dash |
   | **Places API (New)** | the search box |
   | **Geocoding API** | names for dropped pins |

3. Go to **APIs & Services → Credentials → Create credentials → API key**.
4. Edit the key, then under **API restrictions** choose **Restrict key** and tick the five APIs above.
   - Optional: also set **Application restrictions → iOS apps** with the **App bundle ID** shown in Moto Deck's Settings. Sideloadly may change the ID from the project's `com.yourname.ridedeck`, so copy it from the app.
5. In Moto Deck, go to **More → Settings**, paste the key and tap **Save and test key**.
   - The test shows ✓ or ✗ for Routes, Places, Geocoding and Map Tiles.
   - Maps SDK for iOS can't be tested this way. If the map in the Ride tab shows roads and labels, it works.

After changing a key that was already saved, close the app fully and reopen it.

---

## Will Google charge me?

For one rider, normally **no**:

- **Enabled APIs cost nothing by themselves.** You pay only per request, and every API has a free monthly amount that resets on the 1st of each month:

  | API | Free each month | Typical use for one rider |
  |---|---|---|
  | Maps SDK for iOS (phone map) | unlimited, free | – |
  | Routes API | 10,000 requests | tens to a few hundred |
  | Map Tiles API (2D) | 100,000 tiles | about 400 tiles per 50 km route, cached for 14 days |
  | Geocoding API | 10,000 | a few per ride |
  | Places API (New) text search | 5,000 | a few per ride |

- **Free trial:** while you're on the free trial and haven't clicked **Upgrade**, Google can't charge you.
- **Extra protection:**
  - Restrict the key to the five APIs, so a copied key can't be used for anything else.
  - Set a **$1 budget alert** in Billing → Budgets & alerts to get an email if anything ever starts to cost money.
  - On a paid account you can also set daily limits under **Google Maps Platform → Quotas**, where Google allows it.

Free amounts and prices are set by Google and can change. See [Google Maps Platform pricing](https://developers.google.com/maps/billing-and-pricing/overview).

---

## Connect to the Himalayan dash

1. On the bike, go to **Settings → Appearance → Screen Type → Digital**, then turn on the dash Wi-Fi. Note its name, e.g. `RE_1234_250101`.
2. In Moto Deck, open **More → Himalayan dash** and type that **exact** Wi-Fi name. The name is part of the pairing handshake.
3. Tap **Run protocol self-test**. Every line should say PASS.
4. In iPhone **Settings → Wi-Fi**, join the dash network. The password is `12345678`.
   - iOS will say "No Internet Connection". That's expected, and mobile data still works for Google.
5. Back in Moto Deck, tap **Connect**.
   - The first time, iOS asks for **Local Network** access. Allow it, tap **Disconnect**, then **Connect** again.
   - The status should go Connecting → Pairing → Connected, and the dash should show the Moto Deck picture.
6. If the picture sits partly outside the round screen, turn on **Show alignment grid** and adjust **Safe-area margin** until the green box fits.

**Dash settings you might need:**

| Setting | When to change it |
|---|---|
| **Video encoder** | **Software** is the default and keeps working with the phone locked. Hardware uses less battery, but iOS stops it when the phone is locked. |
| **Frame rate** / **Video quality** | Lower them if the picture stutters. |
| **Connection** | Automatic tries broadcast first, then direct. Pick one by hand if pairing hangs. |
| **Answer extra dash commands** | Some dash firmware versions need this. |
| **Google map on the dash** | Turn it off to use a plain route sketch without downloading map tiles. |

---

## Updating the app without losing data

- **Install the new .ipa over the old one with Sideloadly.** Check the version number to be sure it's the newer build. Don't delete the app first: deleting it deletes its data.
- **Keep the same bundle ID** in Sideloadly. A different ID installs a second, empty copy of the app.
- **Updates keep your data.** When a new version adds suggested maintenance items, it only adds the ones you don't have. It never removes or renames your items, and items you've edited are left alone.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| The map is grey with no roads, but routes work | Enable **Maps SDK for iOS**. If the key has API restrictions, tick it there as well. Then close the app fully and reopen it. |
| Dropped pins show coordinates instead of a name | Enable the **Geocoding API** for the key. |
| Search finds nothing or shows an error | Enable **Places API (New)** for the key. |
| The dash map is blank but the route line shows | Enable the **Map Tiles API**. Start navigation while you have mobile data. |
| "car route" is shown | Normal in Nepal: Google offers no two-wheeler routing there, so car routing is used. |
| Every Google feature stopped after adding an iOS app restriction | The bundle ID doesn't match. Copy the **App bundle ID** from More → Settings into the key's restriction, or set Application restrictions to None. |
| The dash doesn't show the picture | Check that the SSID is exact and that Local Network access is allowed. Then send the **Dash → Connection log** (share button) together with what the dash showed. |
| Directions are spoken and you don't want them | Turn off More → Settings → **Spoken directions**. |
| The app stopped opening after 7 days | The free Apple ID signing expired. Refresh it in Sideloadly; your data is kept. |

---

## Status

- **Working on the iPhone:**
  - App install and launch.
  - Google map planner with search and dropped-pin names.
  - Routing, ride recording, garage, wallet and SOS.
- **Not yet tested on the bike:**
  - The dash connection.
  - Whether the dash accepts the software-encoded video.
  - Whether the dash keeps working with the phone locked.
- **Next:**
  - First bike test, and fixes based on the connection log.
  - Tune the dash layout for the round screen.
  - Map more turn-arrow types. This needs captures from the official app.

---

## For developers

```
RideDeck/App          app entry, AppModel coordinator (rides + navigation + dash + Live Activity)
RideDeck/Dash         Tripper protocol (K1G), Wi-Fi link, RSA pairing, H.264/RTP video,
                      CPU encoder (SoftH264Core), dash renderer
RideDeck/Navigation   Google Routes / Places / Geocoding / Map Tiles clients, turn-by-turn engine,
                      voice, Google Maps links
RideDeck/Services     settings, location, ride recorder, notifications, Google key check
RideDeck/Models       SwiftData models; maintenance suggestions live in MaintenanceItem.suggestions
RideDeck/Views        all screens (RoutePlannerView = Ride tab, GoogleMapView wraps GMSMapView)
RideDeckWidgets       Live Activity (lock screen + Dynamic Island)
Shared                code used by both targets
Config                Info.plist additions
project.yml           XcodeGen fallback for the Xcode project
```

- **Platform:** iOS 17, SwiftUI, SwiftData, Swift 5 language mode.
- **Dependency:** one Swift package, the [Google Maps SDK for iOS](https://github.com/googlemaps/ios-maps-sdk) (11.x).
- **CI:** builds the shared `RideDeck` scheme in Release with the latest Xcode on `macos-15` (`.github/workflows/build-ipa.yml`).
- **Detailed notes:** see `CLAUDE.md` for the dash protocol, design decisions and history.

---

## Licences and safety

The dash protocol code is a Swift port of [better-dash](https://github.com/OpenMotoDash/better-dash) (Apache 2.0); see `ThirdParty/`. Map data and the Google logo belong to Google and are used through the owner's API key under Google's terms.

Moto Deck isn't affiliated with Royal Enfield or Google. Treat the dash display as a convenience only. Don't rely on it for anything safety-critical, and don't handle the phone while riding.
