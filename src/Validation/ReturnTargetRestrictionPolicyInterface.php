<?php

declare(strict_types=1);

namespace Maatify\ReturnTarget\Validation;

/**
 * Optional Host-owned, restrict-only policy evaluated after canonical validation.
 *
 * It cannot make a canonically rejected target acceptable. The canonical service calls
 * it exactly once per acceptance evaluation, with the path and the query of the target
 * separated on its first raw "?".
 */
interface ReturnTargetRestrictionPolicyInterface
{
    /**
     * Reports whether the Host allows a target that canonical validation accepted.
     *
     * @param string $path The validated path, percent-decoded exactly once. A "?" in it is path
     *     data, never the start of a query.
     * @param string|null $query The exact original query without its leading "?", still
     *     percent-encoded, or null when the target has no query. An empty query is "".
     */
    public function allows(string $path, ?string $query): bool;
}
