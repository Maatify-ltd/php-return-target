<?php

declare(strict_types=1);

use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyProviderInterface;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Providers\InMemoryKeyProvider;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\Exception\InvalidReturnTargetConfigurationException;
use Maatify\ReturnTarget\Exception\ReturnTargetCryptoConfigurationException;
use Maatify\ReturnTarget\Exception\ReturnTargetExceptionInterface;
use Maatify\ReturnTarget\Service\HmacReturnTargetService;
use Maatify\SharedCommon\Contracts\ClockInterface;

$autoload = $argv[1] ?? dirname(__DIR__) . '/vendor/autoload.php';
if (! is_file($autoload)) {
    fwrite(STDERR, "Pass the Composer autoload path as the first argument.\n");
    exit(1);
}
require $autoload;

final class ErrorsExampleClock implements ClockInterface
{
    public function now(): \DateTimeImmutable
    {
        return (new \DateTimeImmutable('@1790000000'))->setTimezone(new \DateTimeZone('UTC'));
    }

    public function getTimezone(): \DateTimeZone
    {
        return new \DateTimeZone('UTC');
    }
}

// A Host key provider whose storage is down. The package does not classify this failure.
final class UnavailableKeyProvider implements KeyProviderInterface
{
    public function all(): iterable
    {
        throw new \RuntimeException('key store unavailable');
    }

    public function active(): \Maatify\Crypto\KeyRotation\CryptoKeyInterface
    {
        throw new \RuntimeException('key store unavailable');
    }

    public function find(string $keyId): \Maatify\Crypto\KeyRotation\CryptoKeyInterface
    {
        throw new \RuntimeException('key store unavailable');
    }

    public function promote(string $keyId): void
    {
        throw new \RuntimeException('key store unavailable');
    }
}

function errorsFail(string $message): never
{
    fwrite(STDERR, $message . "\n");
    exit(1);
}

$clock = new ErrorsExampleClock();
$config = new ReturnTargetConfig('example-only', 300);
$goodKey = new CryptoKeyDTO(
    'example-only-key',
    'example-only-material-do-not-use-in-production',
    KeyStatusEnum::ACTIVE,
    new \DateTimeImmutable('@1'),
);
$service = new HmacReturnTargetService($config, new InMemoryKeyProvider([$goodKey]), $clock);

// 1. A normal rejection is a value, not an exception: false for accepts(), null for issue() and verify().
if ($service->accepts('https://example.test') === true) {
    errorsFail('accepts() did not return false.');
}
if ($service->issue('https://example.test') !== null) {
    errorsFail('issue() did not return null.');
}
if ($service->verify('not-a-token') !== null) {
    errorsFail('verify() did not return null.');
}

// 2. A bad configuration throws InvalidReturnTargetConfigurationException when it is built.
try {
    new ReturnTargetConfig('not a valid audience', 300);
    errorsFail('An invalid audience was accepted.');
} catch (InvalidReturnTargetConfigurationException $exception) {
    $configurationFailure = $exception::class;
}

// 3. A key state the package cannot sign with throws ReturnTargetCryptoConfigurationException.
$emptyIdKey = new CryptoKeyDTO('', 'example-only-material-do-not-use-in-production', KeyStatusEnum::ACTIVE, new \DateTimeImmutable('@1'));
$brokenKeys = new HmacReturnTargetService($config, new InMemoryKeyProvider([$emptyIdKey]), $clock);
try {
    $brokenKeys->issue('/orders/15');
    errorsFail('An empty active key ID was accepted.');
} catch (ReturnTargetCryptoConfigurationException $exception) {
    $cryptoFailure = $exception::class;
}

// 4. Both package exceptions share one marker interface, for a Host that handles them in one place.
$caught = 0;
foreach ([
    static fn() => new ReturnTargetConfig('', 300),
    static fn() => $brokenKeys->issue('/orders/15'),
] as $failing) {
    try {
        $failing();
    } catch (ReturnTargetExceptionInterface) {
        $caught++;
    }
}
if (! ($caught === 2)) {
    errorsFail('The marker interface did not catch both package exceptions.');
}

// 5. A failure the package does not own propagates unchanged. It is never turned into a rejection.
$unavailable = new HmacReturnTargetService($config, new UnavailableKeyProvider(), $clock);
$token = $service->issue('/orders/15') ?? '';
try {
    $unavailable->verify($token);
    errorsFail('An unavailable key store was reported as a rejection.');
} catch (ReturnTargetExceptionInterface $exception) {
    errorsFail('An unclassified failure was converted to a package exception.');
} catch (\RuntimeException $exception) {
    if (! ($exception->getMessage() === 'key store unavailable')) {
        errorsFail('The original failure was changed.');
    }
}

echo "rejection: false and null values, no exception\n";
echo 'configuration: ' . $configurationFailure . "\n";
echo 'crypto configuration: ' . $cryptoFailure . "\n";
echo "marker interface: ReturnTargetExceptionInterface caught both package exceptions\n";
echo "propagation: the key store's RuntimeException passed through unchanged\n";
