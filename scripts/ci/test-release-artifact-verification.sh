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
touch "$candidate/LICENSE" "$candidate/llms.txt" "$candidate/RETURN_TARGET_PACKAGE_REFERENCE.md" \
    "$candidate/docs/guides/USAGE_GUIDE.md" "$candidate/examples/basic_usage.php"
printf '%s\n' '# PHP Return Target' "**Release artifact target — \`$target\` (Release Candidate)**" \
    "At qualification, \`$target\` is unpublished." "composer require maatify/php-return-target:$target@RC" \
    > "$candidate/README.md"
printf '## [Unreleased]\n\n## [%s]\n' "$target" > "$candidate/CHANGELOG.md"
printf 'Release artifact target: `%s` (Release Candidate).\nNo Stable release or Stable support line exists.\n' \
    "$target" > "$candidate/SECURITY.md"

git -C "$candidate" add -- composer.json src/Fixture.php "$verifier" LICENSE llms.txt \
    RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md examples/basic_usage.php \
    README.md CHANGELOG.md SECURITY.md
git -C "$candidate" commit -qm 'Unpublished RC fixture'
candidate_sha="$(git -C "$candidate" rev-parse HEAD)"
candidate_check=(bash "$candidate/$verifier" "$target")
"${candidate_check[@]}" "$candidate_sha"
expect_rejection 'Usage:' "${candidate_check[@]}" HEAD
expect_rejection 'README does not declare' bash "$candidate/$verifier" '9.8.7-rc.2' "$candidate_sha"

# Each specimen is committed so both archives remain byte-identical to the reference.
printf '\ncomposer require maatify/php-return-target:9.8.7-rc.2@RC\n' >> "$candidate/README.md"
git -C "$candidate" commit -qm 'Conflicting install command fixture' -- README.md
expect_rejection 'README does not declare' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
git -C "$candidate" checkout "$candidate_sha" -- README.md

printf '\n## [%s] - 2026-01-01\n' "$target" >> "$candidate/CHANGELOG.md"
git -C "$candidate" commit -qm 'Duplicated dated heading fixture' -- README.md CHANGELOG.md
expect_rejection 'CHANGELOG does not contain' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
git -C "$candidate" checkout "$candidate_sha" -- CHANGELOG.md

printf 'Release artifact target: `%s` (Release Candidate).\nStable support is now available.\n' \
    "$target" > "$candidate/SECURITY.md"
git -C "$candidate" commit -qm 'Premature support claim fixture' -- CHANGELOG.md SECURITY.md
expect_rejection 'SECURITY does not declare' "${candidate_check[@]}" "$(git -C "$candidate" rev-parse HEAD)"
