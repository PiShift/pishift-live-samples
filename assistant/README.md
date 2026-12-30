# Support assistant sample: a voice agent that answers, then calls a person

Tap **Talk to support** and a voice assistant answers in Hassaniya. Ask where your order is and it asks your backend. Ask for a person and a colleague sees you waiting, with a summary of what was said, and takes the conversation over in the same room.

```
Customer's app ──POST /support──▶ your server ──token with agent: "support"──▶ PiShift Live
      │                               ▲                                            │
      │                               ├── POST /agent/actions   "where is 4512?" ◀─┤
      │                               └── POST /webhooks/…      handover, transcript ◀┘
      ▼
the room: customer and assistant, then customer and colleague
      ▲
Colleague's app ──GET /team, POST /team/{room}/join──▶ your server
```

Your API key and webhook secret stay on the server. The apps never see them.

**Time: about 25 minutes.** You need:

- PHP 8.2+ with Composer, **or** Node 20.6+. The two servers do the same; run one.
- Flutter 3.32+ and a phone. One phone and a simulator are enough to play both people.
- A public HTTPS address for the server, because PiShift Live calls it: deploy it, or run a tunnel such as `cloudflared tunnel --url http://localhost:8092`.

## 1. The server (5 minutes)

PHP:

```bash
cd assistant/server
composer install
cp .env.example .env
composer serve        # http://0.0.0.0:8092
```

or Node:

```bash
cd assistant/server-node
npm install
cp .env.example .env
npm start             # http://0.0.0.0:8092
```

Start your tunnel, and check the server from anywhere: `curl -s https://<your server>/` answers `{"ok":true}`. (Node starts only once `.env` has a key: do step 2 first.)

## 2. PiShift Live (10 minutes)

In the console, open your project:

1. **Integration → API keys**: create a key. Put it in `.env` as `PISHIFT_LIVE_KEY`.
2. **Settings → Webhook URL**: `https://<your server>/webhooks/pishift-live`.
3. **Integration → Webhook signing**: copy the signing secret to `PISHIFT_LIVE_WEBHOOK_SECRET`.
4. In `.env`, choose a `TEAM_CODE`, and set `SPEAKER_ROLE` to a role of your project that may use the microphone. Restart the server.
5. **Services**: switch **AI agents** on, then add a voice agent with these values:

| Field | Value |
|---|---|
| Name | `خدمة الزبناء` |
| Key | `support` |
| Greeting | `مرحبا بيك، كيف نگد نعاونك؟` |
| Handing over to a person | Allowed, then the agent leaves the room |
| Actions URL | `https://<your server>/agent/actions` |

**Instructions**

```
أنت مساعد صوتي لخدمة زبناء تطبيق توصيل. تتكلم مع الزبون في مكالمة صوتية.
- جاوب دائما بالحسانية، بجملة أو جملتين قصيرتين.
- بلا قوائم ولا رموز ولا روابط، كلامك ينسمع ولا ينقرأ.
- تكلم فقط عن التوصيل: الأوقات والسعر ومتابعة الطلب.
- إذا ما تعرف الجواب، گول عنك ما تعرفو واقترح موظف. لا تخترع معلومات.
```

**Knowledge**

```
- التوصيل كل يوم من الثامنة صباحا إلى العاشرة ليلا.
- سعر التوصيل داخل نواكشوط مية أوقية.
- الطلب يوصل في حدود ساعة.
```

**Action**: one, named `order_status`.

| Field | Value |
|---|---|
| When to use it | `تجيب وين وصل طلب الزبون. استعملها كل ما سأل عن طلبه.` |
| Asks for | `order_number`, type `string`, required |
| Meaning | `رقم الطلب بالأرقام` |

Write **When to use it** in Arabic, like the rest: the assistant follows it better than English.

## 3. The app (5 minutes)

```bash
cd assistant/app
flutter pub get
flutter run --dart-define=SAMPLE_SERVER=https://<your server>
```

On an iPhone, open `ios/Runner.xcworkspace` in Xcode once and pick your team under **Signing & Capabilities**.

## 4. Talk

1. On the phone, type `amina` and tap **Talk to support**. Wait for the greeting.
2. Ask: *وين وصل طلبي رقم أربعة خمسة واحد اثنين؟* The assistant asks your server and answers that the order left the restaurant.
3. Ask for order 4513. That one is yacine's, so the server refuses and the assistant says it found nothing.
4. On the simulator, type `fatou`, open **I work here**, enter your team code and tap **See who is waiting**.
5. On the phone, say: *اندور نتكلم مع موظف من فضلك.* The assistant says someone is coming and leaves. `amina` appears on the simulator, with a summary a few seconds later.
6. Tap **Take over**. You're talking to each other.

What was said is in `data/transcripts/`, one file per conversation.

## How it works

**Server** ([PHP](server/public/index.php) or [Node](server-node/server.js)):

- `POST /support` makes a token with `agent: 'support'`. The assistant joins when the customer does. Each conversation gets its own room.
- `POST /agent/actions` answers the assistant's questions. It checks the signature, then that the order belongs to `participant.identity`, the person really in the room. The order number is only what the caller said.
- `POST /webhooks/pishift-live` hears three things: `agent.handover` puts the customer on the waiting list and tells their app, `agent.transcript` saves what was said and adds the summary, and `room_finished` takes them off the list if they give up.
- `GET /team` and `POST /team/{room}/join` are for your colleagues, behind the team code. Joining gives a normal token for the same room, without an agent.

**App** (`app/lib/`):

- [`conversation_screen.dart`](app/lib/conversation_screen.dart): `PiShiftAgentStatus` shows whether the assistant is listening, thinking or speaking, and `PiShiftCaptions` shows the words of both sides. Both come with the [Flutter SDK](https://api.live.pishift.co/docs/flutter).
- [`team_screen.dart`](app/lib/team_screen.dart): who is waiting and why.
- [`support_server.dart`](app/lib/support_server.dart): the calls to your server.

## Before you copy it into your app

- **Accounts.** People type who they are, so anyone can be amina. Your backend takes the identity from your own sign-in: the check on orders is only as good as that.
- **Colleagues.** One shared code is for a demo. Use your staff accounts, and send them a push instead of asking the server every 3 seconds.
- **Consent.** Tell people that an assistant answers and that the conversation is written down, as the home screen does, and delete transcripts when you no longer need them.
- **Storage.** The waiting list is a JSON file (PHP) or in memory (Node). Use your database.
- **Actions.** Reading is safe. For anything that costs money, have the customer confirm in the app.
- **HTTPS.** The Android app allows plain HTTP (`usesCleartextTraffic`) to reach a server on your Wi-Fi. Remove that in a real app.

## Troubleshooting

| Problem | Fix |
|---|---|
| `service_disabled` | Switch **AI agents** on under **Services**. |
| `unknown_agent` | The agent's key isn't `support`: change it in `.env` (`AGENT`). |
| `unknown_role`, or nobody hears you | Set `SPEAKER_ROLE` to one of your project's roles that may use the microphone. |
| The assistant always says it couldn't find out | PiShift Live can't reach the actions URL, or the signing secret in `.env` is another one. The server's log shows whether the request arrived. |
| Nobody appears under **Waiting for a person** | Check the webhook URL and the tunnel; the console's webhook deliveries show the error. |
| No summary | The assistant is still writing it, or the conversation was too short. The reason is shown instead. |
