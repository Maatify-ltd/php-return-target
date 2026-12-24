<?php

declare(strict_types=1);

namespace Maatify\ReturnTarget\Service;

use Maatify\Crypto\KeyRotation\KeyProviderInterface;
use Maatify\ReturnTarget\Adapter\HmacReturnTargetTokenCodec;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\DTO\VerifiedReturnTargetDTO;
use Maatify\ReturnTarget\Validation\CanonicalReturnTargetValidator;
use Maatify\ReturnTarget\Validation\ReturnTargetRestrictionPolicyInterface;
use Maatify\SharedCommon\Contracts\ClockInterface;

/**
 * Canonical public HMAC service composing target acceptance, Clock semantics, and the internal codec.
 *
 * The original target representation is signed and returned exactly as supplied. The
 * validator's decoded path is used only for security inspection and Host policy checks.
 * Dependency and classified codec exceptions propagate according to the codec contract.
 */
final class HmacReturnTargetService implements ReturnTargetServiceInterface
{
    private readonly CanonicalReturnTargetValidator $validator;

    private readonly HmacReturnTargetTokenCodec $codec;

    /**
     * Constructs the canonical service from canonical audience/TTL configuration,
     * Host-owned key material, the source of current time, and an optional restrict-only
     * policy. The service owns composition of its internal validator and codec; neither
     * is a Host-pluggable strategy.
     */
    public function __construct(
        private readonly ReturnTargetConfig $config,
        #[\SensitiveParameter]
        KeyProviderInterface $keyProvider,
        private readonly ClockInterface $clock,
        private readonly ?ReturnTargetRestrictionPolicyInterface $restrictionPolicy = null,
    ) {
        $this->validator = new CanonicalReturnTargetValidator();
        $this->codec = new HmacReturnTargetTokenCodec($config, $keyProvider);
    }

    /**
     * Accepts only targets passing canonical validation and the optional restrict-only policy.
     * Normal target rejection returns false. Classified canonical crypto failures do not
     * arise from this operation; policy throwables propagate unchanged.
     */
    public function accepts(string $target): bool
    {
        return $this->isAccepted($target);
    }

    /**
     * Issues an expiring token for the exact accepted target, or null for normal rejection.
     * Classified canonical crypto/key configuration failures may propagate as
     * ReturnTargetCryptoConfigurationException. Unclassified provider and policy
     * throwables propagate unchanged; the service does not catch or blanket-wrap them.
     */
    public function issue(string $target): ?string
    {
        if (! $this->isAccepted($target)) {
            return null;
        }

        $expiresAt = $this->clock->now()->getTimestamp() + $this->config->ttlSeconds;

        return $this->codec->issue($target, $expiresAt);
    }

    /**
     * Verifies the codec payload and re-applies current canonical validation and policy.
     * Normal malformed, untrusted, expired, or rejected tokens return null. Classified
     * canonical crypto/key configuration failures may propagate as
     * ReturnTargetCryptoConfigurationException; unclassified provider and policy
     * throwables propagate unchanged.
     */
    public function verify(string $token): ?VerifiedReturnTargetDTO
    {
        $payload = $this->codec->verify($token, $this->clock->now()->getTimestamp());
        if ($payload === null || ! $this->isAccepted($payload->target)) {
            return null;
        }

        return new VerifiedReturnTargetDTO(
            target: $payload->target,
            expiresAt: $payload->expiresAt,
        );
    }

    /**
     * Applies canonical validation first and the optional policy second. The policy is
     * called at most once, with the single-decoded path and the exact original query.
     */
    private function isAccepted(string $target): bool
    {
        $path = $this->validator->inspectPath($target);
        if ($path === null) {
            return false;
        }

        return $this->restrictionPolicy === null
            || $this->restrictionPolicy->allows($path, explode('?', $target, 2)[1] ?? null);
    }
}
