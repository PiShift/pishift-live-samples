# Calls sample: two phones calling each other

Sign in on two phones, call one from the other, and the second phone rings with its own call screen, even when the app is closed: **CallKit** on iPhone, the **full-screen incoming call** on Android. Answer, and you're talking. A small PHP server starts the calls, receives PiShift Live's webhooks and sends the pushes.

```
Phone A ──POST /calls──▶ server/ ──▶ PiShift Live API ──call.ringing webhook──▶ server/
   │                       │                                                    │
   │                       └──── VoIP push (APNs) / data push (FCM) ◀───────────┘
   │                                       │
   │                                       ▼
   │                            Phone B rings (CallKit / full-screen)
   │                                       │ Answer
   │                                       ▼
   │                          POST /calls/{id}/accept ──▶ server/ ──▶ PiShift Live API
   ▼                                       ▼
PiShift Live media server ◀─────── both phones join the call ────────▶
```

Your API key, webhook secret, APNs key and Firebase key stay on the server. The apps never see them.

**Time: about 45 minutes**, most of it in the Apple and Firebase consoles the first time. You need:

- PHP 8.2+ with Composer and the curl and openssl extensions; Flutter 3.32+; Xcode and/or Android Studio.
- **Two real phones.** Simulators and emulators can't receive VoIP pushes, and the iOS simulator can't show CallKit's call screen. An iPhone and an Android phone, two iPhones or two Android phones all work.
- For iPhones: an Apple Developer account. For both: a Firebase project (free).
- A public HTTPS address for the server, so PiShift Live can send it webhooks: deploy it, or run a tunnel such as `cloudflared tunnel --url http://localhost:8090`.
- GitHub access to PiShift's private repositories (the PHP library and the Flutter SDK).

## 1. PiShift Live (3 minutes)

In the console, open your project:

