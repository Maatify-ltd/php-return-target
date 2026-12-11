<div align="center">

# PHP Return Target

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://www.maatify.dev/company-profile/maatify_logo_white.svg">
  <source media="(prefers-color-scheme: light)" srcset="https://www.maatify.dev/company-profile/maatify_logo_dark.svg">
  <img alt="Maatify.dev" src="https://www.maatify.dev/company-profile/maatify_logo_dark.svg">
</picture>

[![Status](https://img.shields.io/badge/Status-Release%20Candidate-blue)](CHANGELOG.md)
[![Version](https://img.shields.io/badge/Version-1.0.0--rc.4-blue)](CHANGELOG.md#100-rc4)
[![PHP](https://img.shields.io/badge/PHP-%5E8.4-8892BF)](composer.json)
[![License](https://img.shields.io/badge/License-Proprietary-green)](LICENSE)
[![PHPStan](https://img.shields.io/badge/PHPStan-Level%20Max-4E8CAE)](phpstan.neon)

[![Packagist](https://img.shields.io/badge/Packagist-maatify%2Fphp--return--target-blue)](https://packagist.org/packages/maatify/php-return-target)
[![Monthly Downloads](https://img.shields.io/packagist/dm/maatify/php-return-target)](https://packagist.org/packages/maatify/php-return-target)
[![Total Downloads](https://img.shields.io/packagist/dt/maatify/php-return-target)](https://packagist.org/packages/maatify/php-return-target)
[![Maatify Ecosystem](https://img.shields.io/badge/Maatify-Ecosystem-blueviolet)](https://github.com/Maatify-ltd)
[![Install](https://img.shields.io/badge/Install-1.0.0--rc.4%40RC-blue)](#installation)

[![Usage Guide](https://img.shields.io/badge/Usage%20Guide-current-blue)](docs/guides/USAGE_GUIDE.md)
[![Examples](https://img.shields.io/badge/Examples-maintained-blue)](examples/)
[![Package Reference](https://img.shields.io/badge/Package%20Reference-canonical-blue)](RETURN_TARGET_PACKAGE_REFERENCE.md)
[![Changelog](https://img.shields.io/badge/Changelog-1.0.0--rc.4-blue)](CHANGELOG.md)
[![Security Policy](https://img.shields.io/badge/Security%20Policy-current-blue)](SECURITY.md)
[![Contributing Guide](https://img.shields.io/badge/Contributing%20Guide-current-blue)](CONTRIBUTING.md)

Stateless signed internal return-target handling for framework-agnostic PHP applications.

</div>

---

## Status at Qualification

**Release artifact target — `1.0.0-rc.4` (Release Candidate)**

This section records the release state when this artifact was qualified, and it does not change after publication. At qualification, `1.0.0-rc.4` is unpublished. At qualification, [`1.0.0-rc.3`](https://packagist.org/packages/maatify/php-return-target#v1.0.0-rc.3) is the published Release Candidate on Packagist, and no Stable release or Stable support line exists. For the current release state, see [Packagist](https://packagist.org/packages/maatify/php-return-target) and the [README on main](https://github.com/Maatify-ltd/php-return-target/blob/main/README.md).

## Key Features

- Validate internal return targets without rewriting their original representation.
- Issue opaque, expiring `rt1` HMAC tokens and verify them through a public service.
- Re-apply current target restrictions and expiry rules during verification.
- Keep HTTP, routing, authentication, redirect execution, and key loading under Host ownership.

## Requirements

- PHP `^8.4` (Composer installation eligibility: PHP 8.4.0 and later within PHP 8, excluding PHP 9)
- `ext-hash`
- `ext-json`
- `ext-openssl` and `ext-sodium`, required transitively through `maatify/crypto`
- `maatify/crypto` `^1.0`
- `maatify/exceptions` `^1.0`
- `maatify/shared-common` `^1.0`

Composer eligibility is not verified support, and it is not a security certification. This repository's CI exercises the Stable PHP `8.4`, `8.5`, and `8.6` interpreters that pass its security qualification, and nothing here claims support for other minors or a qualification of this release. Composer does not enforce PHP security patch levels, and this README states no patch floor. The Host chooses and operates a PHP release that carries current security fixes.

## Installation

After publication, install this exact artifact through Packagist:

```shell
composer require maatify/php-return-target:1.0.0-rc.4@RC
```

For the published `rc.3` at qualification, see its [version-specific README](https://github.com/Maatify-ltd/php-return-target/blob/v1.0.0-rc.3/README.md).

## Quick Usage

```php
$service = new HmacReturnTargetService(
    new ReturnTargetConfig('admin-auth', 60),
    $hostKeyProvider,
    $hostClock,
    $optionalHostRestrictionPolicy,
);

$token = $service->issue('/orders/15');
$verified = $token === null ? null : $service->verify($token);
```

The Host supplies the `KeyProviderInterface`, `ClockInterface`, and optional restrict-only policy. See the [Usage Guide](docs/guides/USAGE_GUIDE.md) and the [basic usage example](examples/basic_usage.php) for a complete runnable construction; the guide links one example for each capability.

## Public Runtime API

The public substitution boundary is `ReturnTargetServiceInterface`. The canonical implementation is `HmacReturnTargetService`; its public collaborators are `ReturnTargetConfig`, `ReturnTargetRestrictionPolicyInterface`, `KeyProviderInterface`, and `ClockInterface`. Successful verification returns `VerifiedReturnTargetDTO`; normal target, token, policy, or expiry rejection returns `false`/`null` according to the operation. The [Package Reference](RETURN_TARGET_PACKAGE_REFERENCE.md) is the complete canonical contract and API inventory.

## Boundaries

The package does not execute redirects and does not own HTTP, routing, sessions, authentication, authorization, persistence, databases, or token consumption state. The Host owns those concerns and the construction of key material and time policy.

The canonical `rt1` token is signed, not encrypted, and must not carry confidential information or secrets.

Normal target, token, policy, or expiry rejection returns `false` or `null`. Invalid canonical configuration throws `InvalidReturnTargetConfigurationException`; classified canonical crypto/key configuration failures throw `ReturnTargetCryptoConfigurationException`; unknown provider, external, or Host-policy throwables propagate unchanged.

## Documentation

- [Usage Guide](docs/guides/USAGE_GUIDE.md) — consumer fit, boundaries, and workflows.
- [Examples](examples/) — five runnable Public API examples, one per capability, mapped in the Usage Guide.
- [Package Reference](RETURN_TARGET_PACKAGE_REFERENCE.md) — canonical public/runtime/behavioral contract.
- [Changelog](CHANGELOG.md) — factual project history.
- [Release artifact verification](docs/guides/RELEASE_ARTIFACT_VERIFICATION.md) — exact candidate archive checks.
- [Published artifact verification](docs/guides/PUBLISHED_ARTIFACT_VERIFICATION.md) — exact Packagist dist identity and contents.
- [Security Policy](SECURITY.md) — private vulnerability reporting route and package security ownership.
- [Contributing Guide](CONTRIBUTING.md) — contribution paths, local verification, and repository workflow.
- [Code of Conduct](CODE_OF_CONDUCT.md) — community collaboration and conduct rules.

## Quality Status

The repository defines local and CI gates for Composer validation, Composer 2.10 dependency policy audit, latest/lowest dependency resolution, PHP 8.4/8.5/8.6 tests, PHPStan max, formatting, syntax, whitespace, examples, Consumer Verification, and workflow lint. GitHub `Final Gate` is the stable aggregate CI check; the actual status for a commit is reported by its GitHub Actions run.

## Development and Testing

Before running the local checks, run `php scripts/ci/check-php-patch-floor.php <minor>`
with the minor of your installed PHP (`8.4`, `8.5`, or `8.6`). The check prints
the actual PHP version, the pinned security policy snapshot (Standard, version
and adoption commit), the basis it relied on, and the outcome. It requires an
unsuffixed Stable release at or above the pinned canonical floor for that
minor. For a minor without a canonical floor it requires official php.net
evidence for the exact actual patch, recorded for the pinned policy snapshot
with its retrieval date, sources and security basis; a patch that the evidence
does not list does not qualify by inference from a lower one. It reads the
floors from the pinned PHP Runtime Security Standard and holds no floor table of
its own. Run `php scripts/ci/check-php-patch-floor.php --self-test` to verify
these rules with synthetic interpreter identities. Composer eligibility
(`require.php`) is checked separately by `composer check:php-constraint`, which
requires the constraint to be equivalent to the approved `^8.4`; its
`--self-test` proves that mutated constraints are rejected.

Latest-compatible local sequence, resolved against the actual interpreter. It
changes `composer.json` (it unsets `config.platform.php`), so run it in a clean,
disposable checkout, for example `git worktree add ../return-target-latest HEAD`,
and remove that checkout afterwards. Do not run it in a working tree that holds
changes you want to keep, and do not discard anything to undo it: delete the
disposable checkout instead. CI keeps a copy of the original manifest and checks
it, not the modified one, in the technical step. The original is copied to a unique temporary file, never next to the checkout, and an `EXIT` trap removes it whether the sequence passes or fails. The explicit `if … exit 1` stops the sequence, as the CI step does, when the `config.platform.php` override is still present after the unset; `set -eu` stops it at the first failing command.

```bash
# Run this as a script in the disposable checkout (for example: bash latest.sh), not by pasting it
# into an interactive shell: `exit` and `set -e` would close or misbehave in that shell.
set -eu
original="$(mktemp)"
trap 'rm -f "$original"' EXIT
composer validate --strict
cp composer.json "$original"
composer config --unset platform.php
if composer config platform.php >/dev/null 2>&1; then
    echo 'A config.platform.php override remains; resolution would not use the actual interpreter.' >&2
    exit 1
fi
echo "Effective config.platform: $(composer config platform)"
composer update --no-interaction --prefer-dist --no-progress
composer check-platform-reqs
php scripts/ci/check-php-constraint.php "$original"
php scripts/ci/check-php-constraint.php --self-test
composer audit --no-interaction --abandoned=fail
composer check:syntax
composer check:whitespace
composer format:check
composer analyse
composer test:unit
composer test:system
composer check:examples
composer verify:consumer
composer check:workflows
```

Lowest-supported dependency sequence, in another clean, disposable checkout. It
resolves on the technical minimum platform `8.4.0` that `composer.json` already
declares, so it needs no manifest change, and the real interpreter must be a
qualified PHP 8.4 (`php scripts/ci/check-php-patch-floor.php 8.4`):

```text
composer validate --strict
composer config platform.php
composer update --prefer-lowest --prefer-stable --no-interaction --prefer-dist --no-progress
composer check-platform-reqs
composer check:php-constraint
composer audit --no-interaction --abandoned=fail
composer check:syntax
composer check:whitespace
composer format:check
composer analyse
composer test:unit
composer test:system
composer check:examples
```

The effective platform that `composer config platform.php` prints must be
`8.4.0`. `composer check-platform-reqs` checks the real interpreter, not the
virtual platform. The Consumer Verification Harness performs two independent clean Composer consumer resolutions and removes generated consumer state after each run. CI tests PHP `8.4`, `8.5`, and `8.6`. Its `Final Gate` aggregates quality, tests,
lowest-dependency resolution, consumer verification, workflow lint, and
historical release artifact verification.

On PHP 8.5, run `bash scripts/ci/test-per-cs-31-delta.sh` to check the composed
formatter and supplemental verifier against the pipe syntax fixtures. See
[Release Artifact Verification](docs/guides/RELEASE_ARTIFACT_VERIFICATION.md)
for the local archive checks.

## License

This package is proprietary software owned by Maatify Ltd. Obtain written
authorization before use by requesting a free license from
[support@maatify.dev](mailto:support@maatify.dev). Include your organization name,
if applicable, and a contact email for license administration, security
advisories, and critical update notices. See [LICENSE](LICENSE) for the terms.

## Author

Engineered by **Mohamed Abdulalim** ([@megyptm](https://github.com/megyptm))<br>
Backend Lead & Technical Architect<br>
[https://www.maatify.dev](https://www.maatify.dev)

---

<div align="center">

[Built with ❤️ by Maatify.dev — Unified Ecosystem for Modern PHP Libraries](https://www.maatify.dev)

</div>
