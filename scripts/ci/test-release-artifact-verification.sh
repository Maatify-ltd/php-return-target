#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME='Release Verification Fixture' GIT_AUTHOR_EMAIL='fixture@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_AUTHOR_DATE='2026-01-01T12:00:00Z'
export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
unset COMPOSER COMPOSER_VENDOR_DIR
export COMPOSER_DISABLE_NETWORK=1 COMPOSER_HOME="$scratch/composer-home" COMPOSER_CACHE_DIR="$scratch/cache"

target=9.8.7-rc.1
tag="refs/tags/v$target"
fixture_verifier='[fixture] qualification-era verifier ran'
historical="$scratch/historical"
candidate="$scratch/candidate"
verifier=scripts/ci/verify-release-artifact.sh

expect_rejection() {
    local expected=$1
    shift
    local output
    if output="$("$@" 2>&1)"; then
        printf 'Expected rejection containing %s, got success:\n%s\n' "$expected" "$output" >&2
        exit 1
    fi
    if [[ "$output" != *"$expected"* || "$output" == *"$fixture_verifier"* ]]; then
        printf 'Unexpected rejection for %s:\n%s\n' "$expected" "$output" >&2
        exit 1
    fi
    printf 'Rejected: %s\n' "$expected"
}

git init -q "$historical"
mkdir -p "$historical/scripts/ci"
printf '#!/usr/bin/env bash\nset -eu\n[[ "$1" == "$(git rev-parse HEAD)" ]]\nprintf "%%s\\n" "%s"\n' \
    "$fixture_verifier" > "$historical/$verifier"
chmod +x "$historical/$verifier"
git -C "$historical" add -- "$verifier"
git -C "$historical" commit -qm 'Historical qualification fixture'
qualified_sha="$(git -C "$historical" rev-parse HEAD)"
historical_check=(bash "$script_dir/verify-historical-release-artifact.sh" "$historical" "$target" "$tag")

expect_rejection 'configured release tag is missing or differs' "${historical_check[@]}" "$qualified_sha"
git -C "$historical" tag "v$target" "$qualified_sha"
historical_output="$("${historical_check[@]}" "$qualified_sha")"
[[ "$historical_output" == *"$fixture_verifier"* ]]
printf '%s\n' "$historical_output"
expect_rejection 'Usage:' bash "$script_dir/verify-historical-release-artifact.sh" \
    "$historical" "$target" 'refs/tags/v9.8.7-rc.2' "$qualified_sha"
expect_rejection 'configured release tag is missing or differs' "${historical_check[@]}" \
    '0000000000000000000000000000000000000000'

git -C "$historical" config core.filemode false
chmod -x "$historical/$verifier"
expect_rejection 'Historical input should be executable' "${historical_check[@]}" "$qualified_sha"
chmod +x "$historical/$verifier"
git -C "$historical" update-index --assume-unchanged -- "$verifier"
printf '\n# Unexpected change\n' >> "$historical/$verifier"
expect_rejection 'Historical input bytes differ' "${historical_check[@]}" "$qualified_sha"
git -C "$historical" update-index --no-assume-unchanged -- "$verifier"
git -C "$historical" checkout -- "$verifier"

git -C "$historical" commit --allow-empty -qm 'Unrelated live checkout fixture'
expect_rejection 'historical checkout HEAD differs' "${historical_check[@]}" "$qualified_sha"
git -C "$historical" tag -f "v$target" >/dev/null
expect_rejection 'configured release tag is missing or differs' "${historical_check[@]}" "$qualified_sha"

git init -q "$candidate"
mkdir -p "$candidate/src" "$candidate/scripts/ci" "$candidate/docs/guides" "$candidate/examples"
printf '%s\n' '{"name":"maatify/php-return-target","type":"library"}' > "$candidate/composer.json"
printf '<?php\n' > "$candidate/src/Fixture.php"
cp "$script_dir/verify-release-artifact.sh" "$candidate/$verifier"
cp "$script_dir/check-release-artifact-presentation.php" "$candidate/scripts/ci/"
touch "$candidate/LICENSE" "$candidate/llms.txt" "$candidate/RETURN_TARGET_PACKAGE_REFERENCE.md" \
    "$candidate/docs/guides/USAGE_GUIDE.md" "$candidate/examples/basic_usage.php"
