# Usage Guide

## Package Fit

`maatify/php-return-target` is a framework-agnostic library for turning an accepted internal return target into an opaque, signed, expiring transport token and recovering it through a public verification API. It does not perform a redirect.

## Requirements and Non-Goals

The package requires PHP `^8.4`, `ext-hash`, `ext-json`, `maatify/crypto ^1.0.1`, `maatify/exceptions ^1.0`, and `maatify/shared-common ^1.0`; `ext-openssl` and `ext-sodium` are required transitively through `maatify/crypto`. The PHP constraint is technical Composer eligibility, not verified support or a security certification, and it states no patch floor: the Host runs and patches the PHP runtime it operates (see the Package Reference, Composer Ownership). The Host must provide a public `KeyProviderInterface` implementation and a `ClockInterface` implementation.

The canonical `HmacReturnTargetService` requires exactly one ACTIVE key with a
non-empty active key ID. It consumes Host key material through the public
`KeyProviderInterface`. Its token is signed, not encrypted; confidential information
and secrets must not be placed in the return target or token.

The package does not own HTTP, routing, sessions, authentication, authorization, persistence, databases, token consumption, key storage, or redirect execution.

## Public Construction Boundary

Construct `HmacReturnTargetService` with `ReturnTargetConfig`, a Host-owned `KeyProviderInterface`, a Host-owned `ClockInterface`, and optionally a `ReturnTargetRestrictionPolicyInterface`. The optional policy is restrict-only: it can reject a canonically valid target but cannot widen canonical safety validation.

## Inputs, Outputs, and Rejection Semantics

- `accepts(string $target): bool` reports current acceptance.
- `issue(string $target): ?string` returns an opaque token or `null` for normal target rejection.
- `verify(string $token): ?VerifiedReturnTargetDTO` returns the exact target and authoritative `expiresAt`, or `null` for normal malformed, untrusted, expired, or currently rejected tokens.
- Canonical configuration and classified crypto failures remain exceptions. Unknown provider and Host-policy throwables propagate; they are not silently converted to normal rejection.

## Capability Map

