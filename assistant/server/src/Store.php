<?php

declare(strict_types=1);

namespace Sample;

/**
 * A JSON file standing in for your database: the customers waiting for a
 * person. Changes are locked, so concurrent requests don't lose each other's.
 */
final class Store
{
    public function __construct(private readonly string $file) {}

    /** @return array<string, array<string, string|null>> by room */
    public function waiting(): array
    {
        return $this->update(fn (array $rooms) => $rooms);
    }

    /**
     * @param  callable(array<string, array<string, string|null>>): array<string, array<string, string|null>>  $change
     * @return array<string, array<string, string|null>>
     */
    public function update(callable $change): array
    {
        if (! is_dir(dirname($this->file))) {
            mkdir(dirname($this->file), 0700, true);
        }
        $handle = fopen($this->file, 'c+') ?: throw new \RuntimeException("Can't open {$this->file}.");

        try {
            flock($handle, LOCK_EX);
            $rooms = json_decode((string) stream_get_contents($handle), true);
            $rooms = is_array($rooms) ? $rooms : [];
            $changed = $change($rooms);
            if ($changed !== $rooms) {
                ftruncate($handle, 0);
                rewind($handle);
                fwrite($handle, (string) json_encode($changed, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE));
            }

            return $changed;
        } finally {
            fclose($handle); // unlocks too
        }
    }
}