cat > "$candidate/README.md" <<'MARKDOWN'
# PHP Return Target

**Release artifact target — `9.8.7-rc.1` (Release Candidate)**

At qualification, `9.8.7-rc.1` is unpublished. The package is `maatify/php-return-target`.

```bash
composer require maatify/php-return-target:9.8.7-rc.1@RC
```

An equivalent command is `composer --no-plugins require "maatify/php-return-target:9.8.7-rc.1@RC"`.
The sample tool installs separately via `composer require maatify/php-return-target-examples:1.0.0`.
The alias form `composer r maatify/php-return-target:9.8.7-rc.1@RC` installs the same target.
A quoted separator stays in its value: `composer require --working-dir="/tmp/example;dir" maatify/php-return-target:9.8.7-rc.1@RC`.

```bash
composer require acme/example # separate from maatify/php-return-target
composer require maatify/php-return-target:9.8.7-rc.1@RC # install maatify/php-return-target
composer require psr/clock:1.0.0 # Do not run composer require maatify/php-return-target:9.8.7-rc.2@RC
composer require --working-dir="maatify/php-return-target" psr/clock:1.0.0
composer require maatify/php-return-target 9.8.7-rc.1@RC >install.log 2>&1
```

Composer's archive command is not an install step.
MARKDOWN
printf '## [Unreleased]\n\n## [%s]\n' "$target" > "$candidate/CHANGELOG.md"
printf 'Release artifact target: `%s` (Release Candidate).\nNo Stable release or Stable support line exists.\n' \
    "$target" > "$candidate/SECURITY.md"
printf '\nStable support is available only after publication of a Stable release.\n' >> "$candidate/SECURITY.md"

git -C "$candidate" add -- composer.json src/Fixture.php "$verifier" LICENSE llms.txt \
    RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md examples/basic_usage.php \
    README.md CHANGELOG.md SECURITY.md scripts/ci/check-release-artifact-presentation.php
git -C "$candidate" commit -qm 'Unpublished RC fixture'
candidate_sha="$(git -C "$candidate" rev-parse HEAD)"
candidate_check=(bash "$candidate/$verifier" "$target")
"${candidate_check[@]}" "$candidate_sha"
expect_rejection 'Usage:' "${candidate_check[@]}" HEAD

# The verifier checks both archives before deciding, so each must report its own rejection.
expect_rejection_in_each_archive() {
    local expected=$1 output format
    shift
    if output="$("$@" 2>&1)"; then
        printf 'Expected rejection containing %s, got success:\n%s\n' "$expected" "$output" >&2
        exit 1
    fi
    for format in git composer; do
        if [[ "$output" != *"$format archive $expected"* ]]; then
            printf 'Missing %s archive rejection for %s:\n%s\n' "$format" "$expected" "$output" >&2
            exit 1
        fi
    done
    printf 'Rejected in both archives: %s\n' "$expected"
}

expect_rejection_in_each_archive 'README does not declare' bash "$candidate/$verifier" '9.8.7-rc.2' "$candidate_sha"

# Commit each invalid document so its archives are byte-identical to that specimen.
expect_rejected_presentation() {
    local file=$1 description=$2 expected=$3
    git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
    cat >> "$candidate/$file"
    git -C "$candidate" commit -qm "$description" -- README.md CHANGELOG.md SECURITY.md
    expect_rejection_in_each_archive "$expected" "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
}

expect_rejected_presentation README.md 'Conflicting raw install command' 'README does not declare' <<'MARKDOWN'

composer require maatify/php-return-target:9.8.7-rc.2@RC
MARKDOWN

expect_rejected_presentation README.md 'Conflicting inline install command' 'README does not declare' <<'MARKDOWN'

Alternatively, run `composer require maatify/php-return-target:9.8.7-rc.2@RC`.
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install command on a shared line' 'README does not declare' <<'MARKDOWN'

Run `composer require maatify/php-return-target:9.8.7-rc.1@RC` or `composer require maatify/php-return-target:9.8.7-rc.2@RC`.
MARKDOWN

expect_rejected_presentation README.md 'Conflicting fenced install with a continuation' 'README does not declare' <<'MARKDOWN'

```bash
composer --working-dir /tmp/example require \
    "maatify/php-return-target:9.8.7-rc.2@RC"
```
MARKDOWN

