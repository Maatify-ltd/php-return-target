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
# Inherited Composer settings must not shape the archives: the verifier isolates its own Composer
# environment, and this test deliberately poisons the inherited one instead of cleaning it.
export COMPOSER="$scratch/no-such-composer.json" COMPOSER_VENDOR_DIR="$scratch/no-such-vendor"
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
# The changelog parser is a development tool bound to the candidate: its manifest declares the tools
# exactly as this repository does, and the checkout holds a complete installation of them copied from
# this repository's own (offline: no network is used by any check below).
repo_root="$(cd "$script_dir/../.." && pwd -P)"
[[ -f "$repo_root/vendor/autoload.php" ]] || {
    echo 'Run composer install first: the release verification fixtures need the development tools.' >&2
    exit 1
}
fixture_manifest() {
    php -r '$dev = json_decode(file_get_contents($argv[1]), true)["require-dev"];
        $keep = array_intersect_key($dev, array_flip(array_slice($argv, 3)));
        echo json_encode(["name" => $argv[2], "type" => "library", "require-dev" => $keep], JSON_UNESCAPED_SLASHES), "\n";' \
        "$repo_root/composer.json" maatify/php-return-target "$@"
}
fixture_manifest composer/semver league/commonmark > "$candidate/composer.json"
cp -R "$repo_root/vendor" "$candidate/vendor"
printf '/vendor/\n' >> "$candidate/.git/info/exclude"
printf '<?php\n' > "$candidate/src/Fixture.php"
cp "$script_dir/verify-release-artifact.sh" "$candidate/$verifier"
cp "$script_dir/check-release-artifact-presentation.php" "$script_dir/release-evidence.php" "$candidate/scripts/ci/"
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
    README.md CHANGELOG.md SECURITY.md scripts/ci/check-release-artifact-presentation.php scripts/ci/release-evidence.php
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
# Competing wording is a meaning question for the Lead's review, so the mechanical checks accept it.
"${candidate_check[@]}" "$competing_sha" > /dev/null 2>&1
printf 'Accepted mechanically: competing install wording is left to the Lead review\n'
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
# A saved copy beside the canonical verifier, with different bytes, is the file Bash actually runs: the
# canonical file is unchanged and passes its own check, so the running file must be checked as well.
cp "$candidate/$verifier" "$candidate/scripts/ci/verify-saved-copy.sh"
printf '\n# A saved copy with other bytes\n' >> "$candidate/scripts/ci/verify-saved-copy.sh"
expect_rejection 'verify-release-artifact.sh in this checkout differs from candidate' \
    bash "$candidate/scripts/ci/verify-saved-copy.sh" "$target" "$candidate_sha"
rm "$candidate/scripts/ci/verify-saved-copy.sh"
printf 'Rejected: a saved copy of the verifier with other bytes beside the canonical file\n'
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

expect_rejected_presentation CHANGELOG.md 'Duplicated dated heading' 'CHANGELOG does not contain' <<'MARKDOWN'

## [9.8.7-rc.1] - 2026-01-01
MARKDOWN

git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
printf 'Release artifact target: `%s` (Release Candidate).\nStable support is now available.\n' \
    "$target" > "$candidate/SECURITY.md"
git -C "$candidate" commit -qm 'Premature support claim without valid markers' -- README.md CHANGELOG.md SECURITY.md
expect_rejection_in_each_archive 'SECURITY does not declare' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"

# Contract cases assert the rule that rejected them, not only the document.
readme_reason='README does not declare the exact RC target and install command: '
security_reason='SECURITY does not declare the exact RC and absence of Stable support: '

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

expect_rejected_presentation README.md 'Duplicated install block' "${readme_reason}the install command line must appear exactly once" <<'MARKDOWN'

```shell
composer require maatify/php-return-target:9.8.7-rc.1@RC
```
MARKDOWN

expect_rejected_rewrite README.md 'Install line with trailing text' 'README does not declare' \
    's/^composer require maatify\/php-return-target:9\.8\.7-rc\.1\@RC$/$& --no-update/m'

expect_rejected_presentation README.md 'Repeated README target marker' \
    "${readme_reason}the target marker line must appear exactly once" <<'MARKDOWN'

**Release artifact target — `9.8.7-rc.1` (Release Candidate)**
MARKDOWN

