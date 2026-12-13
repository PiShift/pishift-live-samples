<?php

/**
 * PiShift Live calls sample: the backend.
 *
 *   GET  /                          → {"ok", "api_url", "push": {"apns", "fcm"}}
 *   POST /devices                   {"identity", "device_id", "platform": "ios"|"android", "fcm_token", "voip_token"}
 *   POST /calls                     {"caller": {"identity", "name"}, "callee": {"identity", "name"}, "video"}
 *                                   → {"call_id", "join": {"url", "token"}}
 *   POST /calls/{id}/accept         {"identity"} → {"url", "token"}
 *   POST /calls/{id}/decline        {"identity"}
 *   POST /calls/{id}/end            {"identity"}  (the caller ending a ringing call cancels it)
 *   POST /webhooks/pishift-live     PiShift Live's webhooks: sends the pushes
 *
 * The API key, the webhook secret and the APNs and FCM keys stay here. The
 * sample has no accounts: people say who they are. A real app takes the
 * identity from its own sign-in and checks who may call whom.
 */

declare(strict_types=1);

use PiShift\Live\Client;
use PiShift\Live\Exceptions\InvalidSignatureException;
use PiShift\Live\Exceptions\PiShiftLiveException;
use PiShift\Live\Webhook;
use Sample\Apns;
use Sample\Fcm;
use Sample\Pusher;
use Sample\Store;

require __DIR__.'/../vendor/autoload.php';

const IDENTITY = '/^[A-Za-z0-9_.:@-]{1,128}$/';

$env = loadEnv(__DIR__.'/../.env');
$dataDir = __DIR__.'/../data';
$store = new Store("{$dataDir}/store.json");

header('Content-Type: application/json; charset=utf-8');

$path = (string) parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$apiUrl = $env['PISHIFT_LIVE_URL'] ?? Client::DEFAULT_URL;
$apns = apns($env, $dataDir);
$fcm = fcm($env, $dataDir);

if ($method === 'GET' && $path === '/') {
    respond(200, ['ok' => true, 'api_url' => $apiUrl, 'push' => ['apns' => $apns !== null, 'fcm' => $fcm !== null]]);
}

if ($method !== 'POST') {
    respond(404, error('not_found', 'Not found.'));
}

$body = (string) file_get_contents('php://input');

// PiShift Live → here. Verify first, answer fast: the pushes are the work.
if ($path === '/webhooks/pishift-live') {
    try {
        $event = Webhook::verify($body, $_SERVER['HTTP_X_PISHIFT_SIGNATURE'] ?? '', $env['PISHIFT_LIVE_WEBHOOK_SECRET'] ?? '');
    } catch (InvalidSignatureException $e) {
        respond(401, error('invalid_signature', $e->getMessage()));
    }

    if ($event->isCall() && $event->call !== null) {
        $seq = $event->seq ?? 0;
        // Retries and late deliveries carry an older seq: send nothing twice.
        if ($event->push !== null && $store->claimSeq($event->call->id, $seq)) {
            (new Pusher($store, $apns, $fcm, "{$dataDir}/pushes.log"))->send($event->event, $event->call->id, $event->push);
        }
    }
    http_response_code(204);
    exit;
}

if (($env['PISHIFT_LIVE_KEY'] ?? '') === '' || str_contains($env['PISHIFT_LIVE_KEY'], 'your_key')) {
    respond(500, error('not_configured', 'Set PISHIFT_LIVE_KEY in server/.env.'));
}
$live = new Client($env['PISHIFT_LIVE_KEY'], $apiUrl);
$input = json_decode($body, true);
$input = is_array($input) ? $input : [];

