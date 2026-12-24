<?php

declare(strict_types=1);

namespace Maatify\ReturnTarget\Validation;

/**
 * @internal
 *
 * Validates canonical generic targets and returns the single-decoded path for inspection.
 *
 * The path and the query are split on the first raw "?" and checked separately, so an
 * escaped "%3F" stays path data. The path is decoded exactly once and must be safe in that
 * decoded form. The query is data: it is never decoded for its consumer, and only escapes
 * that stand for ASCII control characters are rejected in it. Neither view replaces the
 * original input, which callers retain for token payloads and public output. This validator
 * is not a Public API or Host extension point.
 */
final class CanonicalReturnTargetValidator
{
    private const int MAX_TARGET_BYTES = 2048;

    /**
     * Returns the validated single-decoded path of an accepted target, or null for rejection.
     */
    public function inspectPath(string $target): ?string
    {
        if (strlen($target) > self::MAX_TARGET_BYTES) {
            return null;
        }

        $parts = explode('?', $target, 2);
        $path = $parts[0];
        $query = $parts[1] ?? '';

        if (
            ! $this->isSafePathStructure($path)
            || ! $this->isRawComponentValid($path)
            || ! $this->isRawComponentValid($query, isQuery: true)
            || $this->hasEscapedControl($query)
        ) {
            return null;
        }

        $decodedPath = rawurldecode($path);

        return $this->isDecodedPathValid($decodedPath) ? $decodedPath : null;
    }

    private function isRawComponentValid(string $component, bool $isQuery = false): bool
    {
        for ($i = 0, $length = strlen($component); $i < $length; $i++) {
            $character = $component[$i];

            if ($character === '%') {
                if ($i + 2 >= $length || ! $this->isHex($component[$i + 1]) || ! $this->isHex($component[$i + 2])) {
                    return false;
                }
                $i += 2;
                continue;
            }

            if ($this->isUnreserved($character) || $this->isSubDelimiter($character) || str_contains(':@/', $character)) {
                continue;
            }

            // Browsers send "[" and "]" unescaped in a query, although RFC 3986 reserves them.
            if ($isQuery && str_contains('?[]', $character)) {
                continue;
            }

            return false;
        }

        return true;
    }

    /**
     * Reports an escape for an ASCII control character or DEL. Every "%" of a component that
     * passed raw validation starts an escape, so "%250A" is an escaped percent sign and data.
     */
    private function hasEscapedControl(string $component): bool
    {
        return preg_match('/%(?:[01][0-9A-Fa-f]|7[Ff])/', $component) === 1;
    }

    private function isDecodedPathValid(string $path): bool
    {
        if (! $this->isSafePathStructure($path)) {
            return false;
        }

        for ($i = 0, $length = strlen($path); $i < $length; $i++) {
            $byte = ord($path[$i]);
            if ($byte <= 0x20 || $byte === 0x7f || $path[$i] === '\\' || $path[$i] === '#') {
                return false;
            }

            if ($path[$i] === '%' && $i + 2 < $length && $this->isHex($path[$i + 1]) && $this->isHex($path[$i + 2])) {
                return false;
            }
        }

        return true;
    }

    /**
     * Requires an absolute path that exposes no authority and has no "." or ".." segment.
     */
    private function isSafePathStructure(string $path): bool
    {
        if (! str_starts_with($path, '/') || str_starts_with($path, '//')) {
            return false;
        }

        foreach (explode('/', $path) as $segment) {
            if ($segment === '.' || $segment === '..') {
                return false;
            }
        }

        return true;
    }

    private function isHex(string $character): bool
    {
        return ($character >= '0' && $character <= '9') || ($character >= 'a' && $character <= 'f') || ($character >= 'A' && $character <= 'F');
    }

    private function isUnreserved(string $character): bool
    {
        $byte = ord($character);

        return ($byte >= 0x41 && $byte <= 0x5a) || ($byte >= 0x61 && $byte <= 0x7a) || ($byte >= 0x30 && $byte <= 0x39) || str_contains('-._~', $character);
    }

    private function isSubDelimiter(string $character): bool
    {
        return str_contains("!$&'()*+,;=", $character);
    }
}