1. **Services**: switch **Calls** on.
2. **Integration → API keys**: create a key and copy it (it's shown once).
3. **Settings → Webhook URL**: `https://<your server>/webhooks/pishift-live`.
4. **Integration → Webhook signing**: copy the signing secret.

## 2. Apple: the APNs key (10 minutes, iPhones only)

1. [Apple Developer → Identifiers](https://developer.apple.com/account/resources/identifiers/list): register the app's bundle id (`co.pishift.sample.calls`, or your own, see step 5) with **Push Notifications** on.
2. **Keys**: create a key with **Apple Push Notifications service (APNs)** on. Download the `.p8` file (only once) and note its **Key ID** and your **Team ID**.
3. Put the `.p8` file in `calls/server/` (it is git-ignored).

## 3. Firebase (10 minutes)

1. In the [Firebase console](https://console.firebase.google.com), create a project. Add an **Android app** and, for iPhones, an **iOS app**, both with the bundle id from step 2.
2. iPhones only: **Project settings → Cloud Messaging → Apple app configuration**: upload the same `.p8` key, with its Key ID and Team ID. Firebase then reaches iPhones too, for the pushes that stop the ringing.
3. **Project settings → Service accounts → Generate new private key**: put the JSON file in `calls/server/` (git-ignored).
4. Copy `calls/app/firebase.example.json` to `calls/app/firebase.json` and fill it in from **Project settings → General → Your apps** (the project id, the sender id, and each app's App ID and API key).

## 4. The server (5 minutes)

```bash
cd calls/server
composer config --global github-oauth.github.com "$(gh auth token)"   # once per machine; or a token with repo access
composer install
cp .env.example .env
```

Fill in `.env`: the API key and webhook secret (step 1), the APNs key file, Key ID, Team ID and bundle id (step 2), and the Firebase service account file (step 3). Then:

```bash
composer serve        # http://0.0.0.0:8090
```

Start your tunnel, and check the server from anywhere:

```bash
curl -s https://<your server>/
```

You should see `"push": {"apns": true, "fcm": true}`. `false` means that part of `.env` is missing or its file can't be read (the server log says which).

## 5. The app (10 minutes)

```bash
cd calls/app
flutter pub get
flutter run --dart-define-from-file=firebase.json --dart-define=SAMPLE_SERVER=https://<your server>
```

Run it on both phones.

- **iPhone:** open `ios/Runner.xcworkspace` in Xcode once, pick your team under **Signing & Capabilities**, and if you used your own bundle id, set it there too. Push Notifications and the Voice over IP background mode are already on. Apps run from Xcode get pushes from Apple's sandbox, so keep `APNS_SANDBOX=true`; use `false` for TestFlight and the App Store.
- **Android:** allow notifications when asked. On Android 14+ the app also opens the setting for full-screen calls; turn it on, or calls arrive as a heads-up notification.

## 6. Call

1. On phone A, sign in as `amina`. On phone B, sign in as `yacine`. Both should say **This phone rings when called**.
2. Lock phone B, or close the app.
3. On phone A, type `yacine` and tap **Voice call** or **Video call**.
4. Phone B rings with its own call screen. Answer, and you're talking. Hang up on either phone.

Also try: declining, letting it ring out (45 seconds), hanging up on A while B rings, and signing in as `yacine` on a third phone (both ring; answering on one stops the other).

The server logs every push it sends in `server/data/pushes.log`, with the result from Apple or Google.

## How it works

**Server** (`server/`):

- [`public/index.php`](server/public/index.php):
  - `POST /calls` starts the call with `$live->calls->start(...)` from the [PHP library](https://api.live.pishift.co/docs/php) and returns the caller's `join`;
  - `POST /calls/{id}/accept|decline|end` answer for the person;
  - `POST /devices` saves each phone's push tokens;
  - `POST /webhooks/pishift-live` checks the signature, skips events it has already seen (by `seq`), and hands the `push` to the pusher.
- [`src/Pusher.php`](server/src/Pusher.php): sends PiShift Live's ready push to every device of each identity in `push.to`.
  - **Ringing an iPhone**: a VoIP push through APNs to its PushKit token, so CallKit rings even when the app is closed.
  - **Everything else** (ringing Android, and stopping the ringing everywhere): an FCM data message.
  - It forgets tokens that Apple or Google say are gone.
- [`src/Apns.php`](server/src/Apns.php) and [`src/Fcm.php`](server/src/Fcm.php): APNs over HTTP/2 with a `.p8` key, and FCM's HTTP v1 API with a service account. No SDKs needed.
- [`src/Store.php`](server/src/Store.php): a JSON file standing in for your database.

**App** (`app/lib/`):

- [`session.dart`](app/lib/session.dart): `PiShiftCalls` from the [Flutter SDK](https://api.live.pishift.co/docs/flutter#calls). Answer and Decline on the phone's call screen call your server; placing a call is `server.startCall` then `calls.place`. It registers the phone's tokens with the server.
- [`push.dart`](app/lib/push.dart): Firebase, and forwarding every FCM message to `PiShiftCalls.handlePush`, the background ones included.
- [`home_screen.dart`](app/lib/home_screen.dart): shows every call, placed or answered, on the SDK's `PiShiftCallScreen`.
- [`ios/Runner/AppDelegate.swift`](app/ios/Runner/AppDelegate.swift): shows CallKit from PushKit. iOS needs this native code, because the call must be reported before the VoIP push handler returns.

## Before you copy it into your app

- **Accounts.** The sample trusts the id the app sends. Your backend takes the identity from your own sign-in, and checks that the caller may call that person.
- **Storage.** Keep devices in your database, per user and device, and delete them when people sign out.
- **Speed.** The webhook handler sends the pushes before answering. That's fine for a few devices; with many, send them in parallel (curl multi) or from a fast queue. A ring is only useful while the phone can still answer.
- **HTTPS.** The Android app allows plain HTTP (`usesCleartextTraffic`) so it can reach a server on your Wi-Fi. Remove that and use HTTPS in a real app.

## Troubleshooting

| Problem | Fix |
|---|---|
| "This phone can call, but won't ring" | `firebase.json` is missing or incomplete, or the app was run without `--dart-define-from-file=firebase.json`. |
| Nothing in `server/data/pushes.log` | PiShift Live can't reach the webhook URL. Check the URL in the console and that the tunnel is up; the console's webhook deliveries show the error. |
| `no devices registered` in the log | That person hasn't signed in on a phone, or the phone couldn't reach the server when they did. |
| `skipped: APNs is not set up` / `FCM is not set up` | Fill in that part of `.env`. |
| APNs `BadDeviceToken` | Sandbox and production tokens differ. Apps run from Xcode need `APNS_SANDBOX=true`. |
| APNs `403 InvalidProviderToken` | The Key ID, Team ID or `.p8` file don't match. |
| iPhone rings with the app open but not closed | Send the VoIP push to the PushKit token (`voip_token`), with the `.voip` topic. The pusher does this; check the bundle id in `.env`. |
| Android shows a notification instead of the full screen | Turn on full-screen calls for the app in Android's settings (Android 14+). Some phone makers also stop background apps: allow the app in the battery settings. |
