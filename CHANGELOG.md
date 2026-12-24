# Changelog

All notable changes to this project will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and release entries use Semantic Versioning.

## [Unreleased]

## [1.0.0-rc.5] - 2026-12-24

### Changed

- **Breaking:** `ReturnTargetRestrictionPolicyInterface::allows()` now receives `(string $path, ?string $query)` instead of one decoded string (`DEC-009`, superseding `DEC-004`). The path is decoded once and the query is the exact original, so an escaped `?` or `&` can no longer hide part of a target from a Host policy. Every Host policy must change its signature; see the [migration note](docs/guides/USAGE_GUIDE.md#policy-workflow).
- **Breaking:** `InvalidReturnTargetConfigurationException` now extends `SystemMaatifyException` with the `MAATIFY_ERROR` code, HTTP status 500, and no client-safe message. It was an `InvalidArgumentMaatifyException` with `INVALID_ARGUMENT` and HTTP status 400. Hosts that handle it through the old parent type, code, or status must change that handling.
- **Breaking:** query data that was rejected is now accepted: an escaped `#` or backslash, an escaped percent sign that forms another escape (such as `%2520`), and raw `[` and `]`. Escaped control characters stay rejected, the path rules are unchanged, and every target that `1.0.0-rc.4` canonical validation accepted still passes canonical validation. The token wire format and cryptography do not change, but that does not guarantee that a token issued by `1.0.0-rc.4` is accepted: `verify()` still applies every normal condition (signature, key, audience, and expiry) and the current Host policy, and a corrected policy can reject a target it allowed before.
- CI verifies that the actual PHP interpreter is a Stable release of the expected minor and records its version, and no longer applies PHP security patch floors or per-patch security evidence (`DEC-008`, superseding `DEC-007`). The project that runs PHP owns its interpreter security policy. No change to the public API, runtime behavior, `require.php` (`^8.4`), or dependencies.
- Git and Composer archives no longer ship development-governance assets (`AGENTS.md`, `.agents/`, and `docs/php-engineering-standards/`), and release and published artifact verification reject them. They stay in the repository. Retained decision records link to the pinned standards on GitHub.

### Security

- The key provider and root key parameters of the canonical service and its internal codec are now marked with PHP's native `#[\SensitiveParameter]`, so PHP redacts them in exception and error traces. A Host `KeyProviderInterface` implementation must mark its own secret parameters, because PHP does not inherit the attribute.
- Require `maatify/crypto` `^1.0.1` instead of `^1.0` (`DEC-010`, superseding `DEC-009`), which excludes the version affected by [GHSA-wp66-4j56-266h](https://github.com/Maatify/crypto/security/advisories/GHSA-wp66-4j56-266h). No change to the public API signatures, the token format, or the cryptography.

## [1.0.0-rc.4] - 2026-12-11

### Changed

- The Package Reference consumer flow now shows each step's output: `issue()` returns an opaque token or `null`, the Host transports the token, and `verify()` returns a `VerifiedReturnTargetDTO` or `null`.
- The `ReturnTargetConfig` documentation now states that PHP applies its parameter type rules before the constructor validates and stores the values.
- Declare PHP `^8.4` and set the Composer platform to `8.4.0`, replacing the `>=8.4.27 <8.5.0 || >=8.5.12 <8.6.0` range of `1.0.0-rc.3` (`DEC-007`, superseding `DEC-006`). The constraint now states technical compatibility only: it admits every PHP version that `1.0.0-rc.3` admitted, earlier 8.4 and 8.5 patches, and the 8.6 line, and it excludes PHP 9. `ext-openssl` and `ext-sodium` stay required transitively through `maatify/crypto`. Composer no longer rejects an older patch level of an admitted minor, so install-time eligibility widens and is not a security certification or a support claim. Running a PHP release with current security fixes remains the Host's responsibility.
- Verify the interpreter security policy in CI instead of in the Composer constraint. CI checks the actual installed PHP, before any package check, against the floors of the pinned PHP Runtime Security Standard (8.4.28 and 8.5.13), and, for PHP 8.6, against recorded official php.net evidence for the exact actual patch (8.6.0). A separate guard proves that `require.php` is equivalent to `^8.4` through Composer's own constraint semantics. The CI matrix tests PHP 8.4, 8.5, and 8.6, resolves latest dependencies against the actual interpreter, and resolves lowest dependencies on the technical minimum platform.
- Align Release Artifact Verification and Published Artifact Verification with the current contract: the verifier retains the file hashes of both archives and the mechanical results, rejects symbolic links and a committed manifest version, reads the changelog with the CommonMark parser for document-level level-2 headings (not code, escaped text, comments, list items, or block quotes) and does not pass a raw HTML heading, accepts the target as the first release section with `[Unreleased]` omitted or present once as the first heading, and reads closing hashes only when separated by a space (not comments, fences, literal HTML blocks, whole-paragraph setext text, or other sections), validates its own evidence with the reader that consumes it, uses one prohibited-path list that includes empty directories, reports the mechanical and Lead-review components of each release presentation obligation, and never overwrites or fakes evidence (it is verified in a staging file that the run creates and then published under the exact name without overwriting or writing into an existing directory, so a failed write leaves no partial file, and success is reported only for the published bytes), and checks the verifier file that actually runs. Published Artifact Verification reads that retained evidence once into a snapshot and consumes it by the digest the Lead accepted and a reference to the Lead's recorded acceptance, without parsing the record; its result is mechanical and the full result depends on that recorded acceptance. It fails closed on malformed or inconsistent evidence, and states a failure cause (`evidence`, `channel`, or `undetermined`) only from checked evidence; a failing Composer call is always `undetermined` and its log is kept, and it never claims a published-content fault from metadata or a local tag.
- Add four runnable consumer examples (`restriction_policy.php`, `validation_and_expiry.php`, `key_rotation.php`, `error_handling.php`) beside `basic_usage.php`, each linked from a Usage Guide walkthrough, and run all five in `composer check:examples`. `basic_usage.php` now uses the shared `SystemClock` and shows the package's own JSON for the result. No change to the public API, runtime behavior, or dependencies.
- Add `league/commonmark` (`^2.10.11`) as a development dependency only, for release verification. No change to the public API, runtime behavior, or runtime dependencies compared with `1.0.0-rc.3`; consumers install nothing new.

## [1.0.0-rc.3] - 2026-11-15

### Changed

- Require PHP `>=8.4.27 <8.5.0 || >=8.5.12 <8.6.0`. Consumers on earlier patches must update PHP before installing this RC.
- Update repository URLs to Maatify-ltd and apply the free written proprietary authorization process under DEC-005.
- Demonstrate percent-encoded query spaces from a Composer consumer project.

## [1.0.0-rc.2] - 2026-10-02

### Changed

- Query-space boundary (`DEC-004`, superseding `DEC-003`; tracked in issue #21): a single-decoded U+0020 SPACE that originates from the query component, such as `/p?q=two%20words`, is now accepted. The exact original representation is still preserved by `issue()` and `verify()`, and a restriction policy still receives the single-decoded inspection form exactly once.

### Security

- The security contract is unchanged except for the point above: a raw SPACE anywhere and a decoded SPACE originating from the path (for example `/p%20x?q=1`) are still rejected, as are decoded NUL, CR/LF and other controls, DEL, backslash, `#`, and second-stage percent escapes in the query. A literal `+` is not decoded to SPACE. There is no new public API, configuration, token-format, crypto, or TTL change.

## [1.0.0-rc.1] - 2026-09-30

### Added

- Framework-agnostic stateless handling of internal return targets through the public `ReturnTargetServiceInterface` and canonical `HmacReturnTargetService`.
- Opaque, expiring `rt1` HMAC tokens with exact original-target preservation, current-policy revalidation during verification, and `VerifiedReturnTargetDTO` results.
- Canonical internal-target validation with an optional restrict-only Host policy, plus Host integration through `KeyProviderInterface` and `ClockInterface`.
- Typed configuration and classified crypto-configuration failure semantics, with normal target, token, policy, and expiry rejection kept separate from unexpected provider or Host-policy failures.
- Consumer Usage Guide, maintained runnable Public API example, external Consumer Verification Harness, and current Package Reference/README navigation.

### Security

- The canonical token is signed rather than encrypted and must not carry secrets or confidential data; HTTP, routing, authentication, authorization, persistence, key storage, and redirect execution remain Host-owned.

[Unreleased]: https://github.com/Maatify-ltd/php-return-target/compare/v1.0.0-rc.5...HEAD
[1.0.0-rc.5]: https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.5
[1.0.0-rc.4]: https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.4
[1.0.0-rc.3]: https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.3
[1.0.0-rc.2]: https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.2
[1.0.0-rc.1]: https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.1