try {
    if ($path === '/devices') {
        $identity = identity($input['identity'] ?? null);
        $deviceId = (string) ($input['device_id'] ?? '');
        $platform = (string) ($input['platform'] ?? '');
        if (! preg_match('/^[A-Za-z0-9_-]{8,64}$/', $deviceId) || ! in_array($platform, ['ios', 'android'], true)) {
            respond(422, error('validation_failed', 'Send a device_id and a platform (ios or android).'));
        }
        $device = ['platform' => $platform, 'updated_at' => date('c')];
        foreach (['fcm_token', 'voip_token'] as $field) {
            $token = (string) ($input[$field] ?? '');
            if ($token !== '') {
                $device[$field] = substr($token, 0, 4096);
            }
        }
        $store->saveDevice($identity, $deviceId, $device);
        respond(200, ['ok' => true]);
    }

    if ($path === '/calls') {
        $caller = person($input['caller'] ?? null, 'caller');
        $callee = person($input['callee'] ?? null, 'callee');
        $started = $live->calls->start(
            caller: $caller,
            callees: [$callee],
            video: (bool) ($input['video'] ?? false),
            // A retry of the same tap returns the same call instead of ringing twice.
            idempotencyKey: isset($input['request_id']) ? substr((string) $input['request_id'], 0, 100) : null,
        );
        respond(201, ['call_id' => $started->call->id, 'join' => $started->forClient()]);
    }

    if (preg_match('#^/calls/([0-9A-Za-z]{26})/(accept|decline|end)$#', $path, $m)) {
        [, $callId, $action] = $m;
        $identity = identity($input['identity'] ?? null);
        if ($action === 'accept') {
            $join = $live->calls->accept($callId, $identity)->forClient();
            $join === null ? respond(409, error('not_joinable', 'The call is over.')) : respond(200, $join);
        }
        $action === 'decline' ? $live->calls->decline($callId, $identity) : $live->calls->end($callId, $identity);
        respond(200, ['ok' => true]);
    }
} catch (PiShiftLiveException $e) {
    // Pass PiShift Live's error code on (invalid_transition, not_in_call, …), never its details.
    $status = $e->status >= 400 && $e->status < 600 ? $e->status : 502;
    respond($status, error($e->errorCode, $e->getMessage()));
}

respond(404, error('not_found', 'Not found.'));

function identity(mixed $value): string
{
    if (! is_string($value) || ! preg_match(IDENTITY, $value)) {
        respond(422, error('validation_failed', 'Use 1–128 letters, digits or _ . : @ - for the identity.'));
    }

    return $value;
}

/** @return array{identity: string, name: string} */
function person(mixed $value, string $who): array
{
    $value = is_array($value) ? $value : [];
    $name = trim((string) ($value['name'] ?? ''));
    if (mb_strlen($name) > 60) {
        respond(422, error('validation_failed', "The {$who}'s name is too long."));
    }

    $identity = identity($value['identity'] ?? null);

    return ['identity' => $identity, 'name' => $name !== '' ? $name : $identity];
}

/** @param array<string, string> $env */
function apns(array $env, string $dataDir): ?Apns
{
    $file = $env['APNS_KEY_FILE'] ?? '';
    if ($file === '' || ($env['APNS_KEY_ID'] ?? '') === '' || ($env['APNS_TEAM_ID'] ?? '') === '' || ($env['APNS_BUNDLE_ID'] ?? '') === '') {
        return null;
    }
    $pem = is_file(path($file)) ? (string) file_get_contents(path($file)) : '';
    if ($pem === '') {
        error_log("APNS_KEY_FILE {$file} can't be read: iPhones won't ring.");

        return null;
    }
    $url = $env['APNS_URL'] ?? (($env['APNS_SANDBOX'] ?? 'true') === 'false' ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com');

    return new Apns($pem, $env['APNS_KEY_ID'], $env['APNS_TEAM_ID'], $env['APNS_BUNDLE_ID'], $url, "{$dataDir}/apns-jwt.json");
}

/** @param array<string, string> $env */
function fcm(array $env, string $dataDir): ?Fcm
{
    $file = $env['FCM_SERVICE_ACCOUNT_FILE'] ?? '';
    if ($file === '') {
        return null;
    }
    $account = is_file(path($file)) ? json_decode((string) file_get_contents(path($file)), true) : null;
    if (! is_array($account) || ! isset($account['project_id'], $account['client_email'], $account['private_key'])) {
        error_log("FCM_SERVICE_ACCOUNT_FILE {$file} is not a service account key: Android phones won't ring.");

        return null;
    }

    return new Fcm($account, $env['FCM_URL'] ?? 'https://fcm.googleapis.com', "{$dataDir}/fcm-token.json");
}

/** Relative paths in .env are from the server folder. */
function path(string $file): string
{
    return str_starts_with($file, '/') ? $file : __DIR__.'/../'.$file;
}

/** @return array{error: array{code: string, message: string}} */
function error(string $code, string $message): array
{
    return ['error' => ['code' => $code, 'message' => $message]];
}

/** @param array<string, mixed> $body */
function respond(int $status, array $body): never
{
    http_response_code($status);
    echo json_encode($body, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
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
    foreach (array_unique([...array_keys($values), 'PISHIFT_LIVE_KEY', 'PISHIFT_LIVE_URL', 'PISHIFT_LIVE_WEBHOOK_SECRET']) as $key) {
        $real = getenv($key);
        if ($real !== false && $real !== '') {
            $values[$key] = $real;
        }
    }

    return $values;
}
