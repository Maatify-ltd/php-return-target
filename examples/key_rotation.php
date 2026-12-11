<?php

declare(strict_types=1);

use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyRotationService;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Policy\StrictSingleActiveKeyPolicy;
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

final class RotationExampleClock implements ClockInterface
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

function rotationFail(string $message): never
{
    fwrite(STDERR, $message . "\n");
    exit(1);
}

// Example-only key material. The Host stores and rotates real keys; the package never does.
function rotationKey(string $id, string $material, KeyStatusEnum $status): CryptoKeyDTO
{
    return new CryptoKeyDTO($id, $material, $status, new \DateTimeImmutable('@1'));
}

function rotationService(InMemoryKeyProvider $keys, RotationExampleClock $clock): HmacReturnTargetService
{
    return new HmacReturnTargetService(new ReturnTargetConfig('example-only', 300), $keys, $clock);
}

$v1Material = 'example-only-material-v1-do-not-use-in-production';
$v2Material = 'example-only-material-v2-do-not-use-in-production';

$clock = new RotationExampleClock(1790000000);
$keys = new InMemoryKeyProvider([
    rotationKey('v1', $v1Material, KeyStatusEnum::ACTIVE),
    rotationKey('v2', $v2Material, KeyStatusEnum::INACTIVE),
]);
$service = rotationService($keys, $clock);

// Before rotation: v1 is the single ACTIVE key and signs the token.
$tokenBefore = $service->issue('/orders/15');
if ($tokenBefore === null) {
    rotationFail('No token was issued before rotation.');
}

// Rotation is a Host action on the Host's key provider, through the maatify/crypto API.
$rotation = (new KeyRotationService($keys, new StrictSingleActiveKeyPolicy()))->rotateTo('v2');
if (! ($rotation->rotationOccurred && $rotation->newActiveKeyId === 'v2')) {
    rotationFail('The keys were not rotated.');
}
if (! ($keys->active()->id() === 'v2')) {
    rotationFail('The new key is not active.');
}

// After rotation: v2 signs new tokens, and the token signed by v1 still verifies while v1 is kept.
$tokenAfter = $service->issue('/orders/15');
if (! ($tokenAfter !== null && $tokenAfter !== $tokenBefore)) {
    rotationFail('No new token was issued after rotation.');
}
if (! ($service->verify($tokenBefore)?->target === '/orders/15')) {
    rotationFail('The pre-rotation token no longer verified.');
}
if (! ($service->verify($tokenAfter)?->target === '/orders/15')) {
    rotationFail('The post-rotation token did not verify.');
}

// A RETIRED key still verifies tokens it signed. The Host decides when to retire it.
$retiredKeys = new InMemoryKeyProvider([
    rotationKey('v1', $v1Material, KeyStatusEnum::RETIRED),
    rotationKey('v2', $v2Material, KeyStatusEnum::ACTIVE),
]);
$afterRetire = rotationService($retiredKeys, $clock);
if ($afterRetire->verify($tokenBefore) === null) {
    rotationFail('A token from the retired key did not verify.');
}

// When the Host removes v1 from its provider, the old token is a normal rejection.
$v2Only = rotationService(new InMemoryKeyProvider([rotationKey('v2', $v2Material, KeyStatusEnum::ACTIVE)]), $clock);
if ($v2Only->verify($tokenBefore) !== null) {
    rotationFail('A token from a removed key was verified.');
}
if ($v2Only->verify($tokenAfter) === null) {
    rotationFail('The token from the active key did not verify.');
}

echo "rotation: v1 -> v2, new tokens issued with v2\n";
echo "rotation: token issued before rotation still verified while v1 was kept or retired\n";
echo "rotation: token issued before rotation gave null once v1 was removed\n";
