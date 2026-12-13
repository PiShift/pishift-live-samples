<?php

/**
 * PiShift Live rooms sample: the token server.
 *
 *   GET  /        → {"ok": true}
 *   POST /token   {"name": "Aicha", "room": "demo", "listener": false, "passcode": ""}
 *                 → {"url", "token", "room", "identity", "role", "api_url"}
 *
 * The API key stays here. The app never sees it, and the role is decided
 * here, never taken from the app.
 */

declare(strict_types=1);

use PiShift\Live\Client;
use PiShift\Live\Exceptions\PiShiftLiveException;

require __DIR__.'/../vendor/autoload.php';

$env = loadEnv(__DIR__.'/../.env');

header('Content-Type: application/json; charset=utf-8');

$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

if ($method === 'GET' && $path === '/') {
    respond(200, ['ok' => true]);
}

if ($method !== 'POST' || $path !== '/token') {
    respond(404, ['error' => ['code' => 'not_found', 'message' => 'Use POST /token.']]);
}

if (($env['PISHIFT_LIVE_KEY'] ?? '') === '' || str_contains($env['PISHIFT_LIVE_KEY'], 'your_key')) {
    respond(500, ['error' => ['code' => 'not_configured', 'message' => 'Set PISHIFT_LIVE_KEY in server/.env.']]);
}

$input = json_decode((string) file_get_contents('php://input'), true);
$input = is_array($input) ? $input : [];

$name = trim((string) ($input['name'] ?? ''));
$room = trim((string) ($input['room'] ?? ''));
$listener = (bool) ($input['listener'] ?? false);
$passcode = (string) ($input['passcode'] ?? '');

$fields = [];
if ($name === '' || mb_strlen($name) > 60) {
    $fields['name'] = ['Type a name of up to 60 characters.'];
}
if (! preg_match('/^[A-Za-z0-9_-]{1,64}$/', $room)) {
    $fields['room'] = ['Use 1–64 letters, digits, "-" or "_".'];
}
if ($fields !== []) {
    respond(422, ['error' => ['code' => 'validation_failed', 'message' => 'Check the highlighted fields.', 'fields' => $fields]]);
}

$required = $env['JOIN_PASSCODE'] ?? '';
if ($required !== '' && ! hash_equals($required, $passcode)) {
    respond(403, ['error' => ['code' => 'wrong_passcode', 'message' => 'That passcode is not right.']]);
}

$apiUrl = $env['PISHIFT_LIVE_URL'] ?? Client::DEFAULT_URL;
$live = new Client($env['PISHIFT_LIVE_KEY'], $apiUrl);

try {
    $token = $live->tokens->create(
        room: $room,
        // A real app uses its own user id here. The sample has no accounts.
        identity: 'user-'.bin2hex(random_bytes(6)),
        role: $listener ? ($env['LISTENER_ROLE'] ?? 'listener') : ($env['SPEAKER_ROLE'] ?? 'speaker'),
        name: $name,
    );
} catch (PiShiftLiveException $e) {
    // Pass PiShift Live's error code on (room_full, unknown_role, …), but never its details.
    $status = $e->status >= 400 && $e->status < 600 ? $e->status : 502;
    respond($status, ['error' => ['code' => $e->errorCode, 'message' => $e->getMessage()]]);
}

respond(200, [
    'url' => $token->url,
    'token' => $token->token,
    'room' => $token->room,
    'identity' => $token->identity,
    'role' => $token->role,
    'api_url' => $apiUrl,
]);

/** @param array<string, mixed> $body */
function respond(int $status, array $body): never
{
    http_response_code($status);
    echo json_encode($body, JSON_UNESCAPED_SLASHES);
    exit;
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
    foreach (['PISHIFT_LIVE_KEY', 'PISHIFT_LIVE_URL', 'SPEAKER_ROLE', 'LISTENER_ROLE', 'JOIN_PASSCODE'] as $key) {
        $real = getenv($key);
        if ($real !== false && $real !== '') {
            $values[$key] = $real;
        }
    }

    return $values;
}
