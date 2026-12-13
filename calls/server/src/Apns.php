<?php

declare(strict_types=1);

namespace Sample;

/**
 * Sends pushes to iPhones through Apple's APNs with a token-based (.p8) key.
 * The request is signed with a JWT made from the key, renewed every 40 minutes.
 */
final class Apns
{
    private const RENEW_AFTER = 40 * 60;

    public function __construct(
        private readonly string $keyPem,
        private readonly string $keyId,
        private readonly string $teamId,
        private readonly string $bundleId,
        private readonly string $url,
        private readonly string $cacheFile,
    ) {}

    /**
     * @param  array<string, mixed>  $headers  from PiShift Live's push.apns.headers
     * @param  array<string, mixed>  $payload  from PiShift Live's push.apns.payload
     * @return array{status: int, body: string}
     */
    public function send(string $deviceToken, array $headers, array $payload): array
    {
        $voip = ($headers['apns-push-type'] ?? null) === 'voip';
        $all = ['authorization' => 'bearer '.$this->jwt(), 'apns-topic' => $voip ? "{$this->bundleId}.voip" : $this->bundleId];
        foreach ($headers as $name => $value) {
            $all[(string) $name] = (string) $value;
        }

        return Http::post(
            rtrim($this->url, '/').'/3/device/'.rawurlencode($deviceToken),
            $all,
            (string) json_encode($payload, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE),
        );
    }

    /** APNs's answer for a token that no longer works: forget it. */
    public static function tokenGone(int $status, string $body): bool
    {
        return $status === 410 || ($status === 400 && str_contains($body, 'BadDeviceToken'));
    }

    private function jwt(): string
    {
        $cached = is_file($this->cacheFile) ? json_decode((string) file_get_contents($this->cacheFile), true) : null;
        if (is_array($cached) && ($cached['kid'] ?? null) === $this->keyId && time() - (int) ($cached['iat'] ?? 0) < self::RENEW_AFTER) {
            return (string) $cached['jwt'];
        }

        $iat = time();
        $input = Http::base64url((string) json_encode(['alg' => 'ES256', 'kid' => $this->keyId]))
            .'.'.Http::base64url((string) json_encode(['iss' => $this->teamId, 'iat' => $iat]));

        $key = openssl_pkey_get_private($this->keyPem);
        if ($key === false || ! openssl_sign($input, $der, $key, OPENSSL_ALGO_SHA256)) {
            throw new \RuntimeException('The APNs key could not sign: check APNS_KEY_FILE.');
        }
        $jwt = $input.'.'.Http::base64url(self::derToJose($der));

        file_put_contents($this->cacheFile, json_encode(['kid' => $this->keyId, 'iat' => $iat, 'jwt' => $jwt]));
        chmod($this->cacheFile, 0600);

        return $jwt;
    }

    /** OpenSSL gives an ASN.1 DER ECDSA signature; JWTs want r and s as 32 bytes each. */
    private static function derToJose(string $der): string
    {
        $offset = 2 + (ord($der[1]) & 0x80 ? ord($der[1]) & 0x7F : 0);
        $parts = '';
        for ($i = 0; $i < 2; $i++) {
            $length = ord($der[$offset + 1]);
            $int = substr($der, $offset + 2, $length);
            $parts .= str_pad(ltrim($int, "\x00"), 32, "\x00", STR_PAD_LEFT);
            $offset += 2 + $length;
        }

        return $parts;
    }
}
