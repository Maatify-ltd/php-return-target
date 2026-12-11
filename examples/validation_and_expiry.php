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

// Acceptance and issuance agree: an accepted target issues a token, a rejected one does not.
$accepted = ['/orders/15', '/search?q=two%20words', '/search?q=a+b'];
$rejected = ['https://example.test', '//example.test', '/p%20x?q=1', '/search?q=two words', 'orders/15'];
foreach ($accepted as $target) {
    if ($service->accepts($target) && $service->issue($target) === null) {
        validationFail('Rejected an accepted target: ' . $target);
    }
}
foreach ($rejected as $target) {
    if (! $service->accepts($target) && $service->issue($target) !== null) {
        validationFail('Accepted a rejected target: ' . $target);
    }
}

// The verified target is the exact original: an encoded space stays encoded and a plus stays a plus.
foreach (['/search?q=two%20words', '/search?q=a+b'] as $target) {
    $verified = $service->verify($service->issue($target) ?? '');
    if (! ($verified !== null && $verified->target === $target)) {
        validationFail('The exact target was not preserved: ' . $target);
    }
}

// A token that is not a token is a normal rejection, not an exception.
foreach (['', 'not-a-token', 'a.b.c.d'] as $malformed) {
    if ($service->verify($malformed) !== null) {
        validationFail('A malformed token was verified: ' . $malformed);
    }
}

// A token changed after issue is rejected.
$token = $service->issue('/orders/15') ?? '';
if (! ($token !== '')) {
    validationFail('The orders target was not issued.');
}
[$version, $keyId, $payload, $signature] = explode('.', $token);
$tampered = implode('.', [$version, $keyId, $payload, ($signature[0] === 'A' ? 'B' : 'A') . substr($signature, 1)]);
if ($service->verify($tampered) !== null) {
    validationFail('A tampered token was verified.');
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
echo "tokens: malformed and tampered tokens gave null\n";
echo "expiry: valid at expiresAt - 1, null at expiresAt\n";
echo "audience: a token from another audience gave null\n";
