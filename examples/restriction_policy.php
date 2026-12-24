<?php

declare(strict_types=1);

use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Providers\InMemoryKeyProvider;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\Service\HmacReturnTargetService;
use Maatify\ReturnTarget\Validation\ReturnTargetRestrictionPolicyInterface;
use Maatify\SharedCommon\Contracts\ClockInterface;

$autoload = $argv[1] ?? dirname(__DIR__) . '/vendor/autoload.php';
if (! is_file($autoload)) {
    fwrite(STDERR, "Pass the Composer autoload path as the first argument.\n");
    exit(1);
}
require $autoload;

final class PolicyExampleClock implements ClockInterface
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

/**
 * Example Host policy: only targets under /orders/ are allowed, and only while $ordersOpen is true.
 *
 * Setting $ordersOpen to false makes the policy reject every target, which also rejects tokens
 * issued earlier. $seen records each path and query the package passes to allows(), so the
 * example can show what the policy receives; it is teaching state, not production logging.
 */
final class OrdersOnlyPolicy implements ReturnTargetRestrictionPolicyInterface
{
    public bool $ordersOpen = true;

    /** @var list<array{string, string|null}> */
    public array $seen = [];

    /** Records the path and query, then applies the Host rule. */
    public function allows(string $path, ?string $query): bool
    {
        $this->seen[] = [$path, $query];

        return $this->ordersOpen && str_starts_with($path, '/orders/');
    }
}

/**
 * Example Host policy that allows every target it is asked about.
 *
 * Used to show that a policy cannot widen canonical validation: a target that fails canonical
 * validation never reaches allows(). $seen records what did reach it, for the example only.
 */
final class AllowEverythingPolicy implements ReturnTargetRestrictionPolicyInterface
{
    /** @var list<array{string, string|null}> */
    public array $seen = [];

    /** Records the path and query, then allows them. */
    public function allows(string $path, ?string $query): bool
    {
        $this->seen[] = [$path, $query];

        return true;
    }

    /** @return list<array{string, string|null}> */
    public function targetsSeen(): array
    {
        return $this->seen;
    }
}

function policyFail(string $message): never
{
    fwrite(STDERR, $message . "\n");
    exit(1);
}

function policyService(ReturnTargetRestrictionPolicyInterface $policy, PolicyExampleClock $clock): HmacReturnTargetService
{
    return new HmacReturnTargetService(
        new ReturnTargetConfig('example-only', 300),
        new InMemoryKeyProvider([
            new CryptoKeyDTO(
                'example-only-key',
                'example-only-material-do-not-use-in-production',
                KeyStatusEnum::ACTIVE,
                new \DateTimeImmutable('@1'),
            ),
        ]),
        $clock,
        $policy,
    );
}

$clock = new PolicyExampleClock(1790000000);
$policy = new OrdersOnlyPolicy();
$service = policyService($policy, $clock);

// The policy accepts an orders target and rejects anything else the Host has not allowed.
$token = $service->issue('/orders/15?q=two%20words');
if ($token === null) {
    policyFail('The orders target was not issued.');
}
if ($service->issue('/billing/9') !== null) {
    policyFail('The policy did not reject a non-orders target.');
}

// The policy sees the path decoded once and the query exactly as written, so parse_str() works on it.
if (! (in_array(['/orders/15', 'q=two%20words'], $policy->seen, true))) {
    policyFail('The policy did not see the path and the exact query.');
}

// An escaped "?" stays in the path, so it cannot hide the rest of the path from a rule.
$service->accepts('/orders/15%3F/edit?tab=1');
if (! (in_array(['/orders/15?/edit', 'tab=1'], $policy->seen, true))) {
    policyFail('An escaped question mark was treated as the start of the query.');
}

// A token issued earlier is checked again against the current policy.
$whileOpen = $service->verify($token);
if ($whileOpen === null) {
    policyFail('The token was not verified while orders were open.');
}
$policy->ordersOpen = false;
$afterClosing = $service->verify($token);
if ($afterClosing !== null) {
    policyFail('The token was verified after the policy closed orders.');
}
if ($service->issue('/orders/15') !== null) {
    policyFail('A target was issued after the policy closed orders.');
}
$policy->ordersOpen = true;

// Canonical validation runs first: the policy is never asked about an unsafe target.
$permissive = new AllowEverythingPolicy();
$permissiveService = policyService($permissive, $clock);
if ($permissiveService->accepts('https://example.test') === true) {
    policyFail('An external target was accepted.');
}
if ($permissiveService->accepts('//example.test/orders/1') === true) {
    policyFail('A network-path target was accepted.');
}
if ($permissiveService->accepts('/orders/1') === false) {
    policyFail('A canonical target was rejected.');
}
// Only the canonical target reached the policy; the two unsafe targets never did.
if ($permissive->targetsSeen() !== [['/orders/1', null]]) {
    policyFail('The policy was asked about a target that failed canonical validation, or not asked about the canonical one.');
}

echo "policy: orders target issued, billing target rejected\n";
echo "policy: token rejected after the Host closed orders\n";
echo "policy: allow-everything policy still rejected unsafe targets, and was never asked about them\n";
