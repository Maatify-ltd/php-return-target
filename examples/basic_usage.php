<?php

declare(strict_types=1);

use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Providers\InMemoryKeyProvider;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\Service\HmacReturnTargetService;
use Maatify\SharedCommon\Infrastructure\SystemClock;

$autoload = $argv[1] ?? dirname(__DIR__) . '/vendor/autoload.php';
if (! is_file($autoload)) {
    fwrite(STDERR, "Pass the Composer autoload path as the first argument.\n");
    exit(1);
}
require $autoload;

// The Host owns the keys. This key exists for this example only: never use it in production.
$keyProvider = new InMemoryKeyProvider([
    new CryptoKeyDTO(
        'example-only-key',
        'example-only-material-do-not-use-in-production',
        KeyStatusEnum::ACTIVE,
        new \DateTimeImmutable('@1'),
    ),
]);

// The Host owns the clock. SystemClock reads real time; the other examples use a fixed clock.
$clock = new SystemClock(new \DateTimeZone('UTC'));

// No restriction policy here: see restriction_policy.php.
$service = new HmacReturnTargetService(
    new ReturnTargetConfig('example-only', 300),
    $keyProvider,
    $clock,
);

$target = '/orders%2F15?tab=a%2Fb&q=two%20words';
$issuedAt = $clock->now()->getTimestamp();

// issue() returns an opaque token, or null when the target is rejected.
$token = $service->issue($target);
if ($token === null) {
    fwrite(STDERR, "The accepted target did not produce a token.\n");
    exit(1);
}

// verify() returns a VerifiedReturnTargetDTO, or null for a rejected token.
$verified = $service->verify($token);
if ($verified === null) {
    fwrite(STDERR, "The token was not verified.\n");
    exit(1);
}

if ($verified->target !== $target) {
    fwrite(STDERR, "The verified target is not the exact original target.\n");
    exit(1);
}

// expiresAt comes from the clock at issue time plus the configured TTL (300 seconds).
if ($verified->expiresAt < $issuedAt + 300 || $verified->expiresAt > $clock->now()->getTimestamp() + 300) {
    fwrite(STDERR, "The expiry does not match the clock and TTL.\n");
    exit(1);
}

// A rejected target is null: there is no token to transport and no fallback target.
if ($service->issue('https://example.test') !== null) {
    fwrite(STDERR, "An external target produced a token.\n");
    exit(1);
}

// The DTO serializes itself; this is the package's own JSON, not a rebuilt shape.
$json = json_encode($verified, JSON_THROW_ON_ERROR);
$decoded = json_decode($json, true, flags: JSON_THROW_ON_ERROR);
if ($decoded !== ['target' => $target, 'expiresAt' => $verified->expiresAt]) {
    fwrite(STDERR, "The DTO JSON is not the expected shape.\n");
    exit(1);
}

echo 'issued: opaque token of ' . strlen($token) . " characters\n";
echo 'verified: ' . $json . "\n";
echo "rejected: https://example.test gave null\n";
