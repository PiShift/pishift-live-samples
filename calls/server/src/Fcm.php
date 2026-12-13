<?php

declare(strict_types=1);

namespace Sample;

/**
 * Sends messages through Firebase Cloud Messaging's HTTP v1 API, signed in
 * with a service account (its JSON key file). The OAuth token is cached until
 * a minute before it expires.
 */
final class Fcm
{
    /** @param array{project_id: string, client_email: string, private_key: string, token_uri?: string} $account */
    public function __construct(
        private readonly array $account,
        private readonly string $url,
        private readonly string $cacheFile,
    ) {}

    /**
     * @param  array<string, mixed>  $message  an FCM message, with `token`
     * @return array{status: int, body: string}
     */
    public function send(array $message): array
    {
        $token = $this->accessToken();
        if ($token === null) {
            return ['status' => 0, 'body' => 'Could not get an FCM access token: check FCM_SERVICE_ACCOUNT_FILE.'];
        }

        return Http::post(
            rtrim($this->url, '/')."/v1/projects/{$this->account['project_id']}/messages:send",
            ['authorization' => "Bearer {$token}", 'content-type' => 'application/json'],
            (string) json_encode(['message' => $message], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE),
        );
    }

    /** FCM's answer for a token that no longer works: forget it. */
    public static function tokenGone(int $status, string $body): bool
    {
        return $status === 404 || str_contains($body, 'UNREGISTERED');
    }

    private function accessToken(): ?string
    {
        $cached = is_file($this->cacheFile) ? json_decode((string) file_get_contents($this->cacheFile), true) : null;
        if (is_array($cached) && ($cached['email'] ?? null) === $this->account['client_email'] && (int) ($cached['expires_at'] ?? 0) > time() + 60) {
            return (string) $cached['token'];
        }

        $tokenUri = $this->account['token_uri'] ?? 'https://oauth2.googleapis.com/token';
        $now = time();
        $input = Http::base64url((string) json_encode(['alg' => 'RS256', 'typ' => 'JWT']))
            .'.'.Http::base64url((string) json_encode([
                'iss' => $this->account['client_email'],
                'scope' => 'https://www.googleapis.com/auth/firebase.messaging',
                'aud' => $tokenUri,
                'iat' => $now,
                'exp' => $now + 3600,
            ]));
        $key = openssl_pkey_get_private($this->account['private_key']);
        if ($key === false || ! openssl_sign($input, $signature, $key, OPENSSL_ALGO_SHA256)) {
            return null;
        }

        $response = Http::post($tokenUri, ['content-type' => 'application/x-www-form-urlencoded'], http_build_query([
            'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
            'assertion' => $input.'.'.Http::base64url($signature),
        ]));
        $body = json_decode($response['body'], true);
        if ($response['status'] !== 200 || ! is_string($body['access_token'] ?? null)) {
            return null;
        }

        file_put_contents($this->cacheFile, json_encode([
            'email' => $this->account['client_email'],
            'token' => $body['access_token'],
            'expires_at' => $now + (int) ($body['expires_in'] ?? 3600),
        ]));
        chmod($this->cacheFile, 0600);

        return $body['access_token'];
    }
}
