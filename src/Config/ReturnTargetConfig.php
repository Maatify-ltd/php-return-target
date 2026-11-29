<?php

declare(strict_types=1);

namespace Maatify\ReturnTarget\Config;

use Maatify\ReturnTarget\Exception\InvalidReturnTargetConfigurationException;

/**
 * Immutable canonical configuration for the return-target runtime.
 *
 * The audience is preserved exactly, is 1..64 bytes long, and may contain
 * only ASCII letters, digits, dot, underscore, and hyphen. The TTL is
 * expressed in seconds and must be within 1..3600.
 */
final readonly class ReturnTargetConfig
{
    /**
     * Creates validated canonical configuration.
     *
     * PHP applies its parameter type rules before the constructor runs, so a weakly typed caller may
     * pass a value that PHP converts, such as the string "60" for the TTL, and a strictly typed caller
     * gets a TypeError instead. The constructor then validates the received values and stores them
     * without normalizing them.
     *
     * @throws InvalidReturnTargetConfigurationException When the audience or TTL violates the canonical contract.
     */
    public function __construct(
        public string $audience,
        public int $ttlSeconds,
    ) {
        $audienceLength = strlen($audience);

        if (
            $audienceLength < 1
            || $audienceLength > 64
            || strspn(
                $audience,
                'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-',
            ) !== $audienceLength
            || $ttlSeconds < 1
            || $ttlSeconds > 3600
        ) {
            throw new InvalidReturnTargetConfigurationException(
                'Invalid return-target configuration.',
            );
        }
    }
}
