# Services sample: live streaming, audio rooms and meetings

A Flutter app with three things to try: go live on camera while viewers chat and ask to join, open an audio room with seats and raised hands, and schedule a meeting with a lobby and a passcode. The screens are the SDK's ready-made UI kits. A small PHP server holds the API key and does everything only a host may do.

```
Flutter app ──GET/POST /lives, /audio-rooms, /meetings──▶ server/ (PHP, holds the API key) ──▶ PiShift Live API
     │            host buttons + X-Host-Key ─────────────▶                                        │
     │                                                                                            │
     └──────────── joins the room with the token (UI kit screens) ──▶ PiShift Live media server
```

The app never sees your API key. Whoever starts a live, opens a room or schedules a meeting gets a **host key** back; the app keeps it in memory and sends it with every host button (bring up, invite, mute, admit, end…). A real app checks its own signed-in user instead.

**Time: about 15 minutes.** You need PHP 8.2+ with Composer, Flutter 3.32+, and Xcode or Android Studio. The repositories are private to PiShift, so you also need GitHub access to them. Use two phones or simulators to see both sides.

## 1. Get a key and switch the services on (2 minutes)

In the PiShift Live console, open your project:

1. **Integration → API keys**: create a key and copy it. It's shown once.
2. **Services**: switch on **Live streaming**, **Audio rooms** and **Meetings**.

## 2. Run the server (5 minutes)

```bash
cd services/server
composer config --global github-oauth.github.com "$(gh auth token)"   # once per machine; or a token with repo access
composer install
cp .env.example .env
```

`composer install` needs `pishift/live-php` 1.2, which installs from GitHub once that version is tagged. Until then, point Composer at a local checkout of [pishift-live-php](https://github.com/PiShift/pishift-live-php) (here next to this repository) before installing, and don't commit the change to `composer.json`:

```bash
composer config repositories.0 '{"type":"path","url":"../../../pishift-live-php","options":{"versions":{"pishift/live-php":"1.2.0"}}}'
composer install
```

Put your key in `.env` (`PISHIFT_LIVE_KEY=plk_…`). Then start the server:

```bash
composer serve        # http://0.0.0.0:8080
```

Check it from another terminal:

```bash
curl -s -X POST localhost:8080/lives -H 'Content-Type: application/json' -d '{"name":"Test","title":"Hello"}'
```

You should get `live`, `join` (with `role: "host"`) and `host_key`. A `service_disabled` error means step 1's switches are off. End that test live with `curl -s -X POST localhost:8080/lives/{id}/end -H 'X-Host-Key: …'`.

## 3. Run the app (5 minutes)

```bash
cd services/app
flutter pub get
flutter run
```

The app finds the server at `localhost:8080` on the iOS simulator, and at `10.0.2.2:8080` on the Android emulator. **On a real phone**, use your computer's address on the same Wi-Fi:

```bash
flutter run --dart-define=SAMPLE_SERVER=http://192.168.1.20:8080
```

You can also change it in the app under **Token server**.

Type your name, then:

- **Live streaming**: tap **Go live**. On a second phone, open Live streaming, tap your live, chat and tap "Ask to join". On the first phone, open the requests and bring them on.
- **Audio rooms**: tap **Open a room**. Join from the second phone, raise a hand, and on the first phone tap a seat to bring them up, mute them or lock the seat.
- **Meetings**: tap **Schedule** (starts in 0 minutes, lobby on). You join as the host. Join from the second phone: they wait in the lobby until you admit them in the participants panel.

What you host shows "You host" in the list, with a button to end it for everyone.

## How it works

- **[server/public/index.php](server/public/index.php)**: every endpoint is listed at the top. It starts lives, opens audio rooms and schedules meetings with the [PHP library](https://api.live.pishift.co/docs/php), returns the `join` (`url`, `token`, `room`, `identity`, `role`) and a `host_key`, and checks the `X-Host-Key` header before host actions. It passes PiShift Live's error codes on (`meeting_not_open`, `wrong_passcode`, `not_in_room`, …).
- **[app/lib/sample_server.dart](app/lib/sample_server.dart)**: calls your server: list, create, join, host actions and the meeting lobby. Errors become `SampleServerException` with the server's `error.message`.
- **[app/lib/main.dart](app/lib/main.dart)**: the home screen: your name, the three services and the token server. It keeps the host keys in memory.
- **[app/lib/service_screen.dart](app/lib/service_screen.dart)**: the list of open lives, rooms or meetings, joining one, ending what you host, and the form to start one (name and title; seats for rooms; start, duration, lobby and passcode for meetings).
- **[app/lib/kits.dart](app/lib/kits.dart)**: joins a `PiShiftRoom` and shows `PiShiftLiveScreen`, `PiShiftAudioRoomScreen`, or `PiShiftMeetingPreJoin` then `PiShiftMeetingScreen`. `PiShiftStage` raises hands and answers invitations with the participant's own token. Every host callback (`PiShiftLiveHostActions`, `PiShiftAudioRoomHostActions`, `PiShiftMeetingHostActions`) posts to the server with the host key. The meeting's host joins with `POST /meetings/{id}/join` and its host key, and the lobby comes from `GET /meetings/{id}/waiting` every 3 seconds.

For your own app, replace the generated identities and host keys in `index.php` with your users, and decide who hosts from your own data. Instead of polling the lobby, you can push the `meeting.participant_waiting` webhook to the host's app.

## Troubleshooting

| Problem | Fix |
|---|---|
| "Could not reach the sample server" | The server isn't running, or the phone can't reach that address. Use your computer's Wi-Fi IP, and allow port 8080 through its firewall. |
| `not_configured` | Set `PISHIFT_LIVE_KEY` in `server/.env`. |
| `service_disabled` | Switch the service on in the project's **Services** (step 1). |
| `unauthenticated` | The key is wrong or revoked. |
| `not_the_host` | Host keys live in the app's memory: after restarting the app you are a guest. Start a new one. |
| `meeting_not_open` | The meeting starts later; join closer to its start time. |
| `wrong_passcode` | Type the passcode the host set when scheduling. |
| Joined, but no camera | Simulators have no camera; use a real phone. Check that the app was allowed to use the camera and microphone. |
| `composer install` can't find `pishift/live-php` 1.2 | The version isn't tagged yet; use the local checkout line in step 2. If it asks for credentials, see the `github-oauth` line. |

More in the docs: https://api.live.pishift.co/docs
