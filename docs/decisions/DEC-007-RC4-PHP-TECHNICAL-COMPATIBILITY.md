# DEC-007 — RC.4 PHP technical compatibility boundary

- **Decision ID:** `DEC-007`
- **Title:** RC.4 PHP technical compatibility boundary
- **Status:** `ACTIVE`
- **Date:** `2026-12-08`
- **Decision Authority / Deciders:** Project Owner, approved in [Issue #27](https://github.com/Maatify-ltd/php-return-target/issues/27#issuecomment-7513952709) (solution A, following the F08 [study](https://github.com/Maatify-ltd/php-return-target/issues/27#issuecomment-7513641114) and [diagnostic evidence](https://github.com/Maatify-ltd/php-return-target/issues/27#issuecomment-7512081300))
- **Scope / Concern:** PHP interpreter technical compatibility declared by the package for `1.0.0-rc.4`
- **Supersedes:** `DEC-006`
- **Superseded By:** None
- **Canonical Contract / Current Owner:** [composer.json](../../composer.json); security qualification is owned by [PHP Runtime Security Standard](../php-engineering-standards/standards/php/PHP_RUNTIME_SECURITY_STANDARD.md) and [CI Workflow Standard §§6–7.1](../php-engineering-standards/standards/packages/CI_WORKFLOW_STANDARD.md)

## Context

`DEC-006` set `>=8.4.27 <8.5.0 || >=8.5.12 <8.6.0` for `1.0.0-rc.3` solely to enforce security patch floors at Composer resolution time. Since then, `DEC-064` of the pinned Standards separates the package's technical PHP compatibility (`require.php`, `config.platform.php`) from CI/release security qualification and from Host runtime security. The source and its direct dependencies show no technical need for a patch-level minimum: every direct runtime dependency (`maatify/crypto`, `maatify/exceptions`, `maatify/shared-common`) requires PHP `^8.2`, and the F08 diagnostic found no technical requirement above the minor baseline: the source uses no syntax or API that needs a specific 8.4 patch release. The minimum minor `8.4` follows the canonical Composer Standard §15.1 baseline and the recorded technical evidence; this decision does not claim that a language feature available only in PHP 8.4 is required.

## Decision

For `1.0.0-rc.4`:

- `require.php` is `^8.4` and `config.platform.php` is `8.4.0`, the lowest concrete PHP version the constraint admits. The platform setting is a virtual minimum for dependency resolution, not a security certification or a support claim.
- All other `composer.json` constraints, policy, plugin and stability settings are unchanged by this decision's change. The later `require-dev` addition of `league/commonmark` for release verification is approved separately by the Owner ([approval](https://github.com/Maatify-ltd/php-return-target/pull/33#issuecomment-7571728722)) and does not change this decision or its PHP scope.
- Composer eligibility is not verified support. Support for a PHP minor is claimed only for minors that Stable CI qualifies. No PHP major above 8 is admitted.
- Security qualification stays outside `require.php`. CI verifies the actual interpreter fail-closed against the pinned canonical floors (or official branch evidence where the pinned Standard has none) before package checks. A Host owns its own runtime enforcement.

## Rationale and consequences

Coupling `require.php` to security floors forces a public manifest change for every upstream security release and is retired by `DEC-064`. The new range admits every PHP version that `1.0.0-rc.3` admitted and adds earlier patches of 8.4 and 8.5 and the 8.6 line, so install-time eligibility widens. Composer no longer blocks installation on an older patch level of an admitted minor; consumers and Hosts remain responsible for running a patched PHP. The published `1.0.0-rc.3` and `1.0.0-rc.2` keep their recorded constraints; `DEC-006` is preserved as the historical RC.3 decision.
