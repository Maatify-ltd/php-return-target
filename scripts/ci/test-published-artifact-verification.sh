#!/usr/bin/env bash
# Deterministic regressions for scripts/ci/verify-published-artifact.sh. A fixture `composer` on
# PATH stands in for the channel, so the test needs no network, live documentation, or real tag.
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
cp "$script_dir/verify-published-artifact.sh" "$script_dir/check-published-artifact-evidence.php" "$repo/scripts/ci/"
printf '{"name":"%s"}\n' "$package" > "$repo/composer.json"
printf '<?php\n' > "$repo/src/Fixture.php"
for file in README.md LICENSE CHANGELOG.md SECURITY.md RETURN_TARGET_PACKAGE_REFERENCE.md \
    docs/guides/USAGE_GUIDE.md examples/basic_usage.php llms.txt; do
    printf 'fixture %s\n' "$file" > "$repo/$file"
done
git -C "$repo" add -A
git -C "$repo" commit -qm 'Published fixture'
base_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" tag "v$version" "$base_sha"

# The fixture composer reads its behaviour from files, because the verifier clears the environment.
# It appends the environment of every call to env.log, separated by a marker line.
mkdir -p "$fake" "$control"
cat > "$fake/composer" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
control="$(cd "$(dirname "$0")/../control" && pwd -P)"
{ printf -- '--- call\n'; env | sort; } >> "$control/env.log"
working_dir= command=
args=()
for arg in "$@"; do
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
        cp "$control/installed.json" "$working_dir/vendor/composer/installed.json"
        cp "$control/composer.lock" "$working_dir/composer.lock"
        ;;
    *) exit 1 ;;
esac
FAKE
chmod +x "$fake/composer"

# Writes a valid channel and dist installation of $1, tagged as the version; each case then
# changes one fact.
use_release() {
    local sha=$1 dist source
    git -C "$repo" tag -f "v$version" "$sha" >/dev/null
    dist="{\"type\":\"zip\",\"url\":\"https://api.github.com/repos/Maatify-ltd/php-return-target/zipball/$sha\",\"reference\":\"$sha\"}"
    source="{\"type\":\"git\",\"url\":\"https://github.com/Maatify-ltd/php-return-target.git\",\"reference\":\"$sha\"}"
    rm -rf "$control/package" "$control/env.log" "$control/consumer-composer.json"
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
        && "$output" == *'[published-artifact] Composer version 2.99.0 fixture'* ]] || {
        printf 'Missing PASS or Composer version line for %s:\n%s\n' "$description" "$output" >&2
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

# Inherited Composer variables must not reach any Composer call.
use_release "$base_sha"
(
    export COMPOSER=evil.json COMPOSER_VENDOR_DIR=elsewhere COMPOSER_AUTH='{}' COMPOSER_PREFER_LOWEST=1 \
        COMPOSER_MIRROR_PATH_REPOS=1 COMPOSER_ROOT_VERSION=0.0.1 https_proxy=http://proxy.invalid
    expect_pass 'Inherited Composer variables are cleared'
)
calls="$(grep -c '^--- call$' "$control/env.log")"
[[ "$calls" -eq 5 ]] || { printf 'Expected 5 Composer calls, saw %s\n' "$calls" >&2; exit 1; }
if grep -Eiq '^(COMPOSER=|COMPOSER_VENDOR_DIR=|COMPOSER_AUTH=|COMPOSER_PREFER_LOWEST=|COMPOSER_MIRROR_PATH_REPOS=|COMPOSER_ROOT_VERSION=|https_proxy=)' \
    "$control/env.log"; then
    printf 'Inherited Composer variables reached Composer:\n' >&2
    cat "$control/env.log" >&2
    exit 1
fi
[[ "$(grep -c '^COMPOSER_HOME=' "$control/env.log")" -eq 5 && "$(grep -c '^COMPOSER_CACHE_DIR=' "$control/env.log")" -eq 5 ]]
grep -q '"preferred-install": "dist"' "$control/consumer-composer.json"
grep -q '"packagist.org": false' "$control/consumer-composer.json"
printf 'Checked: all 5 Composer calls received only the isolated environment and the controlled root\n'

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

use_release "$base_sha"
expect_failure 'Tag differs from the qualified SHA' "is $base_sha, not the qualified SHA" "$version" "$sha"
expect_failure 'Missing tag' 'tag v9.8.7-rc.2 is missing' 9.8.7-rc.2 "$base_sha"
expect_failure 'Abbreviated SHA' 'Usage:' "$version" "${base_sha:0:12}"
expect_failure 'Version range' 'Usage:' '^9.8' "$base_sha"
