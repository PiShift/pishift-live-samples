<?php

/**
 * PiShift Live services sample: the backend for the live streaming, audio
 * room and meeting screens of the sample app.
 *
 * The API key stays here. Whoever starts a live, opens an audio room or
 * schedules a meeting gets a `host_key`; host actions (bring up, mute,
 * admit, end…) need it. A real app checks its own signed-in user instead.
 *
 *   GET  /                                 → {"ok": true}
 *
 *   POST /lives                {name, title}            → {live, join, host_key}
 *   GET  /lives                                         → {lives}
 *   POST /lives/{id}/join      {name}                   → {live, join}
 *   POST /lives/{id}/end                     [host]     → {live}
 *
 *   POST /audio-rooms          {name, title, seats}     → {audio_room, join, host_key}
 *   GET  /audio-rooms                                   → {audio_rooms}
 *   POST /audio-rooms/{id}/join {name}                  → {audio_room, join}
 *   POST /audio-rooms/{id}/mute {identity}   [host]     → {ok}
 *   POST /audio-rooms/{id}/close              [host]    → {audio_room}
 *
 *   POST /stage/{room}/{action} {identity, seat?} [host] → bring, send-back, invite, lower-hand, lock, unlock
 *
 *   POST /meetings             {name, title, starts_in_minutes, duration_minutes, lobby, passcode} → {meeting, host_key}
 *   GET  /meetings                                      → {meetings}
 *   POST /meetings/{id}/join   {name, passcode, host_key?} → {meeting, join}
 *   GET  /meetings/{id}/waiting               [host]    → {waiting}
 *   POST /meetings/{id}/{admit|deny|mute|remove} {identity} [host]
 *   POST /meetings/{id}/mute-all              [host]
 *   POST /meetings/{id}/screen-share {who: everyone|host} [host]
 *   POST /meetings/{id}/end                   [host]
 *
 * Host actions take the key in the X-Host-Key header.
 */

declare(strict_types=1);

use PiShift\Live\Client;
use PiShift\Live\Data\AudioRoom;
use PiShift\Live\Data\Live;
use PiShift\Live\Data\Meeting;
use PiShift\Live\Data\Token;
use PiShift\Live\Exceptions\PiShiftLiveException;

require __DIR__.'/../vendor/autoload.php';

$env = loadEnv(__DIR__.'/../.env');

header('Content-Type: application/json; charset=utf-8');

$path = rtrim((string) parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH), '/') ?: '/';
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

if ($method === 'GET' && $path === '/') {
    respond(200, ['ok' => true]);
}

if (($env['PISHIFT_LIVE_KEY'] ?? '') === '' || str_contains($env['PISHIFT_LIVE_KEY'], 'your_key')) {
    respond(500, ['error' => ['code' => 'not_configured', 'message' => 'Set PISHIFT_LIVE_KEY in server/.env.']]);
}

$input = json_decode((string) file_get_contents('php://input'), true);
$input = is_array($input) ? $input : [];
$live = new Client($env['PISHIFT_LIVE_KEY'], $env['PISHIFT_LIVE_URL'] ?? Client::DEFAULT_URL);
$hosts = new Hosts(__DIR__.'/../storage/hosts.json');
$hostKey = (string) ($_SERVER['HTTP_X_HOST_KEY'] ?? ($input['host_key'] ?? ''));

$id = '([0-9a-z]{26})';
$identityPattern = '/^[A-Za-z0-9_.:@-]{1,128}$/';

