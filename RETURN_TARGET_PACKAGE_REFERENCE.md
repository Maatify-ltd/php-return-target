# Return Target Package Reference

## Package Purpose

The package provides stateless signed internal return-target handling as a framework-agnostic Composer library.

This reference describes artifact target `1.0.0-rc.5` and the release state at its qualification. At qualification, the target is unpublished, the published Release Candidate is [`v1.0.0-rc.4` on Packagist](https://packagist.org/packages/maatify/php-return-target#v1.0.0-rc.4), and no Stable release or Stable support line exists. The target has breaking changes after `1.0.0-rc.4` (see the [CHANGELOG](CHANGELOG.md#100-rc5)); use [the reference at its tag](https://github.com/Maatify-ltd/php-return-target/blob/v1.0.0-rc.4/RETURN_TARGET_PACKAGE_REFERENCE.md) for `1.0.0-rc.4`.

## Public Runtime Contract

- `Maatify\ReturnTarget\Service\ReturnTargetServiceInterface` — `accepts(string): bool`, `issue(string): ?string`, and `verify(string): ?VerifiedReturnTargetDTO`.
- `Maatify\ReturnTarget\Service\HmacReturnTargetService` — canonical implementation.
- `Maatify\ReturnTarget\Validation\ReturnTargetRestrictionPolicyInterface` — optional restrict-only Host policy.
- `Maatify\ReturnTarget\Config\ReturnTargetConfig` — immutable validated audience and `1..3600` second TTL.
- `Maatify\ReturnTarget\DTO\VerifiedReturnTargetDTO` — readonly result with exactly `target` and `expiresAt`.
- `Maatify\ReturnTarget\Exception\ReturnTargetExceptionInterface` — package exception marker.
- `Maatify\ReturnTarget\Exception\InvalidReturnTargetConfigurationException` — invalid configuration.
- `Maatify\ReturnTarget\Exception\ReturnTargetCryptoConfigurationException` — classified canonical crypto/key configuration failure.

### Shared Service Behavioral Floor

`ReturnTargetServiceInterface` is a common substitution boundary for the canonical
service and complete Host-supplied implementations. A Host implementation may choose
its own token format, cryptographic mechanism, key management, validation internals,
TTL policy, and storage/persistence internals. It conforms only when `accepts()` reports
current internal-target acceptance, `issue()` returns an opaque token for an accepted
target or null for normal rejection without a fallback target, and `verify()` returns a
currently accepted, non-expired `VerifiedReturnTargetDTO` or null for normal rejection.
`expiresAt` is the authoritative Unix timestamp in seconds.

The guarantees below are canonical-only properties of `HmacReturnTargetService`, not
additional requirements imposed on every Host implementation.

The service constructor is `HmacReturnTargetService(ReturnTargetConfig, KeyProviderInterface, ClockInterface, ?ReturnTargetRestrictionPolicyInterface = null)`. `accepts()` validates the original target and, only when canonical validation accepts it, invokes the optional policy exactly once with the single-decoded path and the exact original query; a target that fails canonical validation is never passed to the policy, and a policy that does not allow the target makes the result a rejection. `issue()` returns null for normal rejection (canonical or policy), uses `ClockInterface::now()->getTimestamp()`, and signs the exact original representation. `verify()` passes the Clock timestamp to the internal codec, re-applies current validation and policy, rejects when `now >= exp`, and returns the exact recovered original representation.

The validator rejects unsafe target forms, original targets larger than 2048 bytes, and
malformed percent escapes. It decodes the path once for inspection and never trims,
normalizes, recursively decodes, or rewrites. The exact original representation is preserved
in canonical token payloads and public results; the decoded path is never stored or returned
as a replacement.

### Path and query boundary

The target is split on its first raw `?`, and each part has its own rules:

- **Path:** decoded once for inspection. The decoded path is rejected when it contains a
  space, a control character, DEL, a backslash, `#`, or a newly formed percent escape such
  as the second stage of `%2520`, when it exposes an authority, or when it has a dot
  segment. `/p%20x?q=1` is rejected. An escaped `%3F` stays path data.
- **Query:** data. Raw characters must be valid RFC 3986 query characters, and raw `[` and
  `]` are also accepted. Escapes for ASCII control characters and DEL, such as `%0A`, are
  rejected. Every other valid escape is accepted, so `/p?q=two%20words`, `/s?q=c%23`,
  `/orders?filter[status]=open`, and `/login?next=%2Fs%3Fq%3Da%2520b` are accepted.
- A raw space or a raw `#` is rejected everywhere, and a literal `+` stays a literal `+`.
- The exact original representation is preserved: `verify()` returns exactly
  `/p?q=two%20words`, not `/p?q=two words` or `/p?q=two+words`.

This boundary was recorded by [DEC-009](docs/decisions/DEC-009-RESTRICTION-POLICY-INPUT-AND-QUERY-DATA-BOUNDARY.md)
and stays in force under [DEC-010](docs/decisions/DEC-010-CRYPTO-DEPENDENCY-MAJOR-AND-LOWER-BOUND-OWNERSHIP.md). `v1.0.0-rc.4` and earlier
releases reject an escaped `#`, backslash, or second-stage escape, and raw brackets, in the
query.

The service does not catch unknown external/provider or Host-policy throwables. Both
package-owned exceptions, `InvalidReturnTargetConfigurationException` and
`ReturnTargetCryptoConfigurationException`, map to the `maatify/exceptions` system contract
with the `MAATIFY_ERROR` code. Classified codec
failures remain governed by the codec contract; unknown failures are not blanket-wrapped
or swallowed. The direct Runtime dependencies are PHP `^8.4`, `ext-hash`, `ext-json`,
`maatify/crypto ^1.0.1`, `maatify/exceptions ^1.0`, and `maatify/shared-common ^1.0`
(see Composer Ownership for what the PHP constraint does and does not claim).

## Public API Inventory

The implemented public API is the following current contract.

### `ReturnTargetServiceInterface`

```php
accepts(string $target): bool
issue(string $target): ?string
verify(string $token): ?VerifiedReturnTargetDTO
```

All conforming implementations provide the shared behavioral floor above: normal target
or token rejection returns `false` or `null` as applicable, issuance never substitutes
a fallback target, and successful verification returns a currently accepted,
non-expired result.

### `HmacReturnTargetService`

This `final` class is the canonical implementation of the interface.

```php
HmacReturnTargetService(
    ReturnTargetConfig $config,
    KeyProviderInterface $keyProvider,
    ClockInterface $clock,
    ?ReturnTargetRestrictionPolicyInterface $restrictionPolicy = null,
)
```

`KeyProviderInterface` and `ClockInterface` are public collaborator contracts supplied
by dependencies; they are not package-owned interfaces. The optional
`ReturnTargetRestrictionPolicyInterface` is the only Host extension inside this
canonical implementation.

### `ReturnTargetRestrictionPolicyInterface`

```php
allows(string $path, ?string $query): bool
```

This is a restrict-only policy. It is called once per acceptance evaluation, after
canonical validation. It cannot widen the package-owned safety boundary.

- `$path` is the validated path, percent-decoded exactly once. A `?` in it is path data, never
  the start of a query. An escaped `%2F` is not distinguishable from `/`.
- `$query` is the exact original query without its leading `?`, still percent-encoded, so the
  Host can pass it to its own query parser. It is `null` when the target has no query and `""`
  when the query is empty.

### `ReturnTargetConfig`

```php
new ReturnTargetConfig(string $audience, int $ttlSeconds)
```

The readonly public values are `audience` and `ttlSeconds`. Canonical constraints are:

- `audience` is `1..64` bytes and contains only `A-Z`, `a-z`, `0-9`, `.`, `_`, or `-`.
- `ttlSeconds` is `1..3600` seconds.

### `VerifiedReturnTargetDTO`

```php
new VerifiedReturnTargetDTO(string $target, int $expiresAt)
```

The readonly public properties are `target` and `expiresAt`. `expiresAt` is the
authoritative Unix timestamp in seconds. The DTO implements `JsonSerializable` and its
exact serialization shape is:

```php
[
    'target' => string,
    'expiresAt' => int,
]
```

No additional fields are part of this result contract.

### Package-owned exceptions

The current package-owned exception contracts are `ReturnTargetExceptionInterface`,
`InvalidReturnTargetConfigurationException`, and
`ReturnTargetCryptoConfigurationException`. Their stable semantics are:

- `InvalidReturnTargetConfigurationException` and `ReturnTargetCryptoConfigurationException`
  extend `SystemMaatifyException` with the `MAATIFY_ERROR` code: category `SYSTEM`, HTTP
  status 500, and not client-safe. The Host supplies the configuration and the keys, so
  neither is invalid end-user input.

Not every throwable is package-owned: unknown provider, infrastructure, and Host-policy
throwables propagate unchanged.

## Canonical HMAC Security and Configuration Contract

### Token semantics

The canonical token family is `rt1`. Tokens are opaque to consumers; consumers must not
parse or depend on internal framing. The canonical token is signed, not encrypted. It
provides integrity, authenticity, bounded lifetime, and context/audience isolation, but
does not provide confidentiality.

Return targets and tokens must not carry passwords, credentials, session secrets, API
secrets, confidential tokens, sensitive PII, or other confidential data. Wire-format
internals remain an implementation detail rather than a consumer contract.

### Resource and key bounds

- The maximum target length is `2048` bytes.
- The maximum token length is `4096` bytes.
- Configuration uses the audience and TTL constraints stated above.

The canonical HMAC implementation requires exactly one ACTIVE key, a non-empty active
key ID, and key material supplied by the Host through the public `KeyProviderInterface`.
The key material must satisfy the consumed crypto/HKDF contract; this reference does
not add a separate minimum key length.

The package marks its parameters that receive the key provider or key material with
PHP's `#[\SensitiveParameter]`, so PHP redacts them in exception and error traces.
PHP does not inherit the attribute: a Host implementation of `KeyProviderInterface`
must mark its own secret parameters.

### Verification failure semantics

- Unknown `kid`, decryption-disallowed key, expired, malformed, or untrusted token:
  normal rejection returning `null`.
- No active key, multiple active keys, classified HKDF or key-configuration failure,
  or inconsistent post-lookup key state: `ReturnTargetCryptoConfigurationException`.
- Unknown provider or infrastructure throwables: propagate unchanged.

### Exact target and redirect boundary

The original target representation is preserved exactly. The decoded path is for
inspection only, and the package does not perform redirects. If a Host decodes,
normalizes, resolves, rewrites, or otherwise transforms the verified returned target
before redirecting, the Host owns re-validation of the transformed value.

## Verification Architecture

- **Unit:** protects isolated canonical logic and edge cases.
- **System:** protects public library workflows from the Public API to observable
  results across the real in-process implementation chain.
- **Consumer Verification Harness:** uses a separate Composer root, production
  autoload, clean-state execution, two independent runs, and a Public API workflow.
  It complements, and does not replace, Unit/System verification or Real Host
  Validation.
- **Integration applicability:** the package currently owns no persistence, database,
  or external-service Runtime boundary. A database/service Integration suite is not
  applicable to the current contract.

## Current Boundary

- The package currently has no persistence, database, SQL, or PDO behavior.
- The package does not own framework, HTTP, router, session, or controller behavior.
- The package does not contain Host-specific authentication flows.
- The Host owns HTTP, router, session, authentication, authorization, actual redirect execution, fallback destinations, and Host-specific route policy.
- The internal token/crypto codec and `VerifiedTokenPayloadDTO` are not Public APIs and are not Host-replaceable.

## Source Topology

**Source Topology: Single Capability**, as recorded in the Owner-approved [DEC-002 — Single Capability Source Topology](docs/decisions/DEC-002-SINGLE-CAPABILITY-SOURCE-TOPOLOGY.md).

The `Adapter/`, `Config/`, `DTO/`, `Exception/`, `Service/`, and `Validation/` responsibilities are materialized for the implemented Runtime.

## Composer Ownership

Composer identity, requirements, dependencies, autoloading, configuration, stability, and distribution metadata are owned by `composer.json`.

The current direct Runtime dependencies are PHP `^8.4`, `ext-hash *`, `ext-json *`, `maatify/crypto ^1.0.1`, `maatify/exceptions ^1.0`, and `maatify/shared-common ^1.0`. `ext-openssl` and `ext-sodium` are required transitively through `maatify/crypto`. The approved `maatify/crypto` line is Major 1, and `composer.json` owns the lower bound within it ([DEC-010](docs/decisions/DEC-010-CRYPTO-DEPENDENCY-MAJOR-AND-LOWER-BOUND-OWNERSHIP.md)).

The PHP constraint states technical Composer eligibility only: it admits PHP 8.4.0 and later within PHP 8 and excludes PHP 9, with `config.platform.php` at `8.4.0` as the virtual minimum for dependency resolution ([DEC-008](docs/decisions/DEC-008-PHP-COMPATIBILITY-AND-INTERPRETER-VERIFICATION.md)). It is not verified support, a security certification, or a patch floor. Which PHP minors this repository's CI exercises is a separate CI matter, where each lane verifies and records the actual Stable interpreter without judging its security patch level. The Host owns the runtime it operates and its security patch level.

## Technical Consumer Workflow

The canonical consumer workflow is:

```text
Host target
→ ReturnTargetServiceInterface / canonical HmacReturnTargetService
→ issue(target): canonical acceptance / optional Host restriction
→ opaque token / normal null rejection
→ Host-owned token transport
→ verify(token): token checks, expiry, and current acceptance / optional Host restriction
→ VerifiedReturnTargetDTO / normal null rejection
→ Host-owned redirect decision and execution
```

`issue()` returns a token or `null`, and `verify()` returns a `VerifiedReturnTargetDTO`
or `null`. `accepts()` returns `bool` for a check that issues no token.

The Host checks each result before the next step. A `null` from `issue()` ends the flow:
there is no token to transport. A `null` from `verify()` ends it before any use of a target:
the Host acts only on a non-null `VerifiedReturnTargetDTO`, and a `null` is a normal rejection,
never a fallback target.

The Host constructs and supplies the public `KeyProviderInterface`, the `ClockInterface` implementation, and the optional `ReturnTargetRestrictionPolicyInterface`. The Host also owns key loading, HTTP, router, session, authentication, authorization, fallback destinations, and redirect execution. The canonical package implementation owns target validation and token verification; it never executes a redirect.

See the [Usage Guide](docs/guides/USAGE_GUIDE.md) for integration guidance and [examples/](examples/) for maintained Public API examples. Those artifacts explain and demonstrate this contract; they are not alternative contract sources.

## Extension Guide

### Complete Host Implementation

A Host may implement `ReturnTargetServiceInterface` as a complete replacement
implementation. It is bound only by the Shared Behavioral Floor described in
this reference. It may differ in token format, cryptography, key management,
validation internals, TTL policy, and storage or persistence internals, as
specified by DEC-010 (which supersedes DEC-009) and the Public Contract.

### Canonical HMAC Restriction Extension

With `HmacReturnTargetService`, the only Host extension point inside the
canonical implementation is `ReturnTargetRestrictionPolicyInterface`. It is a
restrict-only policy and does not expand canonical safety guarantees.

### Non-Extension Internals

The following are not extension surfaces:

- `HmacReturnTargetTokenCodec`;
- `CanonicalReturnTargetValidator`; and
- `VerifiedTokenPayloadDTO`.

No additional interface is created for these internals.

## Persistence / Operational Read Classification: Out of Scope

The package owns no persisted state, package tables, or schema, and no
operational reporting surface is applicable to the current contract. This is a
current-state classification and does not generalize the package's future
scope.
