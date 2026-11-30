#!/usr/bin/env bash
# Deterministic regressions for scripts/ci/verify-published-artifact.sh. Fixture `composer` and `git`
# commands on PATH stand in for the channel and for a system gitattributes file, so the test needs no
# network, live documentation, or real tag. `composer archive` runs the real Composer.
# The fixture release is a qualified candidate: its tree carries the release artifact verifier and
# documents that meet that verifier's structural contract.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME='Published Verification Fixture' GIT_AUTHOR_EMAIL='fixture@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_AUTHOR_DATE='2026-01-01T12:00:00Z' GIT_COMMITTER_DATE='2026-01-01T12:00:00Z'

version=9.8.7-rc.1
package=maatify/php-return-target
repo="$scratch/repo"
fake="$scratch/fake-bin"
control="$scratch/control"

git init -q "$repo"
mkdir -p "$repo/scripts/ci" "$repo/docs/guides" "$repo/examples" "$repo/src"
cp "$script_dir/verify-published-artifact.sh" "$script_dir/check-published-artifact-evidence.php" \
    "$script_dir/verify-release-artifact.sh" "$script_dir/check-release-artifact-presentation.php" "$repo/scripts/ci/"
printf '{"name":"%s","type":"library"}\n' "$package" > "$repo/composer.json"
printf '<?php\n' > "$repo/src/Fixture.php"
for file in LICENSE RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md examples/basic_usage.php llms.txt; do
    printf 'fixture %s\n' "$file" > "$repo/$file"
done
cat > "$repo/README.md" <<MARKDOWN
# PHP Return Target

