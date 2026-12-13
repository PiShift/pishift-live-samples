<?php

declare(strict_types=1);

namespace Sample;

/**
 * A JSON file standing in for your database: each person's devices, and the
 * last webhook seq seen per call. Changes are locked, so concurrent requests
 * don't lose each other's writes.
 */
final class Store
{
    public function __construct(private readonly string $file) {}

    /** @return array{devices: array<string, array<string, array<string, string>>>, seq: array<string, int>} */
    public function read(): array
    {
        return $this->update(fn (array $data) => $data);
    }

    /**
     * @param  callable(array{devices: array<string, array<string, array<string, string>>>, seq: array<string, int>}): array{devices: array<string, array<string, array<string, string>>>, seq: array<string, int>}  $change
     * @return array{devices: array<string, array<string, array<string, string>>>, seq: array<string, int>}
     */
    public function update(callable $change): array
    {
        if (! is_dir(dirname($this->file))) {
            mkdir(dirname($this->file), 0700, true);
        }
        $handle = fopen($this->file, 'c+');
        if ($handle === false) {
            throw new \RuntimeException("Can't open {$this->file}.");
        }

        try {
            flock($handle, LOCK_EX);
            $raw = stream_get_contents($handle);
            $decoded = json_decode($raw === false || $raw === '' ? '{}' : $raw, true);
            $data = [
                'devices' => is_array($decoded['devices'] ?? null) ? $decoded['devices'] : [],
                'seq' => is_array($decoded['seq'] ?? null) ? $decoded['seq'] : [],
            ];
            $changed = $change($data);
            if ($changed !== $data) {
                ftruncate($handle, 0);
                rewind($handle);
                fwrite($handle, (string) json_encode($changed, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES));
                fflush($handle);
            }

            return $changed;
        } finally {
            flock($handle, LOCK_UN);
            fclose($handle);
        }
    }

    /** @param array<string, string> $device */
    public function saveDevice(string $identity, string $deviceId, array $device): void
    {
        $this->update(function (array $data) use ($identity, $deviceId, $device) {
            // A device belongs to one person: signing in as someone else moves it.
            // A push token belongs to one device: a phone keeps its token when the
            // app is reinstalled (with a new device id), so drop the old entry.
            $tokens = array_filter([$device['fcm_token'] ?? null, $device['voip_token'] ?? null]);
            foreach ($data['devices'] as $owner => $devices) {
                unset($data['devices'][$owner][$deviceId]);
                foreach ($devices as $id => $other) {
                    if (array_intersect($tokens, array_filter([$other['fcm_token'] ?? null, $other['voip_token'] ?? null])) !== []) {
                        unset($data['devices'][$owner][$id]);
                    }
                }
                if ($data['devices'][$owner] === []) {
                    unset($data['devices'][$owner]);
                }
            }
            $data['devices'][$identity][$deviceId] = $device;

            return $data;
        });
    }

    /** @return array<string, array<string, string>> device id → device */
    public function devicesOf(string $identity): array
    {
        return $this->read()['devices'][$identity] ?? [];
    }

    /** Forget a token the push service says is gone. */
    public function dropToken(string $identity, string $deviceId, string $field): void
    {
        $this->update(function (array $data) use ($identity, $deviceId, $field) {
            unset($data['devices'][$identity][$deviceId][$field]);

            return $data;
        });
    }

    /**
     * Records a call event's seq. False when it isn't newer than the last one
     * seen for that call: a retry or a stale delivery to ignore.
     */
    public function claimSeq(string $callId, int $seq): bool
    {
        $fresh = false;
        $this->update(function (array $data) use ($callId, $seq, &$fresh) {
            if ($seq <= ($data['seq'][$callId] ?? 0)) {
                return $data;
            }
            $fresh = true;
            unset($data['seq'][$callId]);
            $data['seq'][$callId] = $seq;
            // Keep the file small: only recent calls matter.
            $data['seq'] = array_slice($data['seq'], -500, null, true);

            return $data;
        });

        return $fresh;
    }
}