try {
    // Lives
    if ($method === 'POST' && $path === '/lives') {
        $host = person($input);
        $started = $live->lives->start(host: $host, title: title($input, 'Live'), chat: true);
        $key = $hosts->add('live', $started->live->id, $host['identity']);
        respond(201, ['live' => liveOut($started->live), 'join' => joinOut($started->join), 'host_key' => $key]);
    }
    if ($method === 'GET' && $path === '/lives') {
        respond(200, ['lives' => array_map('liveOut', $live->lives->list(state: 'open')->lives)]);
    }
    if ($method === 'POST' && preg_match("#^/lives/{$id}/join$#", $path, $m)) {
        $joined = $live->lives->join($m[1], person($input)['identity'], name: name($input));
        respond(200, ['live' => liveOut($joined->live), 'join' => joinOut($joined->join)]);
    }
    if ($method === 'POST' && preg_match("#^/lives/{$id}/end$#", $path, $m)) {
        $hosts->check('live', $m[1], $hostKey);
        respond(200, ['live' => liveOut($live->lives->end($m[1]))]);
    }

    // Audio rooms
    if ($method === 'POST' && $path === '/audio-rooms') {
        $host = person($input);
        $seats = max(1, min(50, (int) ($input['seats'] ?? 6)));
        $opened = $live->audioRooms->open($host, title: title($input, 'Audio room'), seats: $seats);
        $key = $hosts->add('audio', $opened->audioRoom->id, $host['identity']);
        respond(201, ['audio_room' => audioOut($opened->audioRoom), 'join' => joinOut($opened->join), 'host_key' => $key]);
    }
    if ($method === 'GET' && $path === '/audio-rooms') {
        respond(200, ['audio_rooms' => array_map('audioOut', $live->audioRooms->list(state: 'active')->audioRooms)]);
    }
    if ($method === 'POST' && preg_match("#^/audio-rooms/{$id}/join$#", $path, $m)) {
        $joined = $live->audioRooms->join($m[1], person($input)['identity'], name: name($input));
        respond(200, ['audio_room' => audioOut($joined->audioRoom), 'join' => joinOut($joined->join)]);
    }
    if ($method === 'POST' && preg_match("#^/audio-rooms/{$id}/mute$#", $path, $m)) {
        $hosts->check('audio', $m[1], $hostKey);
        $live->audioRooms->mute($m[1], identity($input, $identityPattern));
        respond(200, ['ok' => true]);
    }
    if ($method === 'POST' && preg_match("#^/audio-rooms/{$id}/close$#", $path, $m)) {
        $hosts->check('audio', $m[1], $hostKey);
        respond(200, ['audio_room' => audioOut($live->audioRooms->close($m[1]))]);
    }

    // The stage of a live or an audio room: only its host moves people.
    if ($method === 'POST' && preg_match("#^/stage/(live|audio)_{$id}/(bring|send-back|invite|lower-hand|lock|unlock)$#", $path, $m)) {
        [, $kind, $serviceId, $action] = $m;
        $hosts->check($kind, $serviceId, $hostKey);
        $room = "{$kind}_{$serviceId}";
        $seat = isset($input['seat']) ? (int) $input['seat'] : null;
        match ($action) {
            'bring' => $live->stage->bring($room, identity($input, $identityPattern), $seat),
            'invite' => $live->stage->invite($room, identity($input, $identityPattern), $seat),
            'send-back' => $live->stage->sendBack($room, identity($input, $identityPattern)),
            'lower-hand' => $live->stage->lowerHand($room, identity($input, $identityPattern)),
            'lock' => $live->stage->lockSeat($room, (int) $seat),
            'unlock' => $live->stage->unlockSeat($room, (int) $seat),
        };
        respond(200, ['ok' => true]);
    }

    // Meetings
    if ($method === 'POST' && $path === '/meetings') {
        $host = person($input);
        $startsIn = max(0, min(60 * 24 * 30, (int) ($input['starts_in_minutes'] ?? 0)));
        $meeting = $live->meetings->schedule(
            host: $host,
            title: title($input, 'Meeting'),
            startsAt: new DateTimeImmutable("+{$startsIn} minutes"),
            durationMinutes: max(5, min(1440, (int) ($input['duration_minutes'] ?? 60))),
            passcode: ($input['passcode'] ?? '') !== '' ? (string) $input['passcode'] : null,
            lobby: (bool) ($input['lobby'] ?? true),
        );
        $key = $hosts->add('meeting', $meeting->id, $host['identity']);
        respond(201, ['meeting' => meetingOut($meeting), 'host_key' => $key]);
    }
    if ($method === 'GET' && $path === '/meetings') {
        respond(200, ['meetings' => array_map('meetingOut', $live->meetings->list(state: 'open')->meetings)]);
    }
    if ($method === 'POST' && preg_match("#^/meetings/{$id}/join$#", $path, $m)) {
        // The host joins as the host: their identity comes from the host key, never from the app.
        $identity = $hostKey !== '' ? $hosts->check('meeting', $m[1], $hostKey) : person($input)['identity'];
        $joined = $live->meetings->join($m[1], $identity, name: name($input), passcode: ($input['passcode'] ?? '') ?: null);
        respond(200, ['meeting' => meetingOut($joined->meeting), 'join' => joinOut($joined->join)]);
    }
    if ($method === 'GET' && preg_match("#^/meetings/{$id}/waiting$#", $path, $m)) {
        $hosts->check('meeting', $m[1], $hostKey);
        respond(200, ['waiting' => array_map(fn ($p) => ['identity' => $p->identity, 'name' => $p->name], $live->meetings->participants($m[1], status: 'waiting'))]);
    }
    if ($method === 'POST' && preg_match("#^/meetings/{$id}/(admit|deny|mute|remove)$#", $path, $m)) {
        $hosts->check('meeting', $m[1], $hostKey);
        $who = identity($input, $identityPattern);
        match ($m[2]) {
            'admit' => $live->meetings->admit($m[1], $who),
            'deny' => $live->meetings->deny($m[1], $who),
            'mute' => $live->meetings->mute($m[1], $who),
            'remove' => $live->meetings->removeParticipant($m[1], $who),
        };
        respond(200, ['ok' => true]);
    }
    if ($method === 'POST' && preg_match("#^/meetings/{$id}/mute-all$#", $path, $m)) {
        $hosts->check('meeting', $m[1], $hostKey);
        respond(200, ['muted' => $live->meetings->muteAll($m[1])]);
    }
    if ($method === 'POST' && preg_match("#^/meetings/{$id}/screen-share$#", $path, $m)) {
        $hosts->check('meeting', $m[1], $hostKey);
        $who = ($input['who'] ?? '') === 'host' ? 'host' : 'everyone';
        respond(200, ['meeting' => meetingOut($live->meetings->update($m[1], ['screen_share' => $who]))]);
    }
    if ($method === 'POST' && preg_match("#^/meetings/{$id}/end$#", $path, $m)) {
        $hosts->check('meeting', $m[1], $hostKey);
        respond(200, ['meeting' => meetingOut($live->meetings->end($m[1]))]);
    }
} catch (PiShiftLiveException $e) {
    // Pass PiShift Live's error code on (meeting_not_open, wrong_passcode, not_in_room…), never its details.
    $status = $e->status >= 400 && $e->status < 600 ? $e->status : 502;
    respond($status, ['error' => ['code' => $e->errorCode, 'message' => $e->getMessage()]]);
}

