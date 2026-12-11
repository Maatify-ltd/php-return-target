<?php

declare(strict_types=1);

use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Providers\InMemoryKeyProvider;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\Service\HmacReturnTargetService;
use Maatify\SharedCommon\Contracts\ClockInterface;

$autoload = $argv[1] ?? dirname(__DIR__) . '/vendor/autoload.php';
if (! is_file($autoload)) {
    fwrite(STDERR, "Pass the Composer autoload path as the first argument.\n");
    exit(1);
}
require $autoload;

final class ValidationExampleClock implements ClockInterface
{
    public function __construct(public int $timestamp) {}

    public function now(): \DateTimeImmutable
    {
        return (new \DateTimeImmutable('@' . $this->timestamp))->setTimezone(new \DateTimeZone('UTC'));
    }

    public function getTimezone(): \DateTimeZone
    {
        return new \DateTimeZone('UTC');
    }
}

function validationFail(string $message): never
{
    fwrite(STDERR, $message . "\n");
    exit(1);
}

function validationService(string $audience, ValidationExampleClock $clock): HmacReturnTargetService
{
    return new HmacReturnTargetService(
        new ReturnTargetConfig($audience, 300),
        new InMemoryKeyProvider([
            new CryptoKeyDTO(
                'example-only-key',
                'example-only-material-do-not-use-in-production',
                KeyStatusEnum::ACTIVE,
                new \DateTimeImmutable('@1'),
            ),
        ]),
        $clock,
    );
}

$clock = new ValidationExampleClock(1790000000);
$service = validationService('example-only', $clock);

// Acceptance and issuance each have their own expectation for every target.
$accepted = ['/orders/15', '/search?q=two%20words', '/search?q=a+b'];
$rejected = ['https://example.test', '//example.test', '/p%20x?q=1', '/search?q=two words', 'orders/15'];
foreach ($accepted as $target) {
    $isAccepted = $service->accepts($target);
    $issued = $service->issue($target);
    if (! $isAccepted) {
        validationFail('accepts() rejected an accepted target: ' . $target);
    }
    if ($issued === null) {
        validationFail('issue() returned null for an accepted target: ' . $target);
    }
}
foreach ($rejected as $target) {
    $isAccepted = $service->accepts($target);
    $issued = $service->issue($target);
    if ($isAccepted) {
        validationFail('accepts() accepted a rejected target: ' . $target);
    }
    if ($issued !== null) {
        validationFail('issue() returned a token for a rejected target: ' . $target);
    }
}

// The verified target is the exact original: an encoded space stays encoded and a plus stays a plus.
foreach (['/search?q=two%20words', '/search?q=a+b'] as $target) {
    $issued = $service->issue($target);
    if ($issued === null) {
        validationFail('No token was issued for: ' . $target);
    }
    $verified = $service->verify($issued);
    if ($verified === null || $verified->target !== $target) {
        validationFail('The exact target was not preserved: ' . $target);
    }
}

// A token that is not a token is a normal rejection, not an exception.
foreach (['', 'not-a-token'] as $malformed) {
    if ($service->verify($malformed) !== null) {
        validationFail('A malformed token was verified: ' . $malformed);
    }
}

// A corrupted opaque value is a normal rejection. The example treats the token as opaque and does not read it.
$token = $service->issue('/orders/15');
if ($token === null) {
    validationFail('The orders target was not issued.');
}
foreach ([substr($token, 0, -1), $token . 'x'] as $corrupted) {
    if ($service->verify($corrupted) !== null) {
        validationFail('A corrupted token was verified.');
    }
}

// Expiry uses the fixed clock, with no sleep: valid before the TTL ends, rejected at it.
$expiresAt = 1790000000 + 300;
$clock->timestamp = $expiresAt - 1;
$verified = $service->verify($token);
if (! ($verified !== null && $verified->expiresAt === $expiresAt)) {
    validationFail('The token was not valid before its expiry.');
}
$clock->timestamp = $expiresAt;
$atExpiry = $service->verify($token);
if ($atExpiry !== null) {
    validationFail('The token was valid at its expiry.');
}
$clock->timestamp = 1790000000;

// A token issued for one audience is not accepted by a service configured for another.
$otherAudience = validationService('another-audience', $clock);
if ($otherAudience->verify($token) !== null) {
    validationFail('A token crossed audiences.');
}
$sameAudience = $service->verify($token);
if ($sameAudience === null) {
    validationFail('The token was not valid for its own audience.');
}

echo "targets: accepted and rejected as expected, exact representation preserved\n";
echo "tokens: malformed and corrupted values gave null\n";
echo "expiry: valid at expiresAt - 1, null at expiresAt\n";
echo "audience: a token from another audience gave null\n";
