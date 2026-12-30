<?php

/**
 * PiShift Live support assistant sample: the backend.
 *
 *   GET  /                        → {"ok": true}
 *   POST /support {name}          → {url, token, room, api_url}   a customer talks to the assistant
 *   GET  /team                    → {waiting: [...]}              customers waiting for a person
 *   POST /team/{room}/join {name} → {url, token, room, api_url}   a colleague takes one over
 *
 *   POST /agent/actions           PiShift Live asks for the assistant: where is this order?
 *   POST /webhooks/pishift-live   PiShift Live says: it hands over, it left, this was said
 *
 * The /team calls need the team's code in the X-Team-Code header. The API key
 * and the signing secret stay here. The sample has no accounts: people say who
 * they are. A real app takes the identity from its own sign-in.
 */

declare(strict_types=1);

use PiShift\Live\Client;
use PiShift\Live\Data\Token;
use PiShift\Live\Data\WebhookEvent;
use PiShift\Live\Exceptions\InvalidSignatureException;
use PiShift\Live\Exceptions\PiShiftLiveException;
use PiShift\Live\Webhook;
use Sample\Store;

require __DIR__.'/../vendor/autoload.php';

/** Stands in for your database: each order belongs to one customer. */
const ORDERS = [
    '4512' => ['customer' => 'amina', 'status' => 'left the restaurant', 'arrives_in_minutes' => 10],
    '4513' => ['customer' => 'yacine', 'status' => 'being prepared', 'arrives_in_minutes' => 35],
];

$env = loadEnv(__DIR__.'/../.env');
$dataDir = __DIR__.'/../data';
$store = new Store("{$dataDir}/waiting.json");

$path = (string) parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$body = (string) file_get_contents('php://input');

if ($method === 'GET' && $path === '/') {
    respond(200, ['ok' => true]);
}
if (($env['PISHIFT_LIVE_KEY'] ?? '') === '' || str_contains($env['PISHIFT_LIVE_KEY'], 'your_key')) {
    fail(500, 'not_configured', 'Set PISHIFT_LIVE_KEY in server/.env.');
}

$apiUrl = $env['PISHIFT_LIVE_URL'] ?? Client::DEFAULT_URL;
$live = new Client($env['PISHIFT_LIVE_KEY'], $apiUrl);
$role = $env['SPEAKER_ROLE'] ?? 'speaker';

