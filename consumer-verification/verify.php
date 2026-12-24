<?php

declare(strict_types=1);

use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Providers\InMemoryKeyProvider;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\DTO\VerifiedReturnTargetDTO;
use Maatify\ReturnTarget\Service\HmacReturnTargetService;
use Maatify\ReturnTarget\Validation\ReturnTargetRestrictionPolicyInterface;
use Maatify\SharedCommon\Contracts\ClockInterface;

require __DIR__ . '/vendor/autoload.php';

final class ConsumerFixedClock implements ClockInterface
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

final class ConsumerRestrictionPolicy implements ReturnTargetRestrictionPolicyInterface
{
    public bool $allowsTarget = true;

    public function allows(string $path, ?string $query): bool
    {
        return $this->allowsTarget && str_starts_with($path, '/orders/15');
    }
}

function expect(bool $condition, string $message): void
{
    if (! $condition) {
        throw new RuntimeException($message);
    }
}

$clock = new ConsumerFixedClock(1790000000);
$policy = new ConsumerRestrictionPolicy();
$service = new HmacReturnTargetService(
    new ReturnTargetConfig('consumer-demo', 60),
    new InMemoryKeyProvider([
        new CryptoKeyDTO(
            'consumer-example-key',
            '01234567890123456789012345678901',
            KeyStatusEnum::ACTIVE,
            new \DateTimeImmutable('@1'),
        ),
    ]),
    $clock,
    $policy,
);

$target = '/orders%2F15?tab=a%2Fb';
expect($service->accepts($target), 'Accepted target was rejected.');
expect(! $service->accepts('https://example.test'), 'Unsafe target was accepted.');

$token = $service->issue($target);
if (! is_string($token) || $token === '') {
    throw new RuntimeException('Accepted target did not produce an opaque token.');
}

$verified = $service->verify($token);
if (! $verified instanceof VerifiedReturnTargetDTO) {
    throw new RuntimeException('Token did not produce the public DTO.');
}
expect($verified->target === $target, 'The exact original target was not preserved.');
expect($verified->expiresAt === 1790000060, 'Expiry was not derived from the Host clock.');

$spaceTarget = '/orders/15?q=two%20words';
$spaceToken = $service->issue($spaceTarget);
if (! is_string($spaceToken) || $spaceToken === '') {
    throw new RuntimeException('Query-encoded SPACE target did not produce an opaque token.');
}
$spaceVerified = $service->verify($spaceToken);
if (! $spaceVerified instanceof VerifiedReturnTargetDTO) {
    throw new RuntimeException('Query-encoded SPACE token did not produce the public DTO.');
}
expect($spaceVerified->target === $spaceTarget, 'The exact query-encoded SPACE representation was not preserved.');
expect($spaceVerified->target !== '/orders/15?q=two words', 'The query SPACE was rewritten to a decoded space.');
expect($spaceVerified->target !== '/orders/15?q=two+words', 'The query SPACE was rewritten to a plus sign.');
expect($service->accepts('/orders/15?q=a+b'), 'Literal plus in a query was rejected.');
expect(! $service->accepts('/orders/15%20x?q=1'), 'Path-encoded SPACE was accepted.');
expect(! $service->accepts('/orders/15?q=a%0Ab'), 'Query-encoded LF was accepted.');
expect($service->accepts('/orders/15?q=c%23'), 'Query-encoded fragment marker was rejected.');
expect($service->accepts('/orders/15?filter[status]=open'), 'Raw query brackets were rejected.');
expect($service->accepts('/orders/15?next=%2Fs%3Fq%3Da%2520b'), 'Nested encoded target was rejected.');
expect(! $service->accepts('/orders/15%2520'), 'Second-stage path escape was accepted.');

$policy->allowsTarget = false;
expect($service->verify($token) === null, 'Current policy did not reject a previously issued token.');

$policy->allowsTarget = true;
$clock->timestamp = 1790000060;
expect($service->verify($token) === null, 'Expired token was accepted at the expiry boundary.');

echo "Consumer verification passed: public issue/verify, exact target, query boundary, policy, safety, and expiry.\n";
