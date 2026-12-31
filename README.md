# Moto Deck

**Turn-by-turn Google navigation on the Royal Enfield Himalayan 450 Tripper dash, with your phone locked in your pocket.**

Moto Deck is a free, open-source iPhone app (iOS 17+) for motorcyclists. On a Royal Enfield Himalayan 450 it shows the route, turns and a live Google map on the bike's round TFT dash, and unlike the official app it doesn't need the phone screen to stay on. On any motorcycle, with or without the dash, it keeps your rides, maintenance plan, fuel and spending, trips (including offline trips for places without signal), documents and emergency contacts in one place.

> **Unofficial app.** Moto Deck is an independent hobby project. It is not made, endorsed or supported by Royal Enfield, Google or Apple. The dash connection is experimental and based on a reverse-engineered protocol. You use the app at your own risk; read the [Disclaimer](#disclaimer) before you ride.

<p>
<b>Developer:</b> <a href="https://devendrapali.com.np/">Devendra Pali</a> ·
<a href="https://github.com/devendrapali/">GitHub</a> ·
<a href="https://github.com/devendrapali/moto-deck/issues">Report a problem</a> ·
<a href="https://buymeacoffee.com/devendrapali">☕ Buy me a coffee</a>
</p>

---

## Screenshots

<table>
<tr>
<td><img src="screenshots/01-home.jpg" width="200" alt="Home screen"></td>
<td><img src="screenshots/02-planner.jpg" width="200" alt="Route planner with Google Maps"></td>
<td><img src="screenshots/04-dash.jpg" width="200" alt="Dash screen"></td>
<td><img src="screenshots/05-garage.jpg" width="200" alt="Garage and service reminders"></td>
</tr>
<tr>
<td><img src="screenshots/06-spending.jpg" width="200" alt="Fuel and spending"></td>
<td><img src="screenshots/08-rideCard.jpg" width="200" alt="Shareable ride card"></td>
<td><img src="screenshots/10-wallet.jpg" width="200" alt="Document wallet"></td>
<td><img src="screenshots/11-sos.jpg" width="200" alt="Emergency SOS"></td>
</tr>
</table>

<sub>Screenshots from the app's demo mode with made-up data.</sub>

---

## Contents

1. [Why Moto Deck](#why-moto-deck)
2. [Features](#features)
3. [What you need](#what-you-need)
4. [Install](#install)
5. [Set up your Google Maps API key](#set-up-your-google-maps-api-key)
6. [Will Google charge me?](#will-google-charge-me)
7. [Connect to the Himalayan dash](#connect-to-the-himalayan-dash)
8. [Using the app](#using-the-app)
9. [Updating without losing data](#updating-without-losing-data)
10. [Troubleshooting](#troubleshooting)
11. [Project status](#project-status)
12. [Privacy](#privacy)
13. [Disclaimer](#disclaimer)
14. [Licence and credits](#licence-and-credits)
15. [For developers](#for-developers)
16. [Developer and support](#developer-and-support)

---

## Why Moto Deck

The official Royal Enfield app only keeps navigation running on the Tripper dash while the phone screen stays on. On a long ride that drains the battery and heats up the phone.

Moto Deck draws the dash picture itself, encodes the video on the phone's CPU and keeps sending it **while the phone is locked**. It uses **Google Maps** for the map, place search and routes.

---

## Features

### Navigation

- **Plan on a Google map:**
  - Tap anywhere, or tap a place, to set the destination.
  - Long-press to add stops, drag pins to move them, or search for a place.
  - Map styles: Standard, Dark, Satellite, Terrain, Hybrid, with optional traffic.
  - See the route, distance and time before you start.
- **Open places from the Google Maps app:** in Google Maps, tap **Share** and pick **Moto Deck**. The place opens in the planner, ready to navigate. Shared directions with several stops keep every stop, in order. You can also paste a Google Maps link into the search box.
- **Saved places:** save as many places as you like (Home, Office, a favourite café…). Tap one to see the route, then start navigation.
- **Offline trips:** save a trip's route (and the dash map along it) while you have signal, and get turn-by-turn in the mountains without signal. Guidance picks up wherever you join the route.
- **Turn-by-turn directions:** routes come from the Google Routes API. The app reroutes when you leave the route.
- **Spoken directions:** optional and off by default. They play through the phone or your helmet intercom.
- **Google Maps hand-off:** record your ride in Moto Deck while the Google Maps app does the navigating.

### Himalayan 450 Tripper dash (experimental)

- Pairs with the Tripper TFT over the bike's Wi-Fi and streams a picture to it.
- **Dash screens**, switched with the handlebar joystick:
  - Google map with your route: heading-up, zooming with your speed. Small boxes at the bottom right show your altitude and arrival time.
  - Your own photos with a caption. Pinch and drag each one so the right part shows on the round screen, put them in the order you like, and choose where the caption goes (**More → Himalayan dash → What the dash shows**, pick My images, then **My images options**).
  - Ride stats you choose: one big item and up to six small ones from speed, trip, ride time, average and top speed, phone time and battery, fuel range, altitude, climb, distance and arrival time, next stop, odometer and next service (**More → Himalayan dash → What the dash shows**, pick Ride stats, then **Ride stats options**).
  - Big turn arrow with the distance to the turn.
- **Greeting on connect:** for a few seconds after connecting, the dash shows "Good morning" by the clock or your own words, with a name, over a picture you choose (**More → Himalayan dash → What the dash shows → Greeting on connect**).
- **Screens on / off:** switch off the dash screens you don't use, and the joystick skips them.
- **Nearest fuel station:** when the dash's fuel range falls to your low fuel limit, the map shows the nearest station, its straight-line distance and an arrow pointing to it (needs mobile data and a few Google place searches).
- **Day and night map:** the dash map can follow sunrise and sunset, like the bike's own auto light/dark mode, or stay dark or light.
- **Works with the phone locked:** the map along your route is downloaded when navigation starts and kept for 14 days.
- **Auto-reconnect** if the link drops, and a dated connection log for every ride to help with troubleshooting.
- **Fuel range:** the range the dash shows appears on the Home screen (**Fuel range (dash)** tile) and in More → Himalayan dash, with a notification when it falls below a limit you choose (40 km by default).

### Riding

- **Ride log:** distance, time, speeds and the track on a Google map with start and finish pins. Export as GPX.
- **Elevation:** a height profile for every ride, with highest and lowest point, climb and descent.
- **Ride card:** a ready-to-share picture of a ride (route, numbers, height profile, your photo) for Instagram, WhatsApp and the like.
- **Lock-screen stats:** a Live Activity and the Dynamic Island show speed, distance, time and the next turn.
- **Ride Mode:** an optional black screen that saves battery while the app keeps working.

### Garage

- **Maintenance plan** with km and time intervals and reminders. It starts with the items from the Himalayan 450 owner's manual; every interval can be changed.
- **Service history:** date, odometer, workshop, cost and notes.
- **Fuel log** with km/L between full-tank fills.
- **Expenses and spending summary** for the last 6 and 12 months.

### Trips, documents and safety

- **Trip planner:** save multi-stop trips and ride them later. Save a route straight from the planner (**Save as trip**) and see it on a map with its stops, distance and riding time.
- **Document wallet:** licence, bluebook, insurance and more, with expiry reminders and an optional Face ID lock.
- **Emergency SOS:** hold the button to text your Google Maps location to your emergency contacts. One-tap emergency calls; Nepal's numbers (Police 100, Ambulance 102, Traffic Police 103) are set by default and can be changed to any country's.

### Also

- **Backup and restore:** all your data in one file you keep in iCloud Drive, Google Drive or anywhere else. Automatic backups on the phone (daily, weekly or monthly), and a reminder to save a copy somewhere else.
- **Custom home screen:** your own header photo, rider and bike name, a bike badge and tiles you choose.
- **Any motorcycle:** bike name, model, tank size, maintenance items and intervals are all editable. Without a Tripper dash, turn off **Settings → Royal Enfield Tripper dash** to hide the dash parts.
- **Google usage screen:** see how many paid Google requests the app has made this month against Google's free monthly amounts.

---

## What you need

- An **iPhone with iOS 17 or later**.
- A **Royal Enfield Himalayan 450** with the Tripper TFT dash, if you want the dash features. Everything else works on any motorcycle; turn off **More → Settings → Royal Enfield Tripper dash** if you don't have one.
- A **Google Maps Platform API key** of your own (free for normal use, see [below](#will-google-charge-me)).
- A computer with **Sideloadly** and an **Apple ID** to install the app. Moto Deck isn't on the App Store.

---

## Install

### Option A: GitHub build + Sideloadly (no Mac needed)

1. **Fork** this repository to your own GitHub account. Public repositories get the Mac build minutes for free.
2. Open the **Actions** tab of your fork and enable workflows if asked. Every push to `main` runs **Build unsigned IPA**; you can also start it with **Run workflow**. It takes about 5–10 minutes.
3. When the run is green, open it and download the **MotoDeck-ipa-1.0.N** artifact. A higher N is a newer build. Unzip it to get **MotoDeck-1.0.N.ipa**.
4. In **Sideloadly**, drop in the .ipa, enter your Apple ID and press **Start**.
   - Keep **automatic refresh** turned on: apps signed with a free Apple ID stop opening after 7 days unless refreshed.
   - The app contains three parts (app, lock-screen widget, share extension). A free Apple ID allows a limited number of app IDs per week, so avoid installing many different apps in the same week.
5. On the iPhone:
   - **Settings → General → VPN & Device Management** → trust your Apple ID.
   - **Settings → Privacy & Security → Developer Mode** → on, then restart when asked.

If a build fails, download the **build-errors** artifact from the run; `errors.txt` lists the errors.

### Option B: Xcode on a Mac

1. Open **RideDeck.xcodeproj** in Xcode 16 or newer.
2. In **Build Settings**, change `BASE_BUNDLE_ID` from `com.yourname.ridedeck` to your own ID.
3. Under **Signing & Capabilities**, choose your **Team** for all three targets: **RideDeck**, **RideDeckWidgetsExtension** and **RideDeckShareExtension**.
4. Connect the iPhone and press **Run**.

If the project won't open, run `xcodegen` in the project folder to recreate it from `project.yml`.

**The installed version** is shown in **More → Settings → App version** (for example `1.0.24`, where 24 is the GitHub build number).

---

## Set up your Google Maps API key

Moto Deck uses **your own** Google key, so you stay in control of it and of any costs. The key is stored in the iPhone Keychain.

1. Go to <https://console.cloud.google.com> and create a project. Google asks for a billing account; the free trial works.
2. In **APIs & Services → Library**, enable these five APIs:

   | API                  | Used for               |
   | -------------------- | ---------------------- |
   | **Maps SDK for iOS** | the maps in the app    |
   | **Routes API**       | routes and rerouting   |
   | **Map Tiles API**    | the map on the dash    |
   | **Places API (New)** | place search           |
   | **Geocoding API**    | names for dropped pins |

3. In **APIs & Services → Credentials**, choose **Create credentials → API key**.
4. Edit the key. Under **API restrictions**, choose **Restrict key** and tick the five APIs above.
   - Optional: under **Application restrictions → iOS apps**, add the **App bundle ID** shown in Moto Deck's Settings. Sideloadly may change the ID, so copy it from the app.
5. In Moto Deck, open **More → Settings**, paste the key and tap **Save and test key**.
   - You'll see ✓ or ✗ for Routes, Places, Geocoding and Map Tiles.
   - Maps SDK for iOS can't be tested this way: if the map in the Ride tab shows roads and labels, it works.

After replacing a saved key, close the app fully and open it again.

---

## Will Google charge me?

For one rider, normally **no**. Enabling the APIs costs nothing; Google charges per request, and each API has a free amount every month:

| API                                | Free each month\* | Typical use for one rider                     |
| ---------------------------------- | ----------------- | --------------------------------------------- |
| Maps SDK for iOS (maps in the app) | unlimited         | –                                             |
| Routes API                         | 10,000 requests   | tens to a few hundred                         |
| Map Tiles API (2D)                 | 100,000 tiles     | about 400 per 50 km route, cached for 14 days |
| Geocoding API                      | 10,000 requests   | a few per ride                                |
| Places API (New) text search       | 5,000 requests    | a few per ride                                |

\* From Google's March 2025 price list. Free amounts and prices are set by Google and can change; see [Google Maps Platform pricing](https://developers.google.com/maps/billing-and-pricing/overview).

- **Check your usage:** **More → Settings → Google usage this month** shows what this phone has used against the free amounts. It's an estimate from this phone only; Google Cloud Console has the real figures.
- **Traffic on the dash** (off by default) also uses map tiles, usually a few hundred per hour of riding (more at higher speeds). It stops by itself for the month when 80,000 map tiles have been used, so the rest stays free for the map.
- **Free trial:** while you're on the free trial and haven't upgraded, Google can't charge you.
- **Extra protection:** restrict the key to the five APIs, and set a **$1 budget alert** in **Billing → Budgets & alerts** so you get an email if anything ever starts to cost money.

You are responsible for your Google account, your key and any charges.

---

## Connect to the Himalayan dash

1. On the bike, go to **Settings → Appearance → Screen Type → Digital**, then turn on the dash Wi-Fi. Note its exact name, for example `RE_1234_250101`.
2. In Moto Deck, open **More → Himalayan dash** and type that **exact** Wi-Fi name. It's part of the pairing handshake.
3. Optional: tap **Run protocol self-test**. Every line should say PASS.
4. In iPhone **Settings → Wi-Fi**, join the dash network (password `12345678`). iOS will say "No Internet Connection"; that's expected, and mobile data still works for Google.
5. Back in Moto Deck, tap **Connect**.
   - The first time, iOS asks for **Local Network** access. Allow it, then tap **Disconnect** and **Connect** again.
   - The status goes Connecting → Pairing → Connected, and the dash shows the Moto Deck picture.
6. If anything sits outside the round screen, turn on **Show alignment grid** and adjust **Safe-area margin**.

**Dash settings:**

| Setting                          | When to change it                                                                                                                                                   |
| -------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Map look**                     | Auto follows sunrise and sunset; or choose Dark or Light.                                                                                                           |
| **Show traffic on the dash**     | Off by default. Draws Google's live traffic colours over the dash map; needs mobile data. Without signal the colours disappear and the normal map stays.            |
| **Advanced → Video encoder**     | **Software** (default) keeps working with the phone locked. Hardware uses less battery, but iOS stops it when the phone is locked.                                  |
| **Frame rate / Video quality**   | Lower them if the picture stutters.                                                                                                                                 |
| **Advanced → Connection**        | Automatic uses a direct connection. Try Broadcast only if pairing never starts.                                                                                     |
| **Google map on the dash**       | Turn off to use a plain route sketch without downloading map tiles.                                                                                                 |
| **Low fuel range alert**         | 40 km by default; set 0 to turn it off. One notification when the dash's range falls to that limit, armed again after refuelling.                                   |
| **Nearest fuel station when low** | On by default, in **Map options**. Follows the low fuel range alert; with that alert at 0 it never shows. |
| **Alert me when the dash drops** | On by default. If the dash connection is lost for 30 seconds while you're navigating and moving, a lock-screen notification tells you. Needs notifications allowed. |

---

## Using the app

The app has five tabs: **Home, Ride, Garage, Trips, More**.

### First launch

1. Read and accept the disclaimer.
2. Allow **Location**. Choose **Always** so rides and the dash keep working with the phone locked.
3. Allow **Notifications** for maintenance and document reminders, and for the alert when the dash connection drops.
4. Add your Google key in **More → Settings** (see [above](#set-up-your-google-maps-api-key)).
5. In **Garage**, tap your bike and enter the current **odometer** reading, or tap **Scan odometer from the dash** and take a photo of the dash: the number after "ODO" is read on the phone (no internet) and you confirm it before it is saved.

### Navigate somewhere

1. Open the **Ride** tab.
2. Set the destination: tap the map, tap a place, use **Search**, tap a saved place, or share a place from the Google Maps app.
3. Check the distance and time, and leave **Show on Himalayan dash** on if you're connected to the bike.
4. Tap **Start navigation**, then lock the phone and put it away.
5. When you arrive, tap **End ride** to save it to the ride history.

Start navigation while you still have mobile data, so the map along the route can be downloaded.

### Saved places

- Tap ☆ next to a destination to save it.
- Manage them in **More → Saved places**: open, rename, reorder or delete.

### Ride without signal (offline trips)

1. In **Trips**, create the trip with its stops.
2. While you still have signal (ideally on Wi-Fi, from where the trip starts), open it and tap **Save for offline riding**.
3. The app saves the route and its turns. With the dash on, it then offers to download the dash map along the route in day and night looks, showing how many map tiles that uses first.
4. On the day, tap **Ride it now**. If there's no signal, the saved route is used. Guidance picks up wherever you join the route, and continues when you come back to it after a detour.

- Rerouting needs signal. Map tiles are kept for 14 days, so save shortly before the trip; the trip shows how much of the map is on the phone and until when.

### Elevation and ride cards

- Open a ride in **More → Ride history** to see its height profile, highest point, climb and descent.
- Tap the picture button at the top right for a **ride card** to share or save to Photos. Its background is your Home header photo.

### Garage, documents and SOS

- **Garage → All maintenance items:** tap an item to set its km and day intervals and when it was last done. Swipe right to mark it done today.
- **Garage → Fuel log / Other expenses:** tick **Filled to the top** on full fills for accurate km/L.
- **More → Document wallet:** scan or add documents and set expiry dates for reminders.
- **More → Emergency SOS:** add your emergency contacts once. In an emergency, hold the SOS button. Change the emergency numbers to your country's if you're not in Nepal.

### Back up your data

- **More → Backup & restore → Create backup file**, then save the file to iCloud Drive, Google Drive or send it to yourself.
- To restore (for example after reinstalling), pick the file under **Restore from a backup file**. Then choose which parts to restore: bike & garage, rides, fuel & spending, trips, saved places, documents, My images, SOS, app settings, dash settings or the Google usage counts. Parts you leave off stay as they are.
- **Undo a restore:** the app saves a safety copy first. The last 3 are listed under **Restore**; tap one to go back.
- The Google API key isn't in the backup; paste it again in Settings. The file contains your documents, so keep it private.
- **Automatic backups:** Moto Deck also saves a backup on the phone weekly by default (change it to daily, monthly or off), never during a ride, and keeps the last 5. They're in the Files app under **On My iPhone → Moto Deck → Backups**. They're deleted along with the app, so a reminder (monthly by default) tells you to save a copy elsewhere.

---

## Updating without losing data

- **Make a backup first:** More → Backup & restore. It takes a few seconds and protects you if anything goes wrong.
- **Install the new .ipa over the old one** with Sideloadly. Don't delete the app first: deleting it deletes all its data.
- **Keep the same bundle ID** in Sideloadly. A different ID installs a second, empty copy.
- Updates keep your rides, garage and documents. New suggested maintenance items are only added if you don't have them; your own edits are never changed.

---

## Troubleshooting

| Problem                                                       | Fix                                                                                                                                                                                                                                                                                                                                                   |
| ------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The map is grey with no roads, but routes work                | Enable **Maps SDK for iOS** for the key (and tick it in the key's API restrictions). Close and reopen the app.                                                                                                                                                                                                                                        |
| Dropped pins show coordinates instead of a name               | Enable the **Geocoding API**.                                                                                                                                                                                                                                                                                                                         |
| Search finds nothing                                          | Enable **Places API (New)**.                                                                                                                                                                                                                                                                                                                          |
| The dash map is blank but the route line shows                | Enable the **Map Tiles API**, and start navigation while you have mobile data.                                                                                                                                                                                                                                                                        |
| "car route" is shown                                          | Google has no two-wheeler routing in some countries (including Nepal), so car routing is used.                                                                                                                                                                                                                                                        |
| Everything Google stopped after adding an iOS app restriction | The bundle ID doesn't match. Copy the **App bundle ID** from More → Settings into the restriction.                                                                                                                                                                                                                                                    |
| Moto Deck isn't in the Google Maps share sheet                | Tap **More** at the end of the share sheet's app row and turn on Moto Deck. Or copy the link and use **Paste Google Maps link** in the planner.                                                                                                                                                                                                       |
| The dash shows no picture                                     | Check that the Wi-Fi name is exact and Local Network access is allowed. Then share **Dash → Connection log** when reporting the problem.                                                                                                                                                                                                              |
| The dash says "iPhone disconnected" during a ride             | The phone has left the dash Wi-Fi, often for a known hotspot nearby. At your next stop, open iPhone **Settings → Wi-Fi** and pick the dash network; Moto Deck reconnects by itself within a few seconds. Turn off **Auto-Join** for hotspots along your route. If it keeps happening, share the ride's log from **Dash → Tests & logs → Saved logs**. |
| The app stopped opening after 7 days                          | The free Apple ID signing expired. Refresh it in Sideloadly; your data is kept.                                                                                                                                                                                                                                                                       |
| Offline trip says the stops changed                           | The trip was edited after saving. Tap **Save again from here** while you have signal.                                                                                                                                                                                                                                                                 |
| Offline trip shows less than 100 % map                        | Some tiles expired (after 14 days) or failed. Tap **Save again from here** with signal; only missing tiles are downloaded.                                                                                                                                                                                                                            |
| No elevation on a ride                                        | The phone recorded no heights for it (very short ride or weak GPS).                                                                                                                                                                                                                                                                                   |

---

## Project status

**Tested on a Himalayan 450:** pairing with the dash, video streaming, the Google map, photos and trip stats on the dash, navigation with the phone locked, turn icons (16 kinds of turn, including roundabout exits) with the correct left/right on real routes, the distance to the next turn, and the correct dash clock.

**Known limits:**

- Behaviour may change with new dash firmware.
- The phone can occasionally leave the dash Wi-Fi mid-ride. Moto Deck notifies you and reconnects once the phone is back on the dash network. More testing is under way.

Feedback and connection logs from other riders are very welcome: [open an issue](https://github.com/devendrapali/moto-deck/issues).

---

## Privacy

- **The developer collects nothing.** No account, no server, no analytics, no ads, no tracking.
- Your rides, garage, documents, saved places and settings are stored **only on your iPhone** (and in your iPhone backups, if you use them). Deleting the app deletes them.
- Data leaves the phone only when a feature needs it:
  - map, search and route requests (including place names and coordinates) go **directly to Google**, using your key, under [Google's Privacy Policy](https://policies.google.com/privacy);
  - SOS messages go to the contacts you choose;
  - files you export go where you share them.
- The dash connection uses the motorcycle's own Wi-Fi and stays between the phone and the dash.
- Location (including in the background) is used only to record rides, navigate and drive the dash.

---

## Disclaimer

The same terms are shown in the app (**More → Disclaimer & privacy**) and must be accepted on first launch.

**Not affiliated.** Moto Deck is an independent, unofficial app. It is not made, endorsed, sponsored, approved or supported by Royal Enfield (Eicher Motors Ltd.), Google LLC or Apple Inc. Royal Enfield, Himalayan and Tripper are trademarks of Eicher Motors Ltd.; Google, Google Maps and Google Maps Platform are trademarks of Google LLC; Apple and iPhone are trademarks of Apple Inc. They are used only to describe what the app works with.

**No warranty, use at your own risk.** Moto Deck is free and provided "as is" and "as available", without warranty of any kind, express or implied, including fitness for a particular purpose, accuracy or reliability. To the fullest extent allowed by law, the developer is not responsible or liable for any loss, damage, injury, cost or claim arising from using or not being able to use the app, including accidents, injury or death, traffic offences or fines, getting lost, damage to your motorcycle, its dash or your phone, voided warranties, lost data and Google charges.

**Riding safety.** Never handle the phone while riding. Always follow traffic laws, road signs and road conditions over the app. Routes come from Google and may be wrong, out of date, closed or unsuitable for motorcycles. Speed and distance come from GPS and may differ from the motorcycle's own readings.

**Dash connection.** The dash connection is unofficial and experimental, based on a protocol worked out by the open-source better-dash project, not on information from Royal Enfield. It may stop working after a software update, may show wrong information, and could change settings on the motorcycle. Using it may affect your manufacturer's warranty. Treat the dash display as a convenience, never as safety information.

**Emergency SOS.** SOS depends on mobile signal, battery, location accuracy and your phone's messaging and calling apps, and may fail or be delayed. Moto Deck is not an emergency service and does not replace calling emergency services yourself.

**Maintenance and documents.** Maintenance intervals and reminders are suggestions only; follow your owner's manual and workshop. Documents stored in the app are personal copies, not official documents; carry the originals the law requires.

**Google Maps Platform.** You use your own API key and Google Cloud account and are responsible for that account, any charges and following the [Google Maps Platform Terms of Service](https://cloud.google.com/maps-platform/terms). The in-app usage screen is only an estimate.

**Installing outside the App Store.** Moto Deck is installed by sideloading. You are responsible for the build you install and for following Apple's terms for your Apple ID.

By installing or using Moto Deck you accept these terms. If you don't agree, don't use the app.

_Last updated: 21 December 2026._

---

## Licence and credits

- **Moto Deck source code:** © 2026 Devendra Pali, released under the [MIT License](LICENSE). You may use, change and share it, as long as you keep the copyright notice. It comes with no warranty.
- **Dash protocol:** a Swift port of [better-dash](https://github.com/OpenMotoDash/better-dash) by Norbert Feron and contributors, licensed under the Apache License 2.0. Its licence and notice are in [`ThirdParty/`](ThirdParty/).
- **Maps:** [Google Maps SDK for iOS](https://github.com/googlemaps/ios-maps-sdk) and Google Maps Platform APIs. Map data and imagery © Google and its data providers; Google's logo and attribution are shown wherever Google maps appear.

---

## For developers

```
RideDeck/App          app entry, AppModel coordinator (rides + navigation + dash + Live Activity)
RideDeck/Dash         Tripper protocol (K1G), Wi-Fi link, RSA pairing, H.264/RTP video,
                      CPU encoder (SoftH264Core), dash renderer
RideDeck/Navigation   Google Routes / Places / Geocoding / Map Tiles clients, turn-by-turn engine,
                      voice, Google Maps links and share-link parsing
RideDeck/Services     settings, location, ride recorder, notifications, Google key check, API usage
RideDeck/Models       SwiftData models; maintenance suggestions live in MaintenanceItem.suggestions
RideDeck/Views        all screens (RoutePlannerView = Ride tab, GoogleMapView wraps GMSMapView)
RideDeckWidgets       Live Activity (lock screen + Dynamic Island)
RideDeckShare         share extension ("Moto Deck" in the share sheet)
Shared                code used by more than one target
Config                Info.plist additions
project.yml           XcodeGen fallback for the Xcode project
```

- **Platform:** iOS 17, SwiftUI, SwiftData, Swift 5 language mode. The project name, targets and bundle ID are still "RideDeck"; the app is shown as "Moto Deck".
- **Dependency:** one Swift package, the [Google Maps SDK for iOS](https://github.com/googlemaps/ios-maps-sdk) (11.x).
- **CI:** `.github/workflows/build-ipa.yml` builds the shared `RideDeck` scheme in Release on `macos-15` with the latest Xcode and uploads an unsigned IPA. The version is `APP_VERSION` plus the run number.
- **Design notes:** `CLAUDE.md` describes the dash protocol, design decisions and history in detail.
- **Contributing:** issues and pull requests are welcome. For dash problems, attach the connection log (**Dash → Saved logs**) and a photo or video of the dash.

---

## Developer and support

**Devendra Pali**

- Website: <https://devendrapali.com.np/>
- GitHub: <https://github.com/devendrapali/>
- Project: <https://github.com/devendrapali/moto-deck/>
- Bugs and ideas: <https://github.com/devendrapali/moto-deck/issues>
- Support the project: [☕ Buy me a coffee](https://buymeacoffee.com/devendrapali)

Moto Deck is a personal hobby project, maintained in spare time. Support is best effort and there's no guarantee of fixes or updates.

Moto Deck is free and always will be. If it makes your rides better and you'd like to say thanks, you can [buy me a coffee](https://buymeacoffee.com/devendrapali). It's entirely optional and doesn't unlock anything.