expect_rejected_presentation README.md 'Conflicting require with a quoted global option' 'README does not declare' <<'MARKDOWN'

`composer --working-dir "/tmp/example dir" require "maatify/php-return-target:9.8.7-rc.2@RC"`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting require with a quoted global option assignment' 'README does not declare' <<'MARKDOWN'

`composer --working-dir="/tmp/example dir" require "maatify/php-return-target:9.8.7-rc.2@RC"`
MARKDOWN

expect_rejected_presentation README.md 'Install command missing an exact version' 'README does not declare' <<'MARKDOWN'

Alternatively, run `composer require maatify/php-return-target`.
MARKDOWN

expect_rejected_presentation README.md 'Conflicting operands in one Composer command' 'README does not declare' <<'MARKDOWN'

`composer require maatify/php-return-target:9.8.7-rc.1@RC maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install through the require alias' 'README does not declare' <<'MARKDOWN'

`composer r maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install through a require abbreviation' 'README does not declare' <<'MARKDOWN'

```bash
composer -n req maatify/php-return-target:9.8.7-rc.2@RC
```
MARKDOWN

expect_rejected_presentation README.md 'Conflicting global install' 'README does not declare' <<'MARKDOWN'

`composer global require maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting abbreviated global install' 'README does not declare' <<'MARKDOWN'

`composer -d /tmp/example g requir maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install after a quoted separator option' 'README does not declare' <<'MARKDOWN'

Alternatively, run `composer require --working-dir="/tmp/example;dir" maatify/php-return-target:9.8.7-rc.2@RC`.
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install after a quoted separator value' 'README does not declare' <<'MARKDOWN'

`composer --working-dir '/tmp/a&b|c' require maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install after a chained command' 'README does not declare' <<'MARKDOWN'

`composer validate && composer require maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install through a quoted executable' 'README does not declare' <<'MARKDOWN'

```bash
"composer" require maatify/php-return-target:9.8.7-rc.2@RC
```
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install through a quoted PHAR' 'README does not declare' <<'MARKDOWN'

`php "composer.phar" require maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install after a redirection' 'README does not declare' <<'MARKDOWN'

```bash
composer require >install.log maatify/php-return-target:9.8.7-rc.2@RC
```
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install through a path and descriptor redirection' 'README does not declare' <<'MARKDOWN'

`/usr/local/bin/composer require 2>&1 maatify/php-return-target:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Conflicting version in a separate operand' 'README does not declare' <<'MARKDOWN'

`composer require maatify/php-return-target 9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Install version from a shell expansion' 'README does not declare' <<'MARKDOWN'

`composer require "maatify/php-return-target:$VERSION"`
MARKDOWN

expect_rejected_presentation README.md 'Install command with an unterminated quote' 'README does not declare' <<'MARKDOWN'

```bash
composer require 'maatify/php-return-target:9.8.7-rc.1@RC
```
MARKDOWN

expect_rejected_presentation CHANGELOG.md 'Duplicated dated heading' 'CHANGELOG does not contain' <<'MARKDOWN'

## [9.8.7-rc.1] - 2026-01-01
MARKDOWN

git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
printf 'Release artifact target: `%s` (Release Candidate).\nStable support is now available.\n' \
    "$target" > "$candidate/SECURITY.md"
git -C "$candidate" commit -qm 'Premature support claim without valid markers' -- README.md CHANGELOG.md SECURITY.md
expect_rejection_in_each_archive 'SECURITY does not declare' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"

expect_rejected_presentation SECURITY.md 'Contradictory support claim alongside valid markers' 'SECURITY contradicts' <<'MARKDOWN'

Stable support is now available.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Contradictory support claim with Markdown and wrapping' 'SECURITY contradicts' <<'MARKDOWN'

> **Stable support** is currently
> available.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Contradictory support claim for a named release line' 'SECURITY contradicts' <<'MARKDOWN'

Stable support is now available for the 1.x release line.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Contradictory support claim for this package' 'SECURITY contradicts' <<'MARKDOWN'

Stable support is now available for this package.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Contradictory support claim for a version range' 'SECURITY contradicts' <<'MARKDOWN'

Stable support is now available for 1.x.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Contradictory support claim with a non-release condition' 'SECURITY contradicts' <<'MARKDOWN'

Stable releases are supported after all.
MARKDOWN
