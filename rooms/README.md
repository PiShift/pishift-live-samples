# Rooms sample: a voice and video room

A Flutter app where people type a name and a room and meet there, with video, mute, camera, speaker and leave. A tiny PHP server gives out the tokens.

```
Flutter app ──POST /token──▶ server/ (PHP, holds the API key) ──▶ PiShift Live API
     │                                                              │
     └──────────── joins the room with the token ──▶ PiShift Live media server
```

The app never sees your API key. The server decides each person's role (`speaker`, or `listener` with "Listen only"), and can ask for a passcode.

**Time: about 10 minutes.** You need PHP 8.2+ with Composer, Flutter 3.32+, and Xcode or Android Studio. The repositories are private to PiShift, so you also need GitHub access to them.

## 1. Get a key and two roles (2 minutes)

In the PiShift Live console, open your project:

1. **Integration → API keys**: create a key and copy it. It's shown once.
2. **Integration → Roles**: create two roles.
   - `speaker`: Publish, Subscribe, Publish data.
   - `listener`: Subscribe and Publish data, **not** Publish.

## 2. Run the server (3 minutes)

```bash
cd rooms/server
composer config --global github-oauth.github.com "$(gh auth token)"   # once per machine; or a token with repo access
composer install
cp .env.example .env
```

Put your key in `.env` (`PISHIFT_LIVE_KEY=plk_…`). Optionally set `JOIN_PASSCODE`. Then start the server:

```bash
composer serve        # http://0.0.0.0:8080
```

Check it from another terminal:

```bash
curl -s -X POST localhost:8080/token -H 'Content-Type: application/json' -d '{"name":"Test","room":"demo"}'
```

You should get `url`, `token` and `role: "speaker"`. An `unknown_role` error means step 1's roles are missing.

## 3. Run the app (5 minutes)

```bash
cd rooms/app
flutter pub get
flutter run
```

The app finds the server at `localhost:8080` on the iOS simulator, and at `10.0.2.2:8080` on the Android emulator. **On a real phone**, use your computer's address on the same Wi-Fi:

```bash
flutter run --dart-define=SAMPLE_SERVER=http://192.168.1.20:8080
```

You can also change it in the app under **Token server**.

Type a name and join `demo`. Join `demo` from a second phone or simulator too, and you'll see and hear each other. Turn on **Listen only** to join as a listener: no microphone or camera, only Speaker and Leave.

## How it works

- **[server/public/index.php](server/public/index.php)**: `POST /token` checks the input and the passcode, picks the role, and calls `$live->tokens->create(...)` from the [PHP library](https://api.live.pishift.co/docs/php). It returns `url`, `token` and `api_url`, and passes PiShift Live's error codes on (`room_full`, `unknown_role`, …).
- **[app/lib/token_server.dart](app/lib/token_server.dart)**: calls your server.
- **[app/lib/main.dart](app/lib/main.dart)**: the join screen. `PiShiftRoom(apiUrl: …).join(url, token)` joins. If the camera or microphone can't start, the room stays joined and a message says why.
- **[app/lib/room_screen.dart](app/lib/room_screen.dart)**: the grid of people from `room.participants`, the speaking outline, mute and connection-quality dots, the controls (shown only when the role can publish), and join, leave and reconnect messages. The SDK sends connection quality to PiShift Live on its own.

For your own app, replace the generated identity in `index.php` with your user's id, and choose the role from your own data, never from what the app sends.

## Troubleshooting

| Problem | Fix |
|---|---|
| "Could not reach the token server" | The server isn't running, or the phone can't reach that address. Use your computer's Wi-Fi IP, and allow port 8080 through its firewall. |
| `not_configured` | Set `PISHIFT_LIVE_KEY` in `server/.env`. |
| `unknown_role` | Create the `speaker` and `listener` roles, or set `SPEAKER_ROLE` and `LISTENER_ROLE` in `.env`. |
| `unauthenticated` | The key is wrong or revoked. |
| Joined, but no camera | Simulators have no camera; use a real phone. Check that the app was allowed to use the camera. |
| `composer install` asks for credentials | The library is in a private repository; see step 2. |

More in the docs: https://api.live.pishift.co/docs
