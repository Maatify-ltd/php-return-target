# DEC-008 — PHP technical compatibility and interpreter verification

- **Decision ID:** `DEC-008`
- **Title:** PHP technical compatibility and interpreter verification
- **Status:** `ACTIVE`
- **Date:** `2026-12-23`
- **Decision Authority / Deciders:** Project Owner
- **Scope / Concern:** PHP interpreter technical compatibility declared by the package, and verification of the interpreter in its CI
- **Supersedes:** `DEC-007`
- **Superseded By:** None
- **Canonical Contract / Current Owner:** [composer.json](../../composer.json); interpreter verification is owned by [CI Workflow Standard §7.1](https://github.com/Maatify-ltd/php-return-target/blob/main/docs/php-engineering-standards/standards/packages/CI_WORKFLOW_STANDARD.md)

## Context

[DEC-007](DEC-007-RC4-PHP-TECHNICAL-COMPATIBILITY.md) set `^8.4` as the technical range and required CI to check the interpreter against the security patch floors of the pinned PHP Runtime Security Standard. The adopted Standards snapshot `00b71f00231aaaca820703f40e429093cfebee2c` limits that Standard to projects that run PHP (central `DEC-076`). It no longer applies to this package, and its pinned copy, which CI read the floors from, is no longer part of the adoption.

## Decision

- `require.php` stays `^8.4` and `config.platform.php` stays `8.4.0`. The platform setting is a virtual minimum for dependency resolution, not a security certification or a support claim.
- Composer eligibility is not verified support. Support for a PHP minor is claimed only for minors that Stable CI qualifies. No PHP major above 8 is admitted.
- Before package checks, CI verifies that the actual interpreter is an unsuffixed Stable release of the expected minor, records its exact version and the outcome, and fails closed otherwise.
- CI and release qualification of this package apply no PHP security patch floor, per-patch security evidence, or end-of-life condition. The project that runs PHP owns that policy.

## Rationale and consequences

A library does not choose the interpreter it runs on, so a floor in its CI does not protect a consumer's runtime. It does require maintenance for each PHP security release. A local copy of the floors was considered and not chosen for the same reason.

CI can now pass on a PHP patch with known vulnerabilities, so its result is compatibility evidence only. Dependency auditing with `composer audit` is unchanged. The runtime code, public API, and Composer constraints are unchanged. Published release candidates keep the qualification evidence recorded for them.
