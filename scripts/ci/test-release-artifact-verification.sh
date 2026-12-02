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
[`9.8.7-rc.0`](https://packagist.org/packages/maatify/php-return-target#v9.8.7-rc.0) is the published Release Candidate.

After publication, install this exact artifact through Packagist:

```shell
composer require maatify/php-return-target:9.8.7-rc.1@RC
```

The sample tool installs separately via `composer require maatify/php-return-target-examples:1.0.0`.

```bash
composer validate --strict
```

Manual installation does not need Composer.

Copy the maatify/php-return-target sources only under a written license.
MARKDOWN
printf '## [Unreleased]\n\n## [%s]\n' "$target" > "$candidate/CHANGELOG.md"
cat > "$candidate/SECURITY.md" <<MARKDOWN
## Current Support State

Release artifact target: \`$target\` (Release Candidate).
No Stable release or Stable support line exists.

## Reporting a Vulnerability

Report suspected vulnerabilities privately.
MARKDOWN

git -C "$candidate" add -- composer.json src/Fixture.php "$verifier" LICENSE llms.txt \
    RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md examples/basic_usage.php \
    README.md CHANGELOG.md SECURITY.md scripts/ci/check-release-artifact-presentation.php
git -C "$candidate" commit -qm 'Unpublished RC fixture'
candidate_sha="$(git -C "$candidate" rev-parse HEAD)"
candidate_check=(bash "$candidate/$verifier" "$target")
"${candidate_check[@]}" "$candidate_sha"
expect_rejection 'Usage:' "${candidate_check[@]}" HEAD

# The verifier and the presentation checker must be the candidate's own. A checkout whose checker
# accepts everything must not qualify an invalid candidate, or even a valid one.
git -C "$candidate" checkout -q "$candidate_sha" -- README.md
printf '\nInstall the previous candidate with `composer require maatify/php-return-target:9.8.7-rc.0@RC`.\n' \
    >> "$candidate/README.md"
git -C "$candidate" commit -qm 'Candidate with a competing install command' -- README.md
competing_sha="$(git -C "$candidate" rev-parse HEAD)"
expect_rejection 'README does not declare' "${candidate_check[@]}" "$competing_sha"
cp "$candidate/scripts/ci/check-release-artifact-presentation.php" "$scratch/checker.php"
printf '<?php exit(0);\n' > "$candidate/scripts/ci/check-release-artifact-presentation.php"
expect_rejection 'check-release-artifact-presentation.php in this checkout differs from candidate' \
    "${candidate_check[@]}" "$competing_sha"
expect_rejection 'check-release-artifact-presentation.php in this checkout differs from candidate' \
    "${candidate_check[@]}" "$candidate_sha"
cp "$scratch/checker.php" "$candidate/scripts/ci/check-release-artifact-presentation.php"
printf '\n# A different local verifier\n' >> "$candidate/$verifier"
expect_rejection 'verify-release-artifact.sh in this checkout differs from candidate' \
    "${candidate_check[@]}" "$candidate_sha"
git -C "$candidate" checkout -q -- "$verifier"
# A byte-identical copy of the verifier elsewhere in the checkout, next to a permissive checker, would
# pass the byte checks while running the other checker, so it must be refused as well.
mkdir -p "$candidate/tools"
cp "$candidate/$verifier" "$candidate/tools/verify-release-artifact.sh"
printf '<?php exit(0);\n' > "$candidate/tools/check-release-artifact-presentation.php"
expect_rejection 'from the candidate checkout itself, not a copy elsewhere' \
    bash "$candidate/tools/verify-release-artifact.sh" "$target" "$competing_sha"
rm "$candidate/tools/verify-release-artifact.sh"
ln -s "../$verifier" "$candidate/tools/verify-release-artifact.sh"
expect_rejection 'from the candidate checkout itself, not a copy elsewhere' \
    bash "$candidate/tools/verify-release-artifact.sh" "$target" "$competing_sha"
rm -r "$candidate/tools"
"${candidate_check[@]}" "$candidate_sha" > /dev/null 2>&1
printf 'Accepted again with the candidate'"'"'s own verifier and checker\n'

# Global Git configuration must not shape the qualified archives: an export-ignore rule reached
# through core.attributesFile would otherwise drop README.md from the Git archive.
printf 'README.md export-ignore\n' > "$scratch/local-attributes"
printf '[core]\n\tattributesFile = %s\n' "$scratch/local-attributes" > "$scratch/global-gitconfig"
global_output="$(GIT_CONFIG_GLOBAL="$scratch/global-gitconfig" "${candidate_check[@]}" "$candidate_sha" 2>&1)" || {
    printf 'Expected acceptance despite a global attributes rule:\n%s\n' "$global_output" >&2
    exit 1
}
printf 'Accepted despite a global attributes rule\n'

# The same rule reached through the default user attributes file, through configuration passed in
# the environment, or an inherited repository context must not shape the archives either.
mkdir -p "$scratch/xdg/git" "$scratch/other-repo" "$scratch/home-with-attributes/.config/git"
printf 'README.md export-ignore\n' > "$scratch/home-with-attributes/.config/git/attributes"
printf 'README.md export-ignore\n' > "$scratch/xdg/git/attributes"
git init -q "$scratch/other-repo"
expect_acceptance_with() {
    local description=$1 output
    shift
    output="$(env "$@" "${candidate_check[@]}" "$candidate_sha" 2>&1)" || {
        printf 'Expected acceptance despite %s:\n%s\n' "$description" "$output" >&2
        exit 1
    }
    printf 'Accepted despite %s\n' "$description"
}
expect_acceptance_with 'a user attributes file under XDG_CONFIG_HOME' XDG_CONFIG_HOME="$scratch/xdg"
expect_acceptance_with 'a user attributes file under HOME' -u XDG_CONFIG_HOME HOME="$scratch/home-with-attributes" \
    COMPOSER_HOME="$COMPOSER_HOME"
expect_acceptance_with 'configuration passed in GIT_CONFIG_PARAMETERS' \
    GIT_CONFIG_PARAMETERS="'core.attributesfile'='$scratch/local-attributes'"
expect_acceptance_with 'configuration passed in GIT_CONFIG_COUNT' \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.attributesFile GIT_CONFIG_VALUE_0="$scratch/local-attributes"
expect_acceptance_with 'an inherited repository context' \
    GIT_DIR="$scratch/other-repo/.git" GIT_WORK_TREE="$scratch/other-repo"
# GNU tar, as on the CI runners, applies TAR_OPTIONS to every extraction; bsdtar ignores it.
expect_acceptance_with 'TAR_OPTIONS that exclude README.md' TAR_OPTIONS=--exclude=README.md
# Git refuses a checkout owned by another user, and the verifier says why.
ownership_output="$(GIT_TEST_ASSUME_DIFFERENT_OWNER=1 "${candidate_check[@]}" "$candidate_sha" 2>&1)" && {
    printf 'Expected rejection for a checkout owned by another user:\n%s\n' "$ownership_output" >&2
    exit 1
}
[[ "$ownership_output" == *'must run from a Git checkout owned by the current user'* ]] || {
    printf 'Unexpected rejection for a checkout owned by another user:\n%s\n' "$ownership_output" >&2
    exit 1
}
printf 'Rejected: checkout owned by another user\n'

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

# Rewrite one document with a Perl substitution, which behaves the same with GNU and BSD tools.
expect_rejected_rewrite() {
    local file=$1 description=$2 expected=$3 expression=$4
    git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
    perl -0pi -e "$expression" "$candidate/$file"
    if git -C "$candidate" diff --quiet -- "$file"; then
        printf 'Rewrite did not change %s for %s\n' "$file" "$description" >&2
        exit 1
    fi
    git -C "$candidate" commit -qm "$description" -- README.md CHANGELOG.md SECURITY.md
    expect_rejection_in_each_archive "$expected" "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
}

expect_accepted_presentation() {
    local file=$1 description=$2 output
    git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
    cat >> "$candidate/$file"
    git -C "$candidate" commit -qm "$description" -- README.md CHANGELOG.md SECURITY.md
    output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" 2>&1)"
    for format in git composer; do
        [[ "$output" == *"[release-artifact] $format archive passed structural checks"* ]] || {
            printf 'Expected %s archive acceptance for %s:\n%s\n' "$format" "$description" "$output" >&2
            exit 1
        }
    done
    printf 'Accepted in both archives: %s\n' "$description"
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

# Contract cases assert the rule that rejected them, not only the document.
readme_reason='README does not declare the exact unpublished RC and its install target: '
readme_text="${readme_reason}text outside the install block names Composer and the package"
readme_install_once="${readme_reason}the install command line must appear exactly once"
readme_install_block="${readme_reason}the install command must be the only line of a \`\`\`shell block"
security_reason='SECURITY does not declare the exact RC and absence of Stable support: '
security_stable='SECURITY contradicts its RC support state: line'

expect_rejected_presentation SECURITY.md 'Current support limited by a later release' "$security_stable" <<'MARKDOWN'

Stable support is available until the next release.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Stable support tied to an RC publication' "$security_stable" <<'MARKDOWN'

Stable support is available after publication of the Release Candidate.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Unapproved Stable heading' "$security_stable" <<'MARKDOWN'

## Stable Support
MARKDOWN

expect_rejected_presentation SECURITY.md 'Stable statement inside a code block' "$security_stable" <<'MARKDOWN'

```text
Stable support is available.
```
MARKDOWN

expect_rejected_presentation SECURITY.md 'Repeated Stable absence line' \
    "${security_reason}the Stable absence line must appear exactly once" <<'MARKDOWN'

No Stable release or Stable support line exists.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Repeated SECURITY target marker' \
    "${security_reason}the target marker line must appear exactly once" <<'MARKDOWN'

Release artifact target: `9.8.7-rc.1` (Release Candidate).
MARKDOWN

expect_rejected_rewrite SECURITY.md 'Stable absence line joined to other text' 'SECURITY does not declare' \
    's/^No Stable release or Stable support line exists\.$/$& Support is limited./m'

expect_rejected_presentation README.md 'Conflicting install after prose naming Composer' "$readme_text" <<'MARKDOWN'

Use Composer to run composer require maatify/php-return-target:9.8.7-rc.2@RC
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install in an inline span across lines' "$readme_text" <<'MARKDOWN'

Run `composer require
maatify/php-return-target:9.8.7-rc.2@RC` now.
MARKDOWN

expect_rejected_presentation README.md 'Composer and the package across wrapped prose' "$readme_text" <<'MARKDOWN'

Composer resolves this package as
maatify/php-return-target when installed.
MARKDOWN

expect_rejected_presentation README.md 'Conflicting install with different letter case' "$readme_text" <<'MARKDOWN'

`COMPOSER REQUIRE MAATIFY/PHP-RETURN-TARGET:9.8.7-rc.2@RC`
MARKDOWN

expect_rejected_presentation README.md 'Duplicated install block' "$readme_install_once" <<'MARKDOWN'

```shell
composer require maatify/php-return-target:9.8.7-rc.1@RC
```
MARKDOWN

expect_rejected_rewrite README.md 'Wrong target beside the correct install line' "$readme_install_block" \
    's/^composer require maatify\/php-return-target:9\.8\.7-rc\.1\@RC$/$&\ncomposer require maatify\/php-return-target:9.8.7-rc.2\@RC/m'

expect_rejected_rewrite README.md 'Install block with another fence label' "$readme_install_block" 's/^```shell$/```sh/m'

expect_rejected_rewrite README.md 'Install line with trailing text' 'README does not declare' \
    's/^composer require maatify\/php-return-target:9\.8\.7-rc\.1\@RC$/$& --no-update/m'

expect_rejected_presentation README.md 'Repeated README target marker' \
    "${readme_reason}the target marker line must appear exactly once" <<'MARKDOWN'

**Release artifact target — `9.8.7-rc.1` (Release Candidate)**
MARKDOWN

expect_rejected_presentation README.md 'Repeated unpublished statement' \
    "${readme_reason}the unpublished statement must appear exactly once" <<'MARKDOWN'

At qualification, `9.8.7-rc.1` is unpublished.
MARKDOWN

expect_rejected_rewrite README.md 'Missing unpublished statement' 'README does not declare' \
    's/At qualification, `9\.8\.7-rc\.1` is unpublished\. //'

expect_rejected_presentation README.md 'Install named with Composer at a sentence end' "$readme_text" <<'MARKDOWN'

Install maatify/php-return-target with Composer.
MARKDOWN

expect_accepted_presentation README.md 'Neutral HTML layout and HTML-like text inside a code block' <<'MARKDOWN'

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://example.invalid/logo-dark.svg">
  <img alt="Logo" src="https://example.invalid/logo.svg">
</picture>
</div>

Engineered by the maintainers<br>

```text
<!-- <details hidden> is plain text inside a code block -->
```
MARKDOWN

# Rendering specimens (F28-10). Each one keeps the required lines byte for byte, so it passes the
# structural checks by design. The rendered review in docs/guides/RELEASE_ARTIFACT_VERIFICATION.md
# decides whether the lines are visible. Set RAV_RENDERING_SPECIMENS to a directory to export the
# specimens for that review: it must qualify accept-* and reject reject-*.
rendering_dir="${RAV_RENDERING_SPECIMENS:-}"
if [[ -n "$rendering_dir" ]]; then
    mkdir -p "$rendering_dir"
    rendering_dir="$(cd "$rendering_dir" && pwd -P)"
fi

expect_structural_pass_for_rendered_review() {
    local slug=$1 file=$2 expression=$3 output
    git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
    perl -0pi -e "$expression" "$candidate/$file"
    if [[ "$slug" != accept-baseline ]] && git -C "$candidate" diff --quiet -- "$file"; then
        printf 'Rewrite did not change %s for %s\n' "$file" "$slug" >&2
        exit 1
    fi
    git -C "$candidate" commit -q --allow-empty -m "Rendering specimen $slug" -- README.md CHANGELOG.md SECURITY.md
    output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" 2>&1)"
    for format in git composer; do
        [[ "$output" == *"[release-artifact] $format archive passed structural checks"* ]] || {
            printf 'Expected %s archive structural pass for %s:\n%s\n' "$format" "$slug" "$output" >&2
            exit 1
        }
    done
    if [[ -n "$rendering_dir" ]]; then
        cp "$candidate/README.md" "$rendering_dir/$slug.README.md"
        cp "$candidate/SECURITY.md" "$rendering_dir/$slug.SECURITY.md"
    fi
    printf 'Structural pass for rendered review: %s\n' "$slug"
}

install_block='^(```shell\n.*?\n```)$'
expect_structural_pass_for_rendered_review accept-baseline README.md ''
expect_structural_pass_for_rendered_review accept-install-in-div-with-blank-lines README.md \
    "s/$install_block/<div align=\"center\">\n\n\$1\n\n<\/div>/ms"
expect_structural_pass_for_rendered_review reject-install-in-html-comment README.md \
    "s/$install_block/<!--\n\$1\n-->/ms"
expect_structural_pass_for_rendered_review reject-install-in-longer-outer-fence README.md \
    "s/$install_block/\`\`\`\`markdown\n\$1\n\`\`\`\`/ms"
expect_structural_pass_for_rendered_review reject-install-in-outer-fence README.md \
    "s/$install_block/\`\`\`text\n\$1\n\`\`\`/ms"
expect_structural_pass_for_rendered_review reject-install-in-outer-tilde-fence README.md \
    "s/$install_block/~~~text\n\$1\n~~~/ms"
expect_structural_pass_for_rendered_review reject-install-in-details README.md \
    "s/$install_block/<details>\n\n\$1\n\n<\/details>/ms"
expect_structural_pass_for_rendered_review reject-install-in-hidden-div README.md \
    "s/$install_block/<div align=\"center\" hidden>\n\n\$1\n\n<\/div>/ms"
expect_structural_pass_for_rendered_review reject-install-in-display-none-div README.md \
    "s/$install_block/<div style=\"display:none\">\n\n\$1\n\n<\/div>/ms"
expect_structural_pass_for_rendered_review reject-install-after-split-tag README.md \
    "s/$install_block/<div\nhidden>\n\n\$1\n\n<\/div>/ms"
expect_structural_pass_for_rendered_review reject-install-in-div-without-blank-lines README.md \
    "s/$install_block/<div align=\"center\">\n\$1\n<\/div>/ms"
expect_structural_pass_for_rendered_review reject-readme-markers-in-html-comment README.md \
    's/^(\*\*Release artifact target.*?is unpublished\.)/<!--\n$1\n-->/ms'
expect_structural_pass_for_rendered_review reject-readme-marker-in-code-block README.md \
    's/^(\*\*Release artifact target.*)$/```text\n$1\n```/m'
expect_structural_pass_for_rendered_review reject-unpublished-statement-in-code-block README.md \
    's/^(At qualification.*)$/```text\n$1\n```/m'
expect_structural_pass_for_rendered_review reject-security-markers-in-html-comment SECURITY.md \
    's/^(Release artifact target:.*\nNo Stable.*)$/<!--\n$1\n-->/m'
expect_structural_pass_for_rendered_review reject-security-markers-in-code-block SECURITY.md \
    's/^(Release artifact target:.*\nNo Stable.*)$/```text\n$1\n```/m'
expect_structural_pass_for_rendered_review reject-stable-absence-line-in-code-block SECURITY.md \
    's/^(No Stable.*)$/```text\n$1\n```/m'

expect_accepted_presentation README.md 'Neutral Composer text and a similarly named package' <<'MARKDOWN'

Run `composer validate` before tagging.

The maatify/php-return-target-examples package is installed with Composer separately.
MARKDOWN

# Acceptance policy changes under the approved presentation contract.
# The first two specimens (F28-08) were already rejected in 37cc8c0, but review expected acceptance;
# the contract now rejects them by design. The other rejected specimens passed the checker in 37cc8c0.
# The Composer manifest link was rejected from 0e871bd to 69aa9c4, while Composer also matched
# composer.json. Composer now matches only the executable or PHAR, so the badge row is accepted.
# The three layout specimens were rejected only in 69aa9c4. Layout alone hides nothing here, and
# the rendered review judges visibility, so they are accepted again.
expect_rejected_presentation README.md 'Policy: printed install command in a code block' "$readme_text" <<'MARKDOWN'

```bash
echo composer require maatify/php-return-target:9.8.7-rc.2@RC
```
MARKDOWN

expect_rejected_presentation README.md 'Policy: prose naming Composer and the package' "$readme_text" <<'MARKDOWN'

Composer isn't needed to install maatify/php-return-target manually.
MARKDOWN

expect_rejected_presentation README.md 'Policy: exact target outside the install block' "$readme_text" <<'MARKDOWN'

An equivalent command is `composer --no-plugins require "maatify/php-return-target:9.8.7-rc.1@RC"`.
MARKDOWN

expect_rejected_presentation README.md 'Policy: exact target through the require alias' "$readme_text" <<'MARKDOWN'

The alias form `composer r maatify/php-return-target:9.8.7-rc.1@RC` installs the same target.
MARKDOWN

expect_rejected_presentation README.md 'Policy: package named in a non-install Composer command' "$readme_text" <<'MARKDOWN'

```bash
composer require --working-dir="maatify/php-return-target" psr/clock:1.0.0
```
MARKDOWN

expect_accepted_presentation README.md 'Policy: tilde code block' <<'MARKDOWN'

~~~
composer validate
~~~
MARKDOWN

expect_accepted_presentation README.md 'Policy: indented code fence' <<'MARKDOWN'

   ```text
   example
   ```
MARKDOWN

expect_accepted_presentation README.md 'Policy: code fence left open at the end' <<'MARKDOWN'

```text
unfinished example
MARKDOWN

expect_accepted_presentation README.md 'Policy: Composer manifest link beside a package link' <<'MARKDOWN'

[![PHP](https://img.shields.io/badge/PHP-8.4-8892BF)](composer.json)
[![Packagist](https://img.shields.io/badge/Packagist-blue)](https://packagist.org/packages/maatify/php-return-target)
MARKDOWN

expect_rejected_rewrite README.md 'Policy: install block labelled bash' "$readme_install_block" 's/^```shell$/```bash/m'

expect_rejected_presentation SECURITY.md 'Policy: conditional Stable wording' "$security_stable" <<'MARKDOWN'

Stable support is available only after publication of a Stable release.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Policy: negated Stable wording from the RC.3 policy' "$security_stable" <<'MARKDOWN'

The published RC does not establish a supported Stable release line.
MARKDOWN

expect_rejected_presentation SECURITY.md 'Policy: Stable used in another sense' "$security_stable" <<'MARKDOWN'

Reports receive no stable response-time commitment.
MARKDOWN