| Capability | Walkthrough | Maintained example |
| --- | --- | --- |
| Public service construction and token issue/verify, `null` handling, DTO and its JSON | [Basic workflow](#basic-workflow) | [`examples/basic_usage.php`](../../examples/basic_usage.php) |
| Restrict-only policy and current-policy rejection | [Policy workflow](#policy-workflow) | [`examples/restriction_policy.php`](../../examples/restriction_policy.php) |
| Exact target, query-encoded space, unsafe target, malformed token, and expiry rejection | [Rejection workflow](#rejection-workflow) and [Query data](#query-data) | [`examples/validation_and_expiry.php`](../../examples/validation_and_expiry.php) |
| Audience isolation | [Rejection workflow](#rejection-workflow) | [`examples/validation_and_expiry.php`](../../examples/validation_and_expiry.php) |
| Key rotation owned by the Host | [Key rotation workflow](#key-rotation-workflow) | [`examples/key_rotation.php`](../../examples/key_rotation.php) |
| Normal rejection versus exceptions | [Error handling workflow](#error-handling-workflow) | [`examples/error_handling.php`](../../examples/error_handling.php) |

## Running the Examples

Each example is a single file that uses only the public API and the Composer production autoload. It does not use tests, `autoload-dev`, or `src` internals, and it needs no other file.

From a source checkout, after `composer install`, run all five (each stops at the first failure):

```bash
composer check:examples
```

With the package installed through Composer, run an example from the consumer project root and pass the autoload path:

```bash
php vendor/maatify/php-return-target/examples/basic_usage.php vendor/autoload.php
```

Replace `basic_usage.php` with `restriction_policy.php`, `validation_and_expiry.php`, `key_rotation.php`, or `error_handling.php` for the others. An example prints a few lines describing what it proved and exits `0`; on a failed expectation it prints the reason to stderr and exits `1`. Their key material is for the examples only and must never be used in production.

## Basic Workflow

Input → Public Call → Result → Boundary:

1. **Input:** the Host receives an internal target and owns a key provider and clock.
2. **Public Call:** construct `HmacReturnTargetService`, call `issue($target)`, then call `verify($token)`. Stop when `issue()` returns `null` (there is no token to transport), and use the result of `verify()` only when it is not `null`.
3. **Result:** a non-null `VerifiedReturnTargetDTO` contains the exact original target and `expiresAt` from the injected clock; `null` is a normal rejection.
4. **Boundary:** the Host decides whether and how to execute its redirect.

The complete runnable construction is in [`examples/basic_usage.php`](../../examples/basic_usage.php). It uses the shared `SystemClock`, issues and verifies a target, handles `null`, and prints the package's own JSON for the `VerifiedReturnTargetDTO`. Its key material is explicitly example-only and must not be used in production.

`ReturnTargetServiceInterface` is the public substitution boundary. A Host that needs a different implementation implements that interface itself; the package does not provide one, and no example replaces the canonical service.

## Policy Workflow

Input → Public Call → Result → Boundary:

1. **Input:** the Host supplies an optional `ReturnTargetRestrictionPolicyInterface`.
2. **Public Call:** the service evaluates the policy only for a target that canonical validation accepted, during acceptance, issuance, and verification; a target that fails canonical validation is never passed to the policy.
3. **Result:** a policy can reject a target or a previously issued token when current policy no longer allows it; it cannot make an unsafe target acceptable.
4. **Boundary:** policy rules remain Host-owned, while canonical target and token rules remain package-owned.

The policy implements `allows(string $path, ?string $query): bool`. Match routes on `$path`, which is already decoded once; do not decode it again. `$query` is still percent-encoded, so pass it to a query parser such as `parse_str()` instead of searching its text. It is `null` when the target has no query.

**Migrating from `1.0.0-rc.4`:** the policy method was `allows(string $inspectionTarget): bool`, with the path and the query decoded and joined. Change the signature, use `$path` where the policy matched the path, and parse `$query` where it matched the query. The token format does not change, but `verify()` applies the current policy: a token issued by `1.0.0-rc.4` returns `null` when the corrected policy rejects its target, even if the old policy allowed it. Handle that `null` as any other normal rejection.

[`examples/restriction_policy.php`](../../examples/restriction_policy.php) demonstrates this workflow through the Public API: it rejects a target the Host has not allowed, rejects a previously issued token after the policy changes, shows the policy receives the path decoded once and the exact original query, and shows that a policy allowing everything still cannot make an unsafe target acceptable. The external Consumer Verification Harness separately proves the same consumer boundary; it is verification evidence, not a consumer example.

## Rejection Workflow

Input → Public Call → Result → Boundary:

1. **Input:** an unsafe target, malformed token, currently disallowed target, or token at `now >= expiresAt`.
2. **Public Call:** call `accepts()`, `issue()`, or `verify()` through the documented service API.
3. **Result:** normal rejection is `false` or `null`; configuration and classified crypto failures remain exceptional.
4. **Boundary:** the Host must not treat a normal rejection as a fallback target; it chooses its own fallback or response behavior.

[`examples/validation_and_expiry.php`](../../examples/validation_and_expiry.php) shows these rejections with a fixed clock and no sleep: unsafe targets, a malformed or altered token, a token that is valid at `expiresAt - 1` and `null` at `expiresAt`, and a token from another audience.

## Key Rotation Workflow

Input → Public Call → Result → Boundary:

1. **Input:** the Host holds several keys in its `KeyProviderInterface`, exactly one `ACTIVE`.
2. **Public Call:** the Host rotates through the `maatify/crypto` API (`KeyRotationService::rotateTo()`); the service then signs new tokens with the new active key.
3. **Result:** rotation does not by itself invalidate a token. A token issued before rotation still verifies as long as it remains otherwise valid (signature, audience, expiry, and current canonical and policy acceptance) and the provider still returns its key in a state the key policy allows to verify. `RETIRED` is not removal: a `RETIRED` key remains available to the provider. When the provider reports the key as simply not found, because the Host removed it, verification returns `null`. Other key-state or provider failures are not this case: inconsistent key state is a `ReturnTargetCryptoConfigurationException`, and an unclassified provider failure propagates (see the Package Reference).
4. **Boundary:** key storage, rotation timing, and retirement are Host decisions. The package adds no rotation mechanism.

[`examples/key_rotation.php`](../../examples/key_rotation.php) shows issue before and after rotation, a retired key, and a removed key.

## Error Handling Workflow

Input → Public Call → Result → Boundary:

1. **Input:** a rejected target or token, an invalid configuration, an unusable key state, or a failure in a Host collaborator.
2. **Public Call:** call the service as usual.
3. **Result:** a normal rejection is `false` or `null`. `InvalidReturnTargetConfigurationException` and `ReturnTargetCryptoConfigurationException` are thrown, and both implement `ReturnTargetExceptionInterface`. An unclassified failure from an external collaborator, such as an unavailable key provider or a throwing Host policy, propagates and is not turned into a rejection.
4. **Boundary:** the Host decides what to do with each; it must not catch everything and treat it as a rejection.

[`examples/error_handling.php`](../../examples/error_handling.php) triggers each case and shows the difference.

## Query Data

The query of a target is data. A percent-encoded space (`/search?q=two%20words`), `#` (`/s?q=c%23`), backslash, or nested encoded target (`/login?next=%2Fs%3Fq%3Da%2520b`) is accepted, and so are raw brackets (`/orders?filter[status]=open`). An escaped control character, such as `%0A`, is rejected. The path is stricter: the same encoded space in the path, such as `/p%20x?q=1`, is rejected. A raw space or a raw `#` is rejected anywhere. A `+` stays a literal `+`. `verify()` returns the exact original representation; it is never rewritten to a decoded or `+` form. `1.0.0-rc.4` accepts the encoded space but rejects the other query examples above.

[`examples/validation_and_expiry.php`](../../examples/validation_and_expiry.php) issues and verifies a target containing `q=two%20words` and checks that verification returns the exact encoded target. See [Running the Examples](#running-the-examples).

## Canonical Contract

The [Package Reference](../../RETURN_TARGET_PACKAGE_REFERENCE.md) is the canonical public/runtime/behavioral contract and complete Public Runtime API inventory. This guide provides consumer integration guidance and does not replace it.

## Development Verification

The repository's Consumer Verification Harness uses a separate Composer root and clean-state runs to prove production autoload and external-consumer behavior. It is a verification gate and is not a substitute for the maintained examples above.