# The unpublished statement is a B-only claim (RP-NO-FALSE-PUB, RP-TIME-SCOPE): the Lead reviews its
# truth and scope, and the mechanical checks neither require nor forbid its wording.
expect_accepted_presentation README.md 'Repeated unpublished statement is left to the Lead' <<'MARKDOWN'

At qualification, `9.8.7-rc.1` is unpublished.
MARKDOWN

expect_accepted_rewrite() {
    local file=$1 description=$2 expression=$3 output format
    git -C "$candidate" checkout "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
    perl -0pi -e "$expression" "$candidate/$file"
    if git -C "$candidate" diff --quiet -- "$file"; then
        printf 'Rewrite did not change %s for %s\n' "$file" "$description" >&2
        exit 1
    fi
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
expect_accepted_rewrite README.md 'Absent unpublished wording is left to the Lead' \
    's/At qualification, `9\.8\.7-rc\.1` is unpublished\. //'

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

# The mechanical checks establish exact marker lines only. Wording, competing instructions, and
# support claims are meaning questions for the Lead's review (the B components), so these pass.
expect_accepted_presentation README.md 'Competing install wording is left to the Lead' <<'MARKDOWN'

Alternatively, run `composer require maatify/php-return-target:9.8.7-rc.2@RC`.
MARKDOWN

expect_accepted_presentation README.md 'Prose naming Composer and the package' <<'MARKDOWN'

Composer isn't needed to install maatify/php-return-target manually.
MARKDOWN

expect_accepted_presentation SECURITY.md 'Stable wording in another sense is left to the Lead' <<'MARKDOWN'

Reports receive no stable response-time commitment.
MARKDOWN

expect_accepted_presentation SECURITY.md 'A support claim is left to the Lead' <<'MARKDOWN'

Stable support is now available.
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


# The parser is bound to the candidate: its exact manifest must declare it, the checkout must hold a
# matching installation, and nothing may fall back to another vendor directory.
git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md composer.json src llms.txt
declared_manifest="$(cat "$candidate/composer.json")"
printf '{"name":"maatify/php-return-target","type":"library"}\n' > "$candidate/composer.json"
git -C "$candidate" commit -qm 'Candidate that does not declare the parser' -- composer.json
expect_rejection 'does not declare league/commonmark' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
printf '%s\n' "$declared_manifest" | sed 's/"league\/commonmark":"[^"]*"/"league\/commonmark":"^3.0"/' > "$candidate/composer.json"
git -C "$candidate" commit -qm 'Candidate declaring another parser major' -- composer.json
expect_rejection 'does not satisfy' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
git -C "$candidate" checkout -q "$candidate_sha" -- composer.json
git -C "$candidate" commit -qm 'Candidate declaring the parser again' -- composer.json
mv "$candidate/vendor" "$scratch/vendor-away"
expect_rejection 'no installed development dependencies' "${candidate_check[@]}" "$candidate_sha"
mv "$scratch/vendor-away" "$candidate/vendor"
printf 'Rejected: a candidate without the declared parser, with another major, or without an installation\n'

# Retained evidence: the identity of the candidate, the hashes of both archives, and the hash of
# every file of each archive, written only when every mechanical check passed.
evidence="$scratch/evidence"
output="$("${candidate_check[@]}" "$candidate_sha" "$evidence" 2>&1)"
for coverage in 'RP-MANIFEST A=PASS (A-only' 'RP-FILES A=PASS (A-only' 'RP-DIST A=PASS (A-only' 'RP-CL-STRUCT A=PASS (A-only' \
    'RP-ID-TARGET A=PASS B=LEAD-REVIEW-REQUIRED' 'RP-INSTALL A=PASS B=LEAD-REVIEW-REQUIRED' \
    'RP-SEC-LIFECYCLE A=PASS B=LEAD-REVIEW-REQUIRED' 'RP-NO-FALSE-PUB B=LEAD-REVIEW-REQUIRED (no mechanical verdict)' \
    'RP-TIME-SCOPE B=LEAD-REVIEW-REQUIRED (no mechanical verdict)' 'RP-CL-SEMANTIC B=LEAD-REVIEW-REQUIRED (no mechanical verdict)' \
    'is not PASS until the Lead records the semantic review'; do
    [[ "$output" == *"$coverage"* ]] || { printf 'Missing coverage line %s:\n%s\n' "$coverage" "$output" >&2; exit 1; }
done
printf 'Checked: every release presentation obligation is reported with its proof components\n'
grep -qx 'release-artifact-evidence: 1' "$evidence"
grep -qx "target: $target" "$evidence"
grep -qx "sha: $candidate_sha" "$evidence"
grep -Eq '^git-archive-sha256: [0-9a-f]{64}$' "$evidence"
grep -Eq '^composer-archive-sha256: [0-9a-f]{64}$' "$evidence"
for section in '\[git-archive-files\]' '\[composer-archive-files\]'; do
    grep -q "^$section\$" "$evidence"
done
for file in composer.json README.md CHANGELOG.md SECURITY.md LICENSE llms.txt RETURN_TARGET_PACKAGE_REFERENCE.md \
    docs/guides/USAGE_GUIDE.md examples/basic_usage.php src/Fixture.php; do
    [[ "$(grep -c -E "^[0-9a-f]{64}  $file\$" "$evidence")" -eq 2 ]] || {
        printf 'The evidence does not retain a hash of %s for both archives\n' "$file" >&2
        exit 1
    }
done
expected_readme_hash="$(git -C "$candidate" show "$candidate_sha:README.md" | php -r 'echo hash("sha256", stream_get_contents(STDIN));')"
[[ "$(grep -c "^$expected_readme_hash  README.md\$" "$evidence")" -eq 2 ]] \
    || { printf 'The evidence hash of README.md is not the hash of the candidate file\n' >&2; exit 1; }
printf 'Checked: the evidence retains the identity and the file hashes of both archives\n'

# A verification that fails writes no evidence.
rm -f "$scratch/rejected-evidence"
expect_rejection 'Usage:' bash "$candidate/$verifier" 'not-a-version' "$candidate_sha" "$scratch/rejected-evidence"
git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
printf '\n**Release artifact target — `%s` (Release Candidate)**\n' "$target" >> "$candidate/README.md"
git -C "$candidate" commit -qm 'Rejected candidate for the evidence check' -- README.md
rejected_sha="$(git -C "$candidate" rev-parse HEAD)"
if "${candidate_check[@]}" "$rejected_sha" "$scratch/rejected-evidence" >/dev/null 2>&1; then
    printf 'Expected rejection of the candidate with a repeated marker\n' >&2
    exit 1
fi
[[ ! -e "$scratch/rejected-evidence" ]] || { printf 'A rejected verification wrote evidence\n' >&2; exit 1; }
printf 'Checked: a rejected verification retains no evidence\n'

# CHANGELOG structure is read from real headings (RP-CL-STRUCT), not from every matching line: a
# fenced example must neither fail a correct changelog nor stand in for a missing real section.
git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
printf '\nExample entry format:\n\n```markdown\n## [9.8.7-rc.1] - 2026-01-01\n## [Unreleased]\n```\n' >> "$candidate/CHANGELOG.md"
git -C "$candidate" commit -qm 'Changelog with a fenced heading example' -- README.md CHANGELOG.md SECURITY.md
fenced_output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" 2>&1)" || {
    printf 'Expected acceptance of a correct changelog with a fenced heading example:\n%s\n' "$fenced_output" >&2
    exit 1
}
printf 'Accepted in both archives: a fenced heading example in a correct changelog\n'

git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md
printf 'Intro only.\n\n```markdown\n## [Unreleased]\n\n## [%s]\n```\n' "$target" > "$candidate/CHANGELOG.md"
git -C "$candidate" commit -qm 'Changelog whose only headings are fenced' -- README.md CHANGELOG.md SECURITY.md
expect_rejection_in_each_archive 'CHANGELOG does not contain' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"

# The manifest identity is the package name with no committed version (RP-MANIFEST).
git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md composer.json
printf '%s\n' '{"name":"maatify/php-return-target","type":"library","version":"9.8.7"}' > "$candidate/composer.json"
git -C "$candidate" commit -qm 'Manifest with a committed version' -- README.md CHANGELOG.md SECURITY.md composer.json
expect_rejection 'wrong package name or a committed version' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
git -C "$candidate" checkout -q "$candidate_sha" -- composer.json

# A symbolic link never stands in for a required or runtime file, even when it points at the same
# bytes: file type and bytes must both correspond to the candidate.
git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md composer.json src/Fixture.php
git -C "$candidate" rm -q --cached -- src/Fixture.php
cp "$candidate/src/Fixture.php" "$candidate/src/Fixture.target"
rm "$candidate/src/Fixture.php"
ln -s Fixture.target "$candidate/src/Fixture.php"
git -C "$candidate" add -- src/Fixture.php src/Fixture.target
git -C "$candidate" commit -qm 'Runtime file stored as a symbolic link' -- README.md CHANGELOG.md SECURITY.md composer.json src/Fixture.php src/Fixture.target
symlink_runtime_output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" 2>&1)" && {
    printf 'Expected rejection of a runtime symbolic link:\n%s\n' "$symlink_runtime_output" >&2
    exit 1
}
[[ "$symlink_runtime_output" == *'archive runtime tree differs from candidate'* ]] || {
    printf 'Unexpected rejection of a runtime symbolic link:\n%s\n' "$symlink_runtime_output" >&2
    exit 1
}
printf 'Rejected: a runtime file stored as a symbolic link\n'
git -C "$candidate" rm -q --cached -- src/Fixture.php src/Fixture.target
rm -f "$candidate/src/Fixture.php" "$candidate/src/Fixture.target"
git -C "$candidate" checkout -q "$candidate_sha" -- src/Fixture.php

git -C "$candidate" rm -q --cached -- llms.txt
rm "$candidate/llms.txt"
ln -s LICENSE "$candidate/llms.txt"
git -C "$candidate" add -- llms.txt
git -C "$candidate" commit -qm 'Required file stored as a symbolic link' -- README.md CHANGELOG.md SECURITY.md composer.json src llms.txt
symlink_required_output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" 2>&1)" && {
    printf 'Expected rejection of a required symbolic link:\n%s\n' "$symlink_required_output" >&2
    exit 1
}
[[ "$symlink_required_output" == *'archive is missing the regular file llms.txt'* ]] || {
    printf 'Unexpected rejection of a required symbolic link:\n%s\n' "$symlink_required_output" >&2
    exit 1
}
printf 'Rejected: a required file stored as a symbolic link\n'
git -C "$candidate" rm -q --cached -- llms.txt
rm -f "$candidate/llms.txt"
git -C "$candidate" checkout -q "$candidate_sha" -- llms.txt

# Evidence is never overwritten, and an existing file is refused before any work starts.
existing="$scratch/existing-evidence"
printf 'previous result\n' > "$existing"
expect_rejection 'already exists' "${candidate_check[@]}" "$candidate_sha" "$existing"
[[ "$(cat "$existing")" == 'previous result' ]] || { printf 'An existing evidence file was changed\n' >&2; exit 1; }
printf 'Checked: an existing evidence file is refused and left unchanged\n'

# A file that appears at the destination while the verification runs is never overwritten, and its
# creation is not reported as written evidence: the destination is created exclusively.
race_bin="$scratch/race-bin"
mkdir -p "$race_bin"
real_php="$(command -v php)"
cat > "$race_bin/php" <<RACE
#!/usr/bin/env bash
if [[ "\${2:-}" == validate && ! -e "$scratch/raced-evidence" ]]; then
    printf 'created by another process\\n' > "$scratch/raced-evidence"
fi
exec "$real_php" "\$@"
RACE
chmod +x "$race_bin/php"
raced_output="$(PATH="$race_bin:$PATH" "${candidate_check[@]}" "$candidate_sha" "$scratch/raced-evidence" 2>&1)" \
    && { printf 'Expected a refusal when the destination appears during the run:\n%s\n' "$raced_output" >&2; exit 1; }
[[ "$raced_output" == *'could not be created without overwriting'* && "$raced_output" != *'evidence file written'* ]] \
    || { printf 'Unexpected result for the destination that appeared:\n%s\n' "$raced_output" >&2; exit 1; }
[[ "$(cat "$scratch/raced-evidence")" == 'created by another process' ]] \
    || { printf 'A file that appeared during the run was overwritten\n' >&2; exit 1; }
printf 'Checked: a destination that appears during the run is not overwritten and not reported as written\n'

# A directory that appears at the destination during the run is not a place to put the file: nothing
# is written inside it, nothing is reported as written, and it is left as it is.
dir_race_bin="$scratch/dir-race-bin"
mkdir -p "$dir_race_bin" "$scratch/dir-race-parent"
cat > "$dir_race_bin/php" <<DIRRACE
#!/usr/bin/env bash
if [[ "\${2:-}" == validate && ! -e "$scratch/dir-race-parent/evidence" ]]; then
    mkdir "$scratch/dir-race-parent/evidence"
fi
exec "$real_php" "\$@"
DIRRACE
chmod +x "$dir_race_bin/php"
dir_output="$(PATH="$dir_race_bin:$PATH" "${candidate_check[@]}" "$candidate_sha" "$scratch/dir-race-parent/evidence" 2>&1)" \
    && { printf 'Expected a refusal when a directory appears at the destination:\n%s\n' "$dir_output" >&2; exit 1; }
[[ "$dir_output" == *'could not be created without overwriting'* && "$dir_output" != *'evidence file written'* ]] \
    || { printf 'Unexpected result for a directory at the destination:\n%s\n' "$dir_output" >&2; exit 1; }
[[ -d "$scratch/dir-race-parent/evidence" && -z "$(ls -A "$scratch/dir-race-parent/evidence")" \
    && "$(ls -A "$scratch/dir-race-parent")" == evidence ]] \
    || { printf 'A directory at the destination was written into or left staging files\n' >&2; exit 1; }
printf 'Checked: a directory that appears at the destination is not written into and not reported as written\n'

# A write that fails part-way must not leave a short file at the destination or claim success. The
# stand-in cat writes part of the evidence and fails; the destination must not exist afterwards, no
# staging file may remain beside it, and a file that already exists there stays untouched.
fail_bin="$scratch/fail-bin"
mkdir -p "$fail_bin"
real_cat="$(command -v cat)"
cat > "$fail_bin/cat" <<FAILCAT
#!/usr/bin/env bash
if [[ \$# == 1 && "\$(basename "\$1")" == evidence ]]; then
    head -c 10 "\$1"
    exit 1
fi
exec "$real_cat" "\$@"
FAILCAT
chmod +x "$fail_bin/cat"
partial_dir="$scratch/partial-dir"
mkdir -p "$partial_dir"
partial_output="$(PATH="$fail_bin:$PATH" "${candidate_check[@]}" "$candidate_sha" "$partial_dir/evidence" 2>&1)" \
    && { printf 'Expected a failure when the evidence write fails:\n%s\n' "$partial_output" >&2; exit 1; }
[[ "$partial_output" == *'could not be written completely'* && "$partial_output" != *'evidence file written'* ]] \
    || { printf 'Unexpected result for a failed write:\n%s\n' "$partial_output" >&2; exit 1; }
[[ -z "$(ls -A "$partial_dir")" ]] || { printf 'A failed write left files behind: %s\n' "$(ls -A "$partial_dir")" >&2; exit 1; }
printf 'Checked: a failed evidence write leaves neither a short destination nor a staging file\n'
# The published file is exactly the verified evidence, and no staging file remains.
published_dir="$scratch/published-dir"
mkdir -p "$published_dir"
"${candidate_check[@]}" "$candidate_sha" "$published_dir/evidence" > /dev/null
[[ "$(ls -A "$published_dir")" == evidence ]] || { printf 'Unexpected files after publication: %s\n' "$(ls -A "$published_dir")" >&2; exit 1; }
printf 'Checked: the evidence is published as one complete file with no staging leftovers\n'

# The retained evidence is complete: the mechanical results and well-formed, consistent hashes.
fresh="$scratch/fresh-evidence"
"${candidate_check[@]}" "$candidate_sha" "$fresh" > /dev/null
grep -qx '\[mechanical-results\]' "$fresh"
for obligation in RP-MANIFEST RP-FILES RP-DIST RP-CL-STRUCT RP-ID-TARGET RP-INSTALL RP-SEC-LIFECYCLE; do
    grep -qx "$obligation A=PASS" "$fresh" || { printf 'The evidence lacks %s\n' "$obligation" >&2; exit 1; }
done
printf 'Checked: the evidence records the mechanical results\n'

# RP-CL-STRUCT reads real level-2 headings: not text inside an HTML comment, not an extra section
# between Unreleased and the target, and not a duplicated heading with a legal indent. Fenced and
# commented examples never count, and a legal closing sequence does.
changelog_case() {
    local description=$1 verdict=$2 content=$3 output
    git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md composer.json src llms.txt
    printf '%b' "$content" > "$candidate/CHANGELOG.md"
    git -C "$candidate" commit -qm "Changelog case: $description" -- README.md CHANGELOG.md SECURITY.md composer.json src llms.txt
    if [[ "$verdict" == reject ]]; then
        expect_rejection_in_each_archive 'CHANGELOG does not contain' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
    else
        output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" 2>&1)" || {
            printf 'Expected acceptance for the changelog case %s:\n%s\n' "$description" "$output" >&2
            exit 1
        }
        printf 'Accepted in both archives: changelog case %s\n' "$description"
    fi
}
changelog_case 'headings only inside an HTML comment' reject "<!--\n## [Unreleased]\n\n## [$target]\n-->\nIntro.\n"
changelog_case 'an extra section between Unreleased and the target' reject "## [Unreleased]\n\n## Other section\n\n## [$target]\n"
changelog_case 'a duplicated dated target heading with a legal indent' reject "## [Unreleased]\n\n## [$target]\n\n  ## [$target] - 2026-01-01\n"
changelog_case 'a dated target heading instead of the undated one' reject "## [Unreleased]\n\n## [$target] - 2026-01-01\n"
changelog_case 'a setext duplicate of the target' reject "## [Unreleased]\n\n## [$target]\n\n[$target]\n----\n"
changelog_case 'headings only inside a literal pre block' reject "<pre>\n## [Unreleased]\n\n## [$target]\n</pre>\nIntro.\n"
changelog_case 'headings only inside a block-level HTML element' reject "<div>\n## [Unreleased]\n## [$target]\n</div>\n"
changelog_case 'headings swallowed by a details block with no blank line' reject "<details>\n<summary>Notes</summary>\n## [Unreleased]\n## [$target]\n</details>\n"
changelog_case 'real headings after a layout block and a pre example' accept "<div align=\"center\">\n<b>Logo</b>\n</div>\n\n<pre>\n## [9.9.9]\n</pre>\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'Unreleased omitted with the target as the first release section' accept "## [$target]\n\nText.\n\n## [1.0.0-rc.3] - 2026-01-01\n"
changelog_case 'Unreleased omitted and an older section first' reject "## [1.0.0-rc.3] - 2026-01-01\n\n## [$target]\n"
changelog_case 'Unreleased omitted and the target duplicated' reject "## [$target]\n\n## [$target]\n"
changelog_case 'Unreleased omitted and a dated target' reject "## [$target] - 2026-01-01\n"
changelog_case 'Unreleased after the target and an older section' reject "## [$target]\n\n## [Unreleased]\n\n## [1.0.0-rc.3] - 2026-01-01\n"
changelog_case 'Unreleased after the target, older section, last' reject "## [$target]\n\n## [1.0.0-rc.3] - 2026-01-01\n\n## [Unreleased]\n"
changelog_case 'Unreleased repeated after the target' reject "## [Unreleased]\n\n## [$target]\n\n## [Unreleased]\n\n## [1.0.0-rc.3] - 2026-01-01\n"
changelog_case 'Unreleased in its place with an older section after the target' accept "## [Unreleased]\n\n## [$target]\n\n## [1.0.0-rc.3] - 2026-01-01\n"
changelog_case 'a heading then a thematic break leaves the real sections' accept "# Changelog\n---\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'a list then a thematic break leaves the real sections' accept "- item\n---\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'a block quote then a thematic break leaves the real sections' accept "> note\n---\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'an example inside a list item before the real sections' accept "- Example:\n\n  ## [Unreleased]\n\n  ## [$target]\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'a setext level-1 title before the sections' accept "Title\n=====\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'an inline comment after the target heading' accept "## [Unreleased]\n\n## [$target] <!-- note -->\n"
changelog_case 'a line that opens with a comment hides the heading text after it' reject "Intro\n\n<!-- c --> ## [$target]\n"
changelog_case 'a closing comment line hides the heading text after it' reject "Intro\n\n<!--\nx\n--> ## [$target]\n"
changelog_case 'headings only inside a list item' reject "- ## [Unreleased]\n  ## [$target]\n"
changelog_case 'headings only inside a block quote' reject "> ## [Unreleased]\n>\n> ## [$target]\n"
changelog_case 'a raw HTML h2 duplicate of the target is not provable' reject "## [Unreleased]\n\n## [$target]\n\n<h2>[$target]</h2>\n"
changelog_case 'an inline raw HTML h2 is not provable' reject "## [Unreleased]\n\n## [$target]\n\ntext <h2>[$target]</h2>\n"
changelog_case 'a hash glued to the target heading is not the exact target' reject "## [Unreleased]\n\n## [$target]#\n"
changelog_case 'legal closing hashes keep the exact target' accept "## [Unreleased]\n\n## [$target] ##\n"
changelog_case 'a literal fence inside a pre block hides nothing after it' accept "<pre>\n\`\`\`\n</pre>\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'a multi-line setext paragraph is not the target section' reject "## [Unreleased]\n\nIntro line\n[$target]\n---\n"
changelog_case 'a multi-line setext paragraph is not the Unreleased section' reject "Notes\n[Unreleased]\n---\n\n## [$target]\n"
changelog_case 'a single-line setext heading still counts' accept "## [Unreleased]\n\n[$target]\n---\n"
# R9: an h2 that is only mentioned (code span, escaped text, a comment) is not a heading, and one that
# the parser identifies as raw HTML is.
changelog_case 'a code span that mentions an h2 element is not a heading' accept "Use \`<h2>\` for sections.\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'escaped text that mentions an h2 element is not a heading' accept "Write \\\\<h2>x\\\\</h2> literally.\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'a comment that mentions an h2 element is not a heading' accept "<!-- <h2> -->\n\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'real headings after a commented example' accept "<!--\n## [9.9.9]\n-->\n## [Unreleased]\n\n## [$target]\n"
changelog_case 'headings with legal closing hashes' accept "## [Unreleased] ##\n\n## [$target] ##\n"
changelog_case 'a multi-line comment between the two headings' accept "## [Unreleased]\n\n<!--\n## [Other]\n-->\n\n## [$target]\n"

# The evidence must be accepted by the reader that later consumes it, and a path that the line-oriented
# evidence cannot represent is never a mechanical PASS.
git -C "$candidate" checkout -q "$candidate_sha" -- README.md CHANGELOG.md SECURITY.md composer.json src llms.txt
git -C "$candidate" commit -qm 'Restore the baseline' -- README.md CHANGELOG.md SECURITY.md composer.json src llms.txt || true
baseline_evidence="$scratch/baseline-evidence"
"${candidate_check[@]}" "$candidate_sha" "$baseline_evidence" > /dev/null
php "$script_dir/release-evidence.php" validate "$baseline_evidence" maatify/php-return-target "$target" "$candidate_sha" \
    || { printf 'The evidence that the verifier wrote is not accepted by the evidence reader\n' >&2; exit 1; }
printf 'Checked: the evidence that the verifier writes is accepted by the evidence reader\n'

odd_name=$'src/odd\tname.php'
printf '<?php\n' > "$candidate/$odd_name"
git -C "$candidate" add -- "$odd_name"
git -C "$candidate" commit -qm 'Runtime file with a control character in its name' -- "$odd_name"
odd_output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" "$scratch/odd-evidence" 2>&1)" && {
    printf 'Expected rejection of a path with a control character:\n%s\n' "$odd_output" >&2
    exit 1
}
[[ ( "$odd_output" == *'cannot represent'* || "$odd_output" == *'illegal character'* ) && ! -e "$scratch/odd-evidence" ]] || {
    printf 'Unexpected rejection or an evidence file for a path with a control character:\n%s\n' "$odd_output" >&2
    exit 1
}
[[ "$odd_output" != *'A=PASS'* ]] || { printf 'A mechanical PASS was reported for an unrepresentable path\n' >&2; exit 1; }
printf 'Rejected: a path that the evidence cannot represent, with no evidence and no mechanical PASS\n'
git -C "$candidate" rm -q -- "$odd_name"
git -C "$candidate" commit -qm 'Remove the odd file' -- "$odd_name"

# Development-governance assets must not reach either archive. The candidate commits them, first with
# no export rule, then with this repository's own .gitattributes.
git -C "$candidate" checkout -q --detach "$candidate_sha"
mkdir -p "$candidate/.agents/skills/fixture" "$candidate/docs/php-engineering-standards/standards"
printf 'fixture\n' | tee "$candidate/.agents/skills/fixture/SKILL.md" "$candidate/AGENTS.md" \
    "$candidate/docs/php-engineering-standards/STANDARDS_MANIFEST.md" \
    > "$candidate/docs/php-engineering-standards/standards/FIXTURE_STANDARD.md"
git -C "$candidate" add -- .agents AGENTS.md docs/php-engineering-standards
git -C "$candidate" commit -qm 'Governance assets without an export rule'
governance_output="$("${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" "$scratch/governance-evidence" 2>&1)" && {
    printf 'Expected rejection of governance assets in the archive:\n%s\n' "$governance_output" >&2
    exit 1
}
for expected in 'git archive has unexpected files' .agents/skills/fixture/SKILL.md AGENTS.md \
    docs/php-engineering-standards/STANDARDS_MANIFEST.md docs/php-engineering-standards/standards/FIXTURE_STANDARD.md; do
    [[ "$governance_output" == *"$expected"* ]] || { printf 'The rejection misses %s:\n%s\n' "$expected" "$governance_output" >&2; exit 1; }
done
[[ ! -e "$scratch/governance-evidence" ]] || { printf 'Evidence was written for shipped governance assets\n' >&2; exit 1; }
printf 'Rejected: governance assets without an export rule\n'

cp "$repo_root/.gitattributes" "$candidate/.gitattributes"
git -C "$candidate" add -- .gitattributes
git -C "$candidate" commit -qm 'Governance assets with the repository export rules'
"${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)" "$scratch/governance-evidence" > /dev/null
if grep -E '  (\.agents/|AGENTS\.md$|docs/php-engineering-standards/)' "$scratch/governance-evidence" >&2; then
    printf 'The evidence lists governance assets\n' >&2
    exit 1
fi
printf 'Accepted: the repository export rules keep governance assets out of both archives\n'

# A Composer archive rule can bring back a file that the Git archive excludes, so the Composer archive
# must be rejected on its own.
php -r '$manifest = json_decode(file_get_contents($argv[1]), true);
    $manifest["archive"] = ["exclude" => ["!/AGENTS.md"]];
    file_put_contents($argv[1], json_encode($manifest, JSON_UNESCAPED_SLASHES) . "\n");' "$candidate/composer.json"
git -C "$candidate" commit -qm 'Composer archive rule that restores AGENTS.md' -- composer.json
expect_rejection $'composer archive has unexpected files:\nAGENTS.md' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"

# One prohibited-path list serves the verifier, the evidence, and the published check, including
# directories that are empty.
prohibited_root="$scratch/prohibited"
mkdir -p "$prohibited_root/a/.git" "$prohibited_root/b/vendor" "$prohibited_root/c/.env.local" "$prohibited_root/ok/src" \
    "$prohibited_root/e/.agents" "$prohibited_root/f/.claude" "$prohibited_root/docs/php-engineering-standards" "$prohibited_root/ok/docs/guides"
: > "$prohibited_root/d.pem"
: > "$prohibited_root/AGENTS.md"
: > "$prohibited_root/CLAUDE.md"
: > "$prohibited_root/ok/src/file.php"
prohibited_list="$(php "$script_dir/release-evidence.php" prohibited "$prohibited_root")"
for expected in a/.git b/vendor c/.env.local d.pem e/.agents f/.claude docs/php-engineering-standards AGENTS.md CLAUDE.md; do
    grep -qx "$expected" <<< "$prohibited_list" || { printf 'The prohibited list misses %s:\n%s\n' "$expected" "$prohibited_list" >&2; exit 1; }
done
! grep -q '^ok' <<< "$prohibited_list" || { printf 'The prohibited list names an allowed path\n' >&2; exit 1; }
printf 'Checked: the prohibited-path list includes empty directories and excludes allowed paths\n'
