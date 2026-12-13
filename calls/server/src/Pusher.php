<?php

declare(strict_types=1);

namespace Sample;

use PiShift\Live\Data\CallPush;

/**
 * Sends PiShift Live's ready push to every device of each identity in
 * push.to:
 *
 *  - Ringing on an iPhone: an APNs VoIP push to its PushKit token, so CallKit
 *    shows the call even when the app is closed.
 *  - Everything else (ringing on Android, stop-ringing everywhere): an FCM
 *    data message. iPhones get it as a background push.
 */
final class Pusher
{
    public function __construct(
        private readonly Store $store,
        private readonly ?Apns $apns,
        private readonly ?Fcm $fcm,
        private readonly string $logFile,
    ) {}

    /** @return list<array<string, mixed>> what was sent to whom, as logged */
    public function send(string $event, string $callId, CallPush $push): array
    {
        $sent = [];
        foreach ($push->to as $identity) {
            $devices = $this->store->devicesOf($identity);
            if ($devices === []) {
                $sent[] = $this->log(['event' => $event, 'call' => $callId, 'to' => $identity, 'result' => 'no devices registered']);
            }
            foreach ($devices as $deviceId => $device) {
                $sent[] = $this->log(['event' => $event, 'call' => $callId, 'to' => $identity, 'device' => $deviceId]
                    + $this->sendToDevice($identity, $deviceId, $device, $push));
            }
        }

        return $sent;
    }

    /**
     * @param  array<string, string>  $device
     * @return array<string, mixed>
     */
    private function sendToDevice(string $identity, string $deviceId, array $device, CallPush $push): array
    {
        $ios = ($device['platform'] ?? '') === 'ios';

        if ($ios && $push->isVoip()) {
            $token = $device['voip_token'] ?? '';
            if ($token === '') {
                return ['via' => 'apns-voip', 'result' => 'no VoIP token'];
            }
            if ($this->apns === null) {
                return ['via' => 'apns-voip', 'result' => 'skipped: APNs is not set up in .env'];
            }
            $response = $this->apns->send($token, self::headers($push->apns), self::payload($push->apns));
            if (Apns::tokenGone($response['status'], $response['body'])) {
                $this->store->dropToken($identity, $deviceId, 'voip_token');
            }

            return ['via' => 'apns-voip', 'token' => self::tail($token)] + self::outcome($response);
        }

        $token = $device['fcm_token'] ?? '';
        if ($token === '') {
            return ['via' => 'fcm', 'result' => 'no FCM token'];
        }
        if ($this->fcm === null) {
            return ['via' => 'fcm', 'result' => 'skipped: FCM is not set up in .env'];
        }
        $message = ['token' => $token, ...$push->fcm];
        if ($ios) {
            // A data-only message reaches an iPhone as a silent background push.
            $message['apns'] = [
                'headers' => ['apns-push-type' => 'background', 'apns-priority' => '5'],
                'payload' => ['aps' => ['content-available' => 1]],
            ];
        }
        $response = $this->fcm->send($message);
        if (Fcm::tokenGone($response['status'], $response['body'])) {
            $this->store->dropToken($identity, $deviceId, 'fcm_token');
        }

        return ['via' => 'fcm', 'token' => self::tail($token)] + self::outcome($response);
    }

    /**
     * @param  array{status: int, body: string}  $response
     * @return array<string, mixed>
     */
    private static function outcome(array $response): array
    {
        $ok = $response['status'] >= 200 && $response['status'] < 300;

        return ['status' => $response['status'], 'result' => $ok ? 'sent' : 'failed: '.substr($response['body'], 0, 200)];
    }

    /**
     * @param  array<string, mixed>  $apns
     * @return array<string, mixed>
     */
    private static function headers(array $apns): array
    {
        return is_array($apns['headers'] ?? null) ? $apns['headers'] : [];
    }

    /**
     * @param  array<string, mixed>  $apns
     * @return array<string, mixed>
     */
    private static function payload(array $apns): array
    {
        return is_array($apns['payload'] ?? null) ? $apns['payload'] : [];
    }

    /** Tokens are secrets of a sort: logs show only their end. */
    private static function tail(string $token): string
    {
        return '…'.substr($token, -6);
    }

    /**
     * @param  array<string, mixed>  $entry
     * @return array<string, mixed>
     */
    private function log(array $entry): array
    {
        $entry = ['at' => date('c')] + $entry;
        $line = (string) json_encode($entry, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
        file_put_contents($this->logFile, $line."\n", FILE_APPEND | LOCK_EX);
        error_log('push '.$line);

        return $entry;
    }
}
