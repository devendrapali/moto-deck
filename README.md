# RideDeck – your own Royal Enfield companion app

An iPhone app (iOS 17+) for your Himalayan 450:

- **Himalayan 450 dash connection (experimental).** The app pairs with the Tripper TFT over its Wi-Fi and streams a 526×300 picture to it. Four screens: big turn arrow + distance, route-line sketch, ride stats, and your own images. Switch screens with the handlebar joystick (left/right, press down for the next image).
- **Google turn-by-turn.** Routes come from Google (two-wheeler routing where available). Directions are spoken through your helmet intercom with the screen off, and the app reroutes when you leave the route. Or hand off to the Google Maps app with one tap.
- **No more screen-on navigation.** The phone draws a tiny, simple picture instead of a live map. Ride Mode makes the screen black at minimum brightness, and the proximity sensor switches it off in a pocket or tank bag.
- **Lock-screen ride stats:** speed, distance, time and next turn (Live Activity / Dynamic Island).
- **Ride log** with GPX export, a route sketch, and "view in Google Maps".
- **Garage:** a maintenance plan with km and date reminders, service history, a fuel log with km/L, expenses, and a spending chart.
- **Trip planner** with ordered stops that you can ride straight away with the dash.
- **Document wallet:** licence, bluebook, insurance and more, with expiry reminders, camera scanning and an optional Face ID lock.
- **SOS:** hold the button to text your Google Maps location to your contacts. One-tap calls to Nepal Police 100, Ambulance 102 and Traffic 103.
- **Custom home screen:** your own header photo and bike badge, plus tiles you choose and reorder.

---

## 0. No Mac? Build the .ipa on GitHub and install with Sideloadly

1. Create a free account at github.com and make a **new repository** (Public is simplest: Mac build minutes are free for public repos).
2. On the repo page, choose **Add file → Upload files** and drag in **everything inside this RideDeck folder**. Include the hidden `.github` folder: on a Mac press Cmd+Shift+. in Finder to show it. Then commit.
3. Open the **Actions** tab. The build starts by itself; otherwise choose **Build unsigned IPA → Run workflow**. It takes about 5–10 minutes.
4. When it's green, open the run and download **RideDeck-ipa**. Unzip it to get **RideDeck.ipa**.
5. In Sideloadly, drop in RideDeck.ipa, enter your Apple ID and press Start. Keep **automatic refresh** ticked.
6. If the run is red, download **build-errors** and send me `errors.txt`. I'll fix the code.

## 1. Or build it in Xcode on a Mac (about 15 minutes)

You need a Mac with **Xcode 16 or newer** (free from the Mac App Store), your iPhone, and a cable.

1. Unzip the folder and double-click **RideDeck.xcodeproj**.
2. Make the app ID unique:
   1. Click the blue **RideDeck** project at the top of the left sidebar.
   2. Choose **PROJECT → RideDeck**, then **Build Settings**, and search for `BASE_BUNDLE_ID`.
   3. Change `com.yourname.ridedeck` to something of your own, e.g. `com.yourfirstname.ridedeck2026`.
3. Under **TARGETS**, select **RideDeck**, open **Signing & Capabilities** and pick your **Team** (add your Apple ID if asked). Do the same for **RideDeckWidgetsExtension**.
4. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode** and restart if asked.
5. Plug in the iPhone, choose it at the top of Xcode, and press **▶ Run**.
6. The first time, go to **Settings → General → VPN & Device Management** on the iPhone, tap your Apple ID and tap **Trust**.

**Free Apple ID:** the app stops opening after 7 days. Plug in the phone and press Run again; your data is kept. A paid developer account ($99/year) makes it last a year.

**If the project won't open:** install XcodeGen (`brew install xcodegen`) and run `xcodegen` in this folder. It rebuilds the project from `project.yml`.

## 2. Google Maps API key (one time)

1. Go to <https://console.cloud.google.com>, create a project and add a billing account. Google's monthly free usage is far more than one rider needs, but billing must be on.
2. **APIs & Services → Library**: enable **Routes API**.
3. **APIs & Services → Credentials → Create credentials → API key**.
4. Recommended: edit the key and set **Application restrictions → iOS apps** with your bundle ID from step 2 above, and **API restrictions → Routes API**.
5. In RideDeck, open **More → Settings**, paste the key and tap **Save and test key**.

## 3. Connect to the Himalayan 450 dash

1. On the bike, open **Settings → Appearance → Screen Type → Digital**, then turn on the dash Wi-Fi. Note its name, e.g. `RE_1234_250101`.
2. In RideDeck, open **More → Himalayan dash** and type that exact Wi-Fi name. The name is part of the pairing handshake.
3. Tap **Run protocol self-test**. Every line in the log should say PASS.
4. iPhone **Settings → Wi-Fi**: join the dash network. The password is `12345678`. iOS will say "No Internet Connection". That's expected, and mobile data still works for Google.
5. Back in RideDeck, tap **Connect**. The first time, iOS asks for **Local Network** access. Allow it, tap **Disconnect**, then **Connect** again.
6. Within a few seconds the dash should leave the "connected" screen and show the RideDeck picture. The preview in the app shows exactly what's being sent.

If the picture sits partly outside the round screen, turn on **Show alignment grid** and adjust **Safe-area margin** until the green box fits.

### Riding with the dash

- **Ride** tab: enter a destination, keep both switches on, then tap **Start ride**.
- Tap **Ride Mode** and put the phone in your pocket or tank bag. The app stays awake with the screen black.
- If the dash freezes when you lock the phone: iOS sometimes blocks video encoding while locked. Use Ride Mode instead of locking. The proximity sensor still turns the screen off in a pocket. The app logs this and restarts the video by itself when you return.

## 4. This part needs testing on your bike

I couldn't test the dash connection on a real bike. It follows better-dash exactly, but on an iPhone a few things might behave differently. If the dash doesn't show the picture:

1. Open **Dash → Connection log** and tap the share button. Send me the log.
2. Tell me what the dash showed (spinning dots, "Connected", blank, flicker…).

Things you can try yourself:

- **Connection: Broadcast / Direct.** "Automatic" starts with broadcast like the Mac version and switches to direct if iOS blocks it.
- **Frame rate:** go back to 4 fps if the picture flickers.
- **Answer extra dash commands:** some firmware versions need this.
- Restart the bike if the dash is still paired with the official app.

## Project layout

```
RideDeck/App          app entry, coordinator (rides + nav + dash + lock screen)
RideDeck/Dash         Tripper protocol, Wi-Fi link, H.264/RTP video, dash renderer
RideDeck/Navigation   Google Routes client, turn-by-turn engine, voice, Google Maps links
RideDeck/Services     settings, location, ride recorder, notifications
RideDeck/Models       SwiftData models (all data stays on the phone)
RideDeck/Views        all screens
RideDeckWidgets       Live Activity (lock screen + Dynamic Island)
Shared                code used by both targets
```

## Licences and safety

The dash protocol code is a Swift port of [better-dash](https://github.com/OpenMotoDash/better-dash) (Apache 2.0). See `ThirdParty/`. Neither project is affiliated with Royal Enfield. Treat the dash display as a convenience only. Don't rely on it for anything safety-critical, and don't fiddle with the phone while riding.