try {
    // ---------------------------------------------------------- PiShift Live asks and tells

    if ($method === 'POST' && $path === '/agent/actions') {
        $event = verified($body, $env);
        // Who is really in the room, or null when that isn't sure. The order number
        // is only what the caller said: anyone can say someone else's.
        $customer = customerOf($event->identity());

        if ($event->action === 'order_status') {
            $order = ORDERS[(string) ($event->arguments['order_number'] ?? '')] ?? null;
            if ($order === null || $order['customer'] !== $customer) {
                respond(404, ['error' => 'This customer has no order with this number']);
            }
            unset($order['customer']);
            respond(200, $order);
        }
        respond(400, ['error' => 'Unknown action']);
    }

    if ($method === 'POST' && $path === '/webhooks/pishift-live') {
        $event = verified($body, $env);
        $room = (string) $event->room;

        if ($event->event === WebhookEvent::AGENT_HANDOVER) {
            // Tell the customer's app. Refused when the room is gone, so a late retry
            // doesn't list a customer who already left.
            $live->rooms->sendData($room, '{"type":"handover"}', topic: 'support');
            // Ring your colleagues here too.
            $store->update(fn (array $rooms) => $rooms + [$room => [
                'room' => $room,
                'customer' => customerOf($event->identity()) ?? 'someone',
                'reason' => $event->reason,
                'summary' => null,
                'since' => date(DATE_ATOM),
            ]]);
        }

        if ($event->event === WebhookEvent::AGENT_TRANSCRIPT && $event->transcript !== null) {
            // PiShift Live keeps no copy: keep it here, or don't.
            if (! is_dir("{$dataDir}/transcripts")) {
                mkdir("{$dataDir}/transcripts", 0700, true);
            }
            file_put_contents(
                "{$dataDir}/transcripts/{$room}.json",
                json_encode(['room' => $room, 'customer' => customerOf($event->identity()), ...(array) $event->transcript], JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE),
            );
            $summary = $event->transcript->summary;
            $store->update(fn (array $rooms) => isset($rooms[$room]) ? [...$rooms, $room => [...$rooms[$room], 'summary' => $summary]] : $rooms);
        }

        if ($event->event === 'room_finished') {
            // The customer gave up waiting.
            $store->update(fn (array $rooms) => array_diff_key($rooms, [$room => true]));
        }
        http_response_code(204);
        exit;
    }

    // ---------------------------------------------------------- The app

    if ($method === 'POST' && $path === '/support') {
        $name = name($body);
        // One conversation, one room.
        ticket($live->tokens->create(
            room: 'support-'.bin2hex(random_bytes(6)),
            identity: 'customer-'.$name,
            role: $role,
            name: $name,
            agent: $env['AGENT'] ?? 'support',
        ), $apiUrl);
    }

    if ($path === '/team' || str_starts_with($path, '/team/')) {
        $code = $env['TEAM_CODE'] ?? '';
        if ($code === '' || ! hash_equals($code, (string) ($_SERVER['HTTP_X_TEAM_CODE'] ?? ''))) {
            fail(403, 'wrong_code', $code === '' ? 'Set TEAM_CODE in server/.env.' : 'That code is not right.');
        }
        if ($method === 'GET' && $path === '/team') {
            respond(200, ['waiting' => array_values($store->waiting())]);
        }
        if ($method === 'POST' && preg_match('#^/team/(support-[0-9a-f]{12})/join$#', $path, $m)) {
            $name = name($body);
            $taken = false;
            $store->update(function (array $rooms) use ($m, &$taken) {
                $taken = isset($rooms[$m[1]]);

                return array_diff_key($rooms, [$m[1] => true]);
            });
            if (! $taken) {
                fail(409, 'already_taken', 'A colleague answered, or the customer left.');
            }
            ticket($live->tokens->create(room: $m[1], identity: 'team-'.$name, role: $role, name: $name), $apiUrl);
        }
    }
} catch (PiShiftLiveException $e) {
    // Pass PiShift Live's error code on (unknown_agent, service_disabled, …).
    fail($e->status >= 400 && $e->status < 600 ? $e->status : 502, $e->errorCode, $e->getMessage());
}

fail(404, 'not_found', 'No such page.');

/** @param array<string, string> $env */
function verified(string $body, array $env): WebhookEvent
{
    try {
        return Webhook::verify($body, $_SERVER['HTTP_X_PISHIFT_SIGNATURE'] ?? '', $env['PISHIFT_LIVE_WEBHOOK_SECRET'] ?? '');
    } catch (InvalidSignatureException $e) {
        fail(401, 'invalid_signature', $e->getMessage());
    }
}

/** "customer-amina" → "amina": how this sample builds identities. */
function customerOf(?string $identity): ?string
{
    return $identity !== null && str_starts_with($identity, 'customer-') ? substr($identity, 9) : null;
}

function name(string $body): string
{
    $input = json_decode($body, true);
    $name = strtolower(trim((string) (is_array($input) ? ($input['name'] ?? '') : '')));
    if (! preg_match('/^[a-z0-9]{1,30}$/', $name)) {
        fail(422, 'validation_failed', 'Type a name with letters and digits only.');
    }

    return $name;
}

function ticket(Token $token, string $apiUrl): never
{
    respond(200, [...$token->forClient(), 'room' => $token->room, 'api_url' => $apiUrl]);
}

function fail(int $status, string $code, string $message): never
{
    respond($status, ['error' => ['code' => $code, 'message' => $message]]);
}

/** @param array<string, mixed> $body */
function respond(int $status, array $body): never
{
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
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
    foreach (['PISHIFT_LIVE_KEY', 'PISHIFT_LIVE_WEBHOOK_SECRET', 'PISHIFT_LIVE_URL', 'AGENT', 'SPEAKER_ROLE', 'TEAM_CODE'] as $key) {
        $real = getenv($key);
        if ($real !== false && $real !== '') {
            $values[$key] = $real;
        }
    }

    return $values;
}
