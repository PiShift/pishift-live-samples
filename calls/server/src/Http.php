<?php

declare(strict_types=1);

namespace Sample;

/** A small curl wrapper: HTTP/2 when the server offers it (APNs needs it). */
final class Http
{
    /**
     * @param  array<string, string>  $headers
     * @return array{status: int, body: string}
     */
    public static function post(string $url, array $headers, string $body, int $timeout = 5): array
    {
        $curl = curl_init($url);
        curl_setopt_array($curl, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $body,
            CURLOPT_HTTPHEADER => array_map(fn ($k, $v) => "{$k}: {$v}", array_keys($headers), $headers),
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_HTTP_VERSION => str_starts_with($url, 'https://') ? CURL_HTTP_VERSION_2TLS : CURL_HTTP_VERSION_1_1,
            CURLOPT_CONNECTTIMEOUT => 3,
            CURLOPT_TIMEOUT => $timeout,
        ]);
        $response = curl_exec($curl);
        $status = (int) curl_getinfo($curl, CURLINFO_RESPONSE_CODE);
        $error = curl_error($curl);
        curl_close($curl);

        if ($response === false) {
            return ['status' => 0, 'body' => $error];
        }

        return ['status' => $status, 'body' => (string) $response];
    }

    public static function base64url(string $bytes): string
    {
        return rtrim(strtr(base64_encode($bytes), '+/', '-_'), '=');
    }
}
