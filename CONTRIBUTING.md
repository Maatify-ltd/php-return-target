# Contributing to maatify/php-return-target

## Package Identity

`maatify/php-return-target` is a framework-agnostic stateless return-target
library. The package owns its return-target acceptance, token issue and
verification boundaries. The Host owns HTTP, routing, sessions, authentication,
actual redirect execution, and key storage or loading policy.

## Ways to Contribute

Contributions may include bug fixes, tests, documentation corrections, and
compatible Runtime improvements. Keep changes focused on the affected contract
and do not add unrelated cleanup to the same change.

## Local Verification

Check the installed interpreter first with
`php scripts/ci/check-php-patch-floor.php <minor>` (`8.4`, `8.5`, or `8.6`). It
needs the pinned policy and, for PHP 8.6, official evidence for the exact actual
patch. Then run the sequences below in clean, disposable checkouts, for example
created with `git worktree add`, and delete them afterwards. The latest-compatible
sequence unsets `config.platform.php`, which changes `composer.json`; never undo
that by discarding changes in a working tree that holds your own work.

Latest-compatible, resolved against the actual interpreter. The original manifest is copied to a unique temporary file, not next to the checkout, and removed at the end. The `!` line stops the sequence if a `config.platform.php` override remains, including one from a global Composer configuration, exactly as the CI step does:

```text
composer validate --strict
original="$(mktemp)"
cp composer.json "$original"
composer config --unset platform.php
! composer config platform.php >/dev/null 2>&1
composer config platform
composer update --no-interaction --prefer-dist --no-progress
composer check-platform-reqs
php scripts/ci/check-php-constraint.php "$original"
php scripts/ci/check-php-constraint.php --self-test
rm -f "$original"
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

Lowest-supported, on the technical minimum platform `8.4.0` that `composer.json`
declares (`composer config platform.php` must print `8.4.0`), on a qualified
PHP 8.4:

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

Rerun the latest-compatible sequence in its own checkout after the lowest
check; the two never share a working tree.

## Testing Boundary

The repository has a Unit suite, a System suite, and a Consumer Verification
Harness. It has no Integration/database/service suite because this package owns
no persistence or external-service Runtime boundary. Do not invent a
`test:integration` command.

## Pull Requests

Pull Requests should be focused, update tests or documentation with the
affected contract, pass the applicable gates, disclose failures and skips, and
avoid unrelated changes.

## Architecture / Contract Changes

Changes to the Public API, security boundary, token protocol, source topology,
dependency architecture, or Host/package ownership require the applicable
decision or governance path before implementation when they constitute a
material decision.

## Security Reporting

Report vulnerabilities privately to `support@maatify.dev`, not through a public
issue.

## composer.lock

This reusable library may generate `composer.lock` temporarily during
dependency resolution. `composer.lock` must not be committed and must not ship
in the package source. A temporary lock file is not a finding by itself.