respond(404, ['error' => ['code' => 'not_found', 'message' => 'No such endpoint; see the list at the top of public/index.php.']]);

/** @return array<string, mixed>|null The way in for the app: never the API key. */
function joinOut(?Token $join): ?array
{
    global $env;

    return $join === null ? null : [
        'url' => $join->url, 'token' => $join->token, 'room' => $join->room,
        'identity' => $join->identity, 'role' => $join->role,
        // Where the app's SDK sends quality reports and stage actions
        'api_url' => $env['PISHIFT_LIVE_URL'] ?? Client::DEFAULT_URL,
    ];
}

/** @return array<string, mixed> */
function liveOut(Live $l): array
{
    return ['id' => $l->id, 'room' => $l->room, 'state' => $l->state, 'title' => $l->title, 'host' => $l->hostName ?? $l->host, 'viewers' => $l->viewers];
}

/** @return array<string, mixed> */
function audioOut(AudioRoom $r): array
{
    return [
        'id' => $r->id, 'room' => $r->room, 'state' => $r->state, 'title' => $r->title, 'host' => $r->hostName ?? $r->host,
        'seats' => $r->seats, 'locked_seats' => $r->lockedSeats, 'speakers' => $r->speakers, 'listeners' => $r->listeners,
    ];
}

/** @return array<string, mixed> */
function meetingOut(Meeting $m): array
{
    return [
        'id' => $m->id, 'room' => $m->room, 'state' => $m->state, 'title' => $m->title, 'host' => $m->hostName ?? $m->host,
        'starts_at' => $m->startsAt?->format(DATE_ATOM), 'join_opens_at' => $m->joinOpensAt?->format(DATE_ATOM),
        'duration_minutes' => $m->durationMinutes, 'lobby' => $m->lobby, 'has_passcode' => $m->hasPasscode,
        'screen_share' => $m->screenShare, 'participants' => $m->participants,
    ];
}