**Release artifact target — \`$version\` (Release Candidate)**

At qualification, \`$version\` is unpublished.

After publication, install this exact artifact through Packagist:

\`\`\`shell
composer require $package:$version@RC
\`\`\`
MARKDOWN
printf '## [Unreleased]\n\n## [%s]\n' "$version" > "$repo/CHANGELOG.md"
cat > "$repo/SECURITY.md" <<MARKDOWN
## Current Support State

Release artifact target: \`$version\` (Release Candidate).
No Stable release or Stable support line exists.
MARKDOWN
git -C "$repo" add -A
git -C "$repo" commit -qm 'Published fixture'
base_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" tag "v$version" "$base_sha"

# The fixture composer reads its behaviour from files, because the verifier clears the environment.
# It appends the environment of every call to env.log, separated by a marker line, and hands
# `archive`, which the release artifact verifier uses, to the real Composer.
mkdir -p "$fake" "$control"
command -v composer > "$control/real-composer"
cat > "$fake/composer" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
control="$(cd "$(dirname "$0")/../control" && pwd -P)"
{ printf -- '--- call\n'; env | sort; } >> "$control/env.log"
working_dir= command=
args=()
for arg in "$@"; do
    [[ "$arg" == archive ]] && exec env COMPOSER_DISABLE_NETWORK=1 "$(cat "$control/real-composer")" "$@"
    case "$arg" in
        --working-dir=*) working_dir="${arg#--working-dir=}" ;;
        --version) cat "$control/version"; exit 0 ;;
        -*) ;;
        *) if [[ -z "$command" ]]; then command=$arg; else args+=("$arg"); fi ;;
    esac
done
case "$command" in
    config)
        case "${args[0]}" in
            preferred-install) cat "$control/preferred-install" ;;
            vendor-dir) printf 'vendor\n' ;;
        esac
        ;;
    show) cat "$control/metadata.json" ;;
    require)
        cp "$working_dir/composer.json" "$control/consumer-composer.json"
        installed="$working_dir/vendor/maatify/php-return-target"
        mkdir -p "$working_dir/vendor/composer" "$installed"
        cp -R "$control/package/." "$installed/"
        [[ ! -d "$control/vendor-extra" ]] || cp -R "$control/vendor-extra/." "$working_dir/vendor/"
        cp "$control/installed.json" "$working_dir/vendor/composer/installed.json"
        cp "$control/composer.lock" "$working_dir/composer.lock"
        ;;
    *) exit 1 ;;
esac
FAKE
chmod +x "$fake/composer"

# The fixture git logs whether each call ran with the isolation flags, then runs the real Git. When
# control/system-attributes exists, it stands in for a system-wide gitattributes file: it applies
# that file unless GIT_ATTR_NOSYSTEM=1, as Git does for its system file. No system file is written.
command -v git > "$control/real-git"
cat > "$fake/git" <<'FAKE'
#!/usr/bin/env bash
control="$(cd "$(dirname "$0")/../control" && pwd -P)"
printf 'home=%s attr=%s config=%s args=%s\n' "${HOME:-}" "${GIT_ATTR_NOSYSTEM:-}" "${GIT_CONFIG_NOSYSTEM:-}" "$*" >> "$control/git-env.log"
if [[ -f "$control/system-attributes" && "${GIT_ATTR_NOSYSTEM:-}" != 1 ]]; then
    export GIT_CONFIG_PARAMETERS="${GIT_CONFIG_PARAMETERS:+$GIT_CONFIG_PARAMETERS }'core.attributesfile'='$control/system-attributes'"
fi
exec "$(cat "$control/real-git")" "$@"
FAKE
chmod +x "$fake/git"

# Writes a valid channel and dist installation of $1, tagged as the version; each case then
# changes one fact.
use_release() {
    local sha=$1 dist source
    git -C "$repo" tag -f "v$version" "$sha" >/dev/null
    dist="{\"type\":\"zip\",\"url\":\"https://api.github.com/repos/Maatify-ltd/php-return-target/zipball/$sha\",\"reference\":\"$sha\"}"
    source="{\"type\":\"git\",\"url\":\"https://github.com/Maatify-ltd/php-return-target.git\",\"reference\":\"$sha\"}"
    rm -rf "$control/package" "$control/vendor-extra" "$control/env.log" "$control/consumer-composer.json"
    mkdir "$control/package"
    git -C "$repo" archive "$sha" | tar -xf - -C "$control/package"
    printf 'Composer version 2.99.0 fixture\n' > "$control/version"
    printf 'dist\n' > "$control/preferred-install"
    printf '{"name":"%s","versions":["v%s"],"source":%s,"dist":%s}\n' "$package" "$version" "$source" "$dist" \
        > "$control/metadata.json"
    printf '{"packages":[{"name":"%s","version":"v%s","installation-source":"dist","install-path":"../maatify/php-return-target","source":%s,"dist":%s}]}\n' \
        "$package" "$version" "$source" "$dist" > "$control/installed.json"
    printf '{"packages":[{"name":"%s","version":"v%s","source":%s,"dist":%s}]}\n' "$package" "$version" "$source" "$dist" \
        > "$control/composer.lock"
}

# Commits a change to the fixture repository on top of the base release and prints the new SHA.
release_with() {
    local description=$1
    shift
    git -C "$repo" checkout -q --detach "$base_sha"
    "$@"
    git -C "$repo" add -A
    git -C "$repo" commit -qm "$description"
    git -C "$repo" rev-parse HEAD
}

verify() {
    (cd "$scratch" && PATH="$fake:$PATH" bash "$repo/scripts/ci/verify-published-artifact.sh" "$@")
}

expect_pass() {
    local description=$1 output
    output="$(verify "$version" "$base_sha" 2>&1)" || {
        printf 'Expected PASS for %s:\n%s\n' "$description" "$output" >&2
        exit 1
    }
    [[ "$output" == *"[published-artifact] PASS: $package $version installed from dist at $base_sha"* \
        && "$output" == *'[published-artifact] Composer version 2.99.0 fixture'* \
        && "$output" == *"[published-artifact] the archives of $base_sha meet the qualification contract"* ]] || {
        printf 'Missing PASS, Composer version, or qualification line for %s:\n%s\n' "$description" "$output" >&2
        exit 1
    }
    printf 'Passed: %s\n' "$description"
}

expect_failure() {
    local description=$1 expected=$2 output
    shift 2
    if output="$(verify "$@" 2>&1)"; then
        printf 'Expected failure for %s, got success:\n%s\n' "$description" "$output" >&2
        exit 1
    fi
    [[ "$output" == *"$expected"* && "$output" != *'[published-artifact] PASS'* ]] || {
        printf 'Unexpected failure for %s:\n%s\n' "$description" "$output" >&2
        exit 1
    }
    printf 'Rejected: %s\n' "$description"
}

use_release "$base_sha"
expect_pass 'Dist install of the qualified tag, run from outside the checkout'

# GNU tar, as on the CI runners, applies TAR_OPTIONS to every extraction; bsdtar ignores it.
use_release "$base_sha"
(
    export TAR_OPTIONS=--exclude=README.md
    expect_pass 'TAR_OPTIONS cannot hide files from the reference'
)

# Inherited Composer variables must not reach any Composer call.
use_release "$base_sha"
(
    export COMPOSER=evil.json COMPOSER_VENDOR_DIR=elsewhere COMPOSER_AUTH='{}' COMPOSER_PREFER_LOWEST=1 \
        COMPOSER_MIRROR_PATH_REPOS=1 COMPOSER_ROOT_VERSION=0.0.1 https_proxy=http://proxy.invalid
    expect_pass 'Inherited Composer variables are cleared'
)
calls="$(grep -c '^--- call$' "$control/env.log")"
[[ "$calls" -eq 6 ]] || { printf 'Expected 6 Composer calls, saw %s\n' "$calls" >&2; exit 1; }
if grep -Eiq '^(COMPOSER=|COMPOSER_VENDOR_DIR=|COMPOSER_AUTH=|COMPOSER_PREFER_LOWEST=|COMPOSER_MIRROR_PATH_REPOS=|COMPOSER_ROOT_VERSION=|https_proxy=)' \
    "$control/env.log"; then
    printf 'Inherited Composer variables reached Composer:\n' >&2
    cat "$control/env.log" >&2
    exit 1
fi
[[ "$(grep -c '^COMPOSER_HOME=' "$control/env.log")" -eq 6 && "$(grep -c '^COMPOSER_CACHE_DIR=' "$control/env.log")" -eq 6 ]] \
    || { printf 'Not every Composer call received the isolated home and cache\n' >&2; exit 1; }
grep -q '"preferred-install": "dist"' "$control/consumer-composer.json" \
    || { printf 'The consumer root does not prefer dist\n' >&2; exit 1; }
grep -q '"packagist.org": false' "$control/consumer-composer.json" \
    || { printf 'The consumer root does not pin the repository\n' >&2; exit 1; }
printf 'Checked: all 6 Composer calls received only the isolated environment and the controlled root\n'

# Inherited Git repository context must not redirect the tag or archive lookups.
use_release "$base_sha"
git init -q "$scratch/other-repo"
(
    export GIT_DIR="$scratch/other-repo/.git" GIT_WORK_TREE="$scratch/other-repo"
    expect_pass 'Inherited Git repository variables are cleared'
)

use_release "$base_sha"
sed -i.bak 's/"installation-source":"dist"/"installation-source":"source"/' "$control/installed.json"
expect_failure 'Source install after a dist fallback' 'Composer installed the package from "source", not dist' "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak 's/,"dist":{[^}]*}}$/}/' "$control/metadata.json"
expect_failure 'Channel without a dist' 'the channel exposes no dist for this version' "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak "s/zipball\/$base_sha\",\"reference\":\"$base_sha\"/zipball\/$base_sha\",\"reference\":\"0000000000000000000000000000000000000000\"/" \
    "$control/metadata.json"
expect_failure 'Channel dist for another commit' 'the channel dist reference 0000000000000000000000000000000000000000' \
    "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak "s/git\",\"reference\":\"$base_sha\"/git\",\"reference\":\"1111111111111111111111111111111111111111\"/" \
    "$control/metadata.json"
expect_failure 'Channel source for another commit' 'the channel source reference 1111111111111111111111111111111111111111' \
    "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak 's/zipball/tarball/' "$control/installed.json"
expect_failure 'Installed dist differs from the channel' 'the installed dist type, URL, or reference differs' "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak 's/php-return-target\.git/php-return-target-fork.git/' "$control/installed.json"
expect_failure 'Installed source differs from the channel' 'the installed source type, URL, or reference differs' \
    "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak "s/\"v$version\"/\"v9.8.7-rc.0\"/" "$control/installed.json"
expect_failure 'Another installed version' 'instead of 9.8.7-rc.1' "$version" "$base_sha"

use_release "$base_sha"
printf '{"packages":' > "$control/installed.json"
expect_failure 'Unreadable installed metadata' 'vendor/composer/installed.json is missing or is not valid JSON' \
    "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak 's/zipball/tarball/' "$control/composer.lock"
expect_failure 'Lock file records another dist' 'composer.lock does not record the same dist' "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak 's/,"install-path":"[^"]*"//' "$control/installed.json"
expect_failure 'Installed metadata without an install path' 'records no install path for the package' \
    "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak 's#"install-path":"[^"]*"#"install-path":"../another/package"#' "$control/installed.json"
mkdir -p "$control/vendor-extra/another"
cp -R "$control/package" "$control/vendor-extra/another/package"
expect_failure 'Install path outside the inspected directory' \
    'the install path "../another/package" is not the inspected package directory' "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak "s/\"v$version\"/\"v9.8.7-rc.0\"/" "$control/composer.lock"
expect_failure 'Lock file records another version' 'composer.lock records version "v9.8.7-rc.0" instead of 9.8.7-rc.1' \
    "$version" "$base_sha"

use_release "$base_sha"
sed -i.bak "s/\"version\":\"v$version\",//" "$control/composer.lock"
expect_failure 'Lock file records no version' 'composer.lock records version null instead of 9.8.7-rc.1' \
    "$version" "$base_sha"

for evidence in metadata.json installed.json composer.lock; do
    use_release "$base_sha"
    sed -i.bak 's#"dist":{"type":"zip","url":"[^"]*"#"dist":{"type":"","url":""#' "$control/$evidence"
    expect_failure "Empty dist type and URL in $evidence" 'the dist entry for the package is incomplete' \
        "$version" "$base_sha"
done

use_release "$base_sha"
for evidence in metadata.json installed.json composer.lock; do
    sed -i.bak 's#"dist":{"type":"zip","url":"[^"]*"#"dist":{"type":"","url":""#' "$control/$evidence"
done
expect_failure 'Empty dist type and URL in all three sources' 'the dist entry for the package is incomplete' \
    "$version" "$base_sha"

use_release "$base_sha"
printf 'other\n' > "$control/preferred-install"
expect_failure 'Uncontrolled install preference' 'does not use the controlled configuration' "$version" "$base_sha"

use_release "$base_sha"
printf 'Composer could not start\n' > "$control/version"
expect_failure 'Composer version not recorded' 'could not record the Composer version' "$version" "$base_sha"

use_release "$base_sha"
printf 'changed\n' >> "$control/package/README.md"
expect_failure 'Installed content differs from the tag' 'installed content differs from the archive' "$version" "$base_sha"

use_release "$base_sha"
mkdir "$control/package/extra"
printf 'extra\n' > "$control/package/extra/file.txt"
expect_failure 'Installed package gains a file' 'installed content differs from the archive' "$version" "$base_sha"

sha="$(release_with 'Fixture without llms.txt' git -C "$repo" rm -q llms.txt)"
use_release "$sha"
expect_failure 'Required file missing from the tag and the dist' 'installed package is missing llms.txt' "$version" "$sha"

export_ignored() { printf 'src/Fixture.php export-ignore\n' > "$repo/.gitattributes"; }
sha="$(release_with 'Fixture that exports no runtime source' export_ignored)"
use_release "$sha"
expect_failure 'Runtime file dropped by an export rule' 'installed package is missing runtime file src/Fixture.php' \
    "$version" "$sha"

bundled_lock() { printf '{}\n' > "$repo/composer.lock"; }
sha="$(release_with 'Fixture that bundles composer.lock' bundled_lock)"
use_release "$sha"
expect_failure 'Tag and dist bundle composer.lock' 'installed package bundles composer.lock' "$version" "$sha"

bundled_vendor() { mkdir -p "$repo/vendor/acme"; printf 'x\n' > "$repo/vendor/acme/file.txt"; }
sha="$(release_with 'Fixture that bundles vendor' bundled_vendor)"
use_release "$sha"
expect_failure 'Tag and dist bundle vendor' 'installed package bundles a vendor directory' "$version" "$sha"

# A local replacement object must not stand in for the qualified commit: the tag still resolves to
# the qualified SHA, but the archive must come from that commit's own tree. The isolated clone never
# fetches replacement refs, so this case holds by the clone alone.
replaced_src() { printf '<?php // replacement\n' > "$repo/src/Fixture.php"; }
replacement="$(release_with 'Replacement content' replaced_src)"
use_release "$base_sha"
rm -rf "$control/package"
mkdir "$control/package"
git -C "$repo" archive "$replacement" | tar -xf - -C "$control/package"
git -C "$repo" replace "$base_sha" "$replacement"
[[ "$(git -C "$repo" rev-parse "v$version^{commit}")" == "$base_sha" ]] \
    || { printf 'The replacement fixture moved the tag\n' >&2; exit 1; }
expect_failure 'Replacement object for the qualified commit' 'installed content differs from the archive' \
    "$version" "$base_sha"
git -C "$repo" replace -d "$base_sha" >/dev/null

# Only GIT_NO_REPLACE_OBJECTS stops this one: the annotated tag points to another commit, and a local
# replacement of the tag object makes it appear to point to the qualified SHA.
use_release "$base_sha"
git -C "$repo" tag -f -a -m 'Tag of another commit' "v$version" "$replacement" >/dev/null
git -C "$repo" tag -a -m 'Decoy tag of the qualified commit' decoy "$base_sha"
git -C "$repo" replace "$(git -C "$repo" rev-parse "refs/tags/v$version")" "$(git -C "$repo" rev-parse refs/tags/decoy)"
[[ "$(git -C "$repo" rev-parse "v$version^{commit}")" == "$base_sha" ]] \
    || { printf 'The tag replacement fixture did not take effect\n' >&2; exit 1; }
expect_failure 'Replacement object for the release tag' "tag v$version is $replacement, not the qualified SHA" \
    "$version" "$base_sha"
git -C "$repo" replace -d "$(git -C "$repo" rev-parse "refs/tags/v$version")" >/dev/null
git -C "$repo" tag -d decoy >/dev/null

# A shallow checkout, as CI creates, can still provide the qualified SHA to the isolated clone. The
# release commit has a parent, so the checkout's shallow boundary is a real one.
use_release "$replacement"
git clone -q --depth 1 --branch "v$version" "file://$repo" "$scratch/shallow" 2>/dev/null
[[ "$(git -C "$scratch/shallow" rev-parse --is-shallow-repository)" == true ]] \
    || { printf 'The shallow fixture is not shallow\n' >&2; exit 1; }
output="$(cd "$scratch" && PATH="$fake:$PATH" bash "$scratch/shallow/scripts/ci/verify-published-artifact.sh" \
    "$version" "$replacement" 2>&1)" || { printf 'Expected PASS from a shallow checkout:\n%s\n' "$output" >&2; exit 1; }
[[ "$output" == *"[published-artifact] PASS"* ]] || { printf 'Missing PASS from a shallow checkout:\n%s\n' "$output" >&2; exit 1; }
printf 'Passed: Shallow calling checkout\n'

# A symbolic link with the same bytes must not stand in for a file.
use_release "$base_sha"
cp "$control/package/README.md" "$scratch/outside-readme.md"
rm "$control/package/README.md"
ln -s "$scratch/outside-readme.md" "$control/package/README.md"
expect_failure 'Symbolic link in place of a file' 'installed content differs from the archive' "$version" "$base_sha"

# 1.0.0-rc.3 predates the target argument: its verifier receives only the SHA. A stand-in verifier
# accepts exactly one argument, the qualified SHA, and fails otherwise.
rc3_verifier() {
    cat > "$repo/scripts/ci/verify-release-artifact.sh" <<'STUB'
#!/usr/bin/env bash
[[ $# -eq 1 && "$1" == "$(git rev-parse HEAD)" ]] || { echo 'stand-in verifier expects only the SHA' >&2; exit 1; }
echo '[fixture] qualification-era verifier received only the SHA'
STUB
}
rc3_sha="$(release_with 'Fixture with a single-argument qualification verifier' rc3_verifier)"
(
    version=1.0.0-rc.3
    use_release "$rc3_sha"
    output="$(verify "$version" "$rc3_sha" 2>&1)" || { printf 'Expected PASS for 1.0.0-rc.3:\n%s\n' "$output" >&2; exit 1; }
    [[ "$output" == *'[fixture] qualification-era verifier received only the SHA'* \
        && "$output" == *"[published-artifact] PASS: $package 1.0.0-rc.3"* ]] \
        || { printf 'Missing 1.0.0-rc.3 verifier or PASS line:\n%s\n' "$output" >&2; exit 1; }
    git -C "$repo" tag -d v1.0.0-rc.3 >/dev/null
    printf 'Passed: 1.0.0-rc.3 runs its verifier with the SHA only\n'
)
use_release "$rc3_sha"
expect_failure 'Other versions pass the target to the qualification verifier' 'stand-in verifier expects only the SHA' \
    "$version" "$rc3_sha"

# Local overrides in the caller's checkout must not shape the reference. With an export-ignore rule
# in .git/info/attributes or in a core.attributesFile, a dist that lacks the file must still fail,
# and the complete dist must still pass. Export rules committed in the tree still apply.
use_release "$base_sha"
rm "$control/package/scripts/ci/check-published-artifact-evidence.php"
expect_failure 'Dist without a file that only a local attributes rule drops (no override)' \
    'installed content differs from the archive' "$version" "$base_sha"
mkdir -p "$repo/.git/info"
printf 'scripts/ci/check-published-artifact-evidence.php export-ignore\n' > "$repo/.git/info/attributes"
expect_failure 'Dist without a file that .git/info/attributes drops locally' \
    'installed content differs from the archive' "$version" "$base_sha"
rm "$repo/.git/info/attributes"
use_release "$base_sha"
printf 'scripts/ci/check-published-artifact-evidence.php export-ignore\n' > "$repo/.git/info/attributes"
expect_pass 'Complete dist despite a local .git/info/attributes override'
rm "$repo/.git/info/attributes"
printf 'scripts/ci/check-published-artifact-evidence.php export-ignore\n' > "$scratch/local-attributes"
use_release "$base_sha"
rm "$control/package/scripts/ci/check-published-artifact-evidence.php"
git -C "$repo" config core.attributesFile "$scratch/local-attributes"
expect_failure 'Dist without a file that a local core.attributesFile drops' \
    'installed content differs from the archive' "$version" "$base_sha"
git -C "$repo" config --unset core.attributesFile

# A system-wide gitattributes rule must not shape the reference either, and every Git call in the
# isolated environment must carry both isolation flags.
use_release "$base_sha"
rm -f "$control/git-env.log"
rm "$control/package/scripts/ci/check-published-artifact-evidence.php"
printf 'scripts/ci/check-published-artifact-evidence.php export-ignore\n' > "$control/system-attributes"
expect_failure 'Dist without a file that a system gitattributes rule drops' \
    'installed content differs from the archive' "$version" "$base_sha"
use_release "$base_sha"
expect_pass 'Complete dist despite a system gitattributes rule'
rm "$control/system-attributes"
isolated_git_calls="$(grep -c '/home attr=' "$control/git-env.log" || true)"
[[ "$isolated_git_calls" -gt 0 ]] || { printf 'No isolated Git calls were logged\n' >&2; exit 1; }
if grep '/home attr=' "$control/git-env.log" | grep -v ' attr=1 config=1 args=' >&2; then
    printf 'An isolated Git call ran without GIT_ATTR_NOSYSTEM=1 and GIT_CONFIG_NOSYSTEM=1\n' >&2
    exit 1
fi
printf 'Checked: all %s isolated Git calls set GIT_ATTR_NOSYSTEM and GIT_CONFIG_NOSYSTEM\n' "$isolated_git_calls"
# A template directory could add info/attributes to the clone, so the isolated clone uses none.
init_calls="$(grep '/home attr=.* args=init ' "$control/git-env.log" || true)"
[[ -n "$init_calls" ]] || { printf 'No isolated git init was logged\n' >&2; exit 1; }
if printf '%s\n' "$init_calls" | grep -v ' --template= ' >&2; then
    printf 'An isolated git init ran without an empty --template=\n' >&2
    exit 1
fi
printf 'Checked: every isolated git init uses an empty template\n'

# Each document is committed and tagged, and the dist equals its archive, so only the qualification
# contract recorded at that SHA can reject it.
competing_install() {
    printf '\nInstall the previous candidate:\n\n```shell\ncomposer require %s:9.8.7-rc.0@RC\n```\n' "$package" \
        >> "$repo/README.md"
}
sha="$(release_with 'README with a competing install command' competing_install)"
use_release "$sha"
expect_failure 'Competing install command in README' 'text outside the install block names Composer and the package' \
    "$version" "$sha"

dated_duplicate() { printf '\n## [%s] - 2026-01-01\n' "$version" >> "$repo/CHANGELOG.md"; }
sha="$(release_with 'CHANGELOG with a dated duplicate heading' dated_duplicate)"
use_release "$sha"
expect_failure 'Dated duplicate heading in CHANGELOG' 'CHANGELOG does not contain a unique undated RC' "$version" "$sha"

false_support() { printf 'Stable support is now available.\n' >> "$repo/SECURITY.md"; }
sha="$(release_with 'SECURITY with a false support statement' false_support)"
use_release "$sha"
expect_failure 'False Stable support statement in SECURITY' 'SECURITY contradicts its RC support state' "$version" "$sha"

no_verifier() { git -C "$repo" rm -q scripts/ci/verify-release-artifact.sh; }
sha="$(release_with 'Fixture without a qualification verifier' no_verifier)"
use_release "$sha"
expect_failure 'Qualified tree without a qualification verifier' 'records no scripts/ci/verify-release-artifact.sh' \
    "$version" "$sha"

# A diff without --no-dereference would follow symbolic links, so the command refuses to run.
mkdir -p "$scratch/old-diff"
cat > "$scratch/old-diff/diff" <<'FAKE'
#!/usr/bin/env bash
for arg in "$@"; do [[ "$arg" == --no-dereference ]] && { echo "diff: unrecognized option '--no-dereference'" >&2; exit 2; }; done
exec /usr/bin/diff "$@"
FAKE
chmod +x "$scratch/old-diff/diff"
use_release "$base_sha"
output="$(cd "$scratch" && PATH="$scratch/old-diff:$fake:$PATH" bash "$repo/scripts/ci/verify-published-artifact.sh" \
    "$version" "$base_sha" 2>&1)" && { printf 'Expected failure without diff --no-dereference:\n%s\n' "$output" >&2; exit 1; }
[[ "$output" == *'diff does not support --no-dereference'* ]] \
    || { printf 'Unexpected failure without diff --no-dereference:\n%s\n' "$output" >&2; exit 1; }
printf 'Rejected: diff without --no-dereference\n'

use_release "$base_sha"
expect_failure 'Tag differs from the qualified SHA' "is $base_sha, not the qualified SHA" "$version" "$sha"
expect_failure 'Missing tag' 'tag v9.8.7-rc.2 is missing' 9.8.7-rc.2 "$base_sha"
expect_failure 'Abbreviated SHA' 'Usage:' "$version" "${base_sha:0:12}"
expect_failure 'Version range' 'Usage:' '^9.8' "$base_sha"