/** @param array<string, mixed> $input */
function name(array $input): string
{
    $name = trim((string) ($input['name'] ?? ''));
    if ($name === '' || mb_strlen($name) > 60) {
        respond(422, ['error' => ['code' => 'validation_failed', 'message' => 'Type a name of up to 60 characters.', 'fields' => ['name' => ['Type a name of up to 60 characters.']]]]);
    }

    return $name;
}

/**
 * Who is asking. A real app uses its signed-in user's id; the sample has no accounts.
 *
 * @param  array<string, mixed>  $input
 * @return array{identity: string, name: string}
 */
function person(array $input): array
{
    return ['identity' => 'user-'.bin2hex(random_bytes(6)), 'name' => name($input)];
}

/** @param array<string, mixed> $input */
function title(array $input, string $default): string
{
    $title = trim((string) ($input['title'] ?? ''));

    return $title === '' ? $default : mb_substr($title, 0, 100);
}

/** @param array<string, mixed> $input */
function identity(array $input, string $pattern): string
{
    $identity = (string) ($input['identity'] ?? '');
    if (! preg_match($pattern, $identity)) {
        respond(422, ['error' => ['code' => 'validation_failed', 'message' => 'Say whose identity.', 'fields' => ['identity' => ['Required.']]]]);
    }

    return $identity;
}

/** @param array<string, mixed> $body */
function respond(int $status, array $body): never
{
    http_response_code($status);
    echo json_encode($body, JSON_UNESCAPED_SLASHES);
    exit;
}

/** Host keys, so only the person who started something can run it. A real app checks its own users. */
final class Hosts
{
    public function __construct(private readonly string $file) {}

    public function add(string $kind, string $id, string $identity): string
    {
        $key = bin2hex(random_bytes(16));
        $this->update(function (array $all) use ($kind, $id, $identity, $key): array {
            $all["{$kind}:{$id}"] = ['key' => hash('sha256', $key), 'identity' => $identity];

            return $all;
        });

        return $key;
    }

    /** @return string the host's identity */
    public function check(string $kind, string $id, string $key): string
    {
        $entry = $this->read()["{$kind}:{$id}"] ?? null;
        if ($entry === null || $key === '' || ! hash_equals($entry['key'], hash('sha256', $key))) {
            respond(403, ['error' => ['code' => 'not_the_host', 'message' => 'Only the host can do that.']]);
        }

        return $entry['identity'];
    }

    /** @return array<string, array{key: string, identity: string}> */
    private function read(): array
    {
        $data = is_file($this->file) ? json_decode((string) file_get_contents($this->file), true) : [];

        return is_array($data) ? $data : [];
    }

    /** @param callable(array<string, array{key: string, identity: string}>): array<string, array{key: string, identity: string}> $change */
    private function update(callable $change): void
    {
        $handle = fopen($this->file, 'c+');
        if ($handle === false) {
            respond(500, ['error' => ['code' => 'storage', 'message' => 'Cannot write server/storage/hosts.json.']]);
        }
        flock($handle, LOCK_EX);
        $data = json_decode((string) stream_get_contents($handle), true);
        $next = $change(is_array($data) ? $data : []);
        ftruncate($handle, 0);
        rewind($handle);
        fwrite($handle, (string) json_encode($next));
        flock($handle, LOCK_UN);
        fclose($handle);
    }
}

/** @return array<string, string> Settings from .env; real environment variables win. */
function loadEnv(string $file): array
{
    $values = [];
    foreach (is_file($file) ? (file($file, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: []) : [] as $line) {
        if (! str_starts_with(trim($line), '#') && str_contains($line, '=')) {
            [$key, $value] = array_map('trim', explode('=', $line, 2));
            $values[$key] = trim($value, '"\'');
        }
    }
    foreach (['PISHIFT_LIVE_KEY', 'PISHIFT_LIVE_URL'] as $key) {
        $real = getenv($key);
        if ($real !== false && $real !== '') {
            $values[$key] = $real;
        }
    }

    return $values;
}
