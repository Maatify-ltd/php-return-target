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
mkdir -p "$repo/scripts/ci" "$repo/docs/guides" "$repo/examples"
cp "$script_dir/verify-published-artifact.sh" "$script_dir/check-published-artifact-evidence.php" "$repo/scripts/ci/"
printf '{"name":"%s"}\n' "$package" > "$repo/composer.json"
for file in README.md LICENSE CHANGELOG.md SECURITY.md RETURN_TARGET_PACKAGE_REFERENCE.md \
    docs/guides/USAGE_GUIDE.md examples/basic_usage.php llms.txt; do
    printf 'fixture %s\n' "$file" > "$repo/$file"
done
git -C "$repo" add -A
git -C "$repo" commit -qm 'Published fixture'
sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" tag "v$version" "$sha"

# The fixture composer reads its behaviour from files, because the verifier clears the environment.
mkdir -p "$fake" "$control"
cat > "$fake/composer" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
control="$(cd "$(dirname "$0")/../control" && pwd -P)"
env | sort > "$control/env.log"
working_dir= command=
args=()
for arg in "$@"; do
    case "$arg" in
        --working-dir=*) working_dir="${arg#--working-dir=}" ;;
        --version) printf 'Composer version 2.99.0 fixture\n'; exit 0 ;;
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

dist="{\"type\":\"zip\",\"url\":\"https://api.github.com/repos/Maatify-ltd/php-return-target/zipball/$sha\",\"reference\":\"$sha\"}"
source="{\"type\":\"git\",\"url\":\"https://github.com/Maatify-ltd/php-return-target.git\",\"reference\":\"$sha\"}"

# Writes a valid channel and installation; each case then changes one fact.
reset_fixture() {
    rm -rf "$control/package" "$control/env.log" "$control/consumer-composer.json"
    mkdir "$control/package"
    git -C "$repo" archive "$sha" | tar -xf - -C "$control/package"
    printf 'dist\n' > "$control/preferred-install"
    printf '{"name":"%s","versions":["v%s"],"source":%s,"dist":%s}\n' "$package" "$version" "$source" "$dist" \
        > "$control/metadata.json"
    printf '{"packages":[{"name":"%s","version":"v%s","installation-source":"dist","install-path":"../maatify/php-return-target","source":%s,"dist":%s}]}\n' \
        "$package" "$version" "$source" "$dist" > "$control/installed.json"
    printf '{"packages":[{"name":"%s","version":"v%s","source":%s,"dist":%s}]}\n' "$package" "$version" "$source" "$dist" \
        > "$control/composer.lock"
}

verify() {
    (cd "$repo" && PATH="$fake:$PATH" bash scripts/ci/verify-published-artifact.sh "$@")
}

expect_pass() {
    local description=$1 output
    shift
    output="$(verify "$version" "$sha" 2>&1)" || {
        printf 'Expected PASS for %s:\n%s\n' "$description" "$output" >&2
        exit 1
    }
    [[ "$output" == *"[published-artifact] PASS: $package $version installed from dist at $sha"* ]] || {
        printf 'Missing PASS line for %s:\n%s\n' "$description" "$output" >&2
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

reset_fixture
expect_pass 'Dist install of the qualified tag'

# Inherited Composer variables must not reach Composer.
reset_fixture
(
    export COMPOSER=evil.json COMPOSER_VENDOR_DIR=elsewhere COMPOSER_AUTH='{}' COMPOSER_PREFER_LOWEST=1 \
        COMPOSER_MIRROR_PATH_REPOS=1 COMPOSER_ROOT_VERSION=0.0.1 https_proxy=http://proxy.invalid
    expect_pass 'Inherited Composer variables are cleared'
)
if grep -Eiq '^(COMPOSER=|COMPOSER_VENDOR_DIR=|COMPOSER_AUTH=|COMPOSER_PREFER_LOWEST=|COMPOSER_MIRROR_PATH_REPOS=|COMPOSER_ROOT_VERSION=|https_proxy=)' \
    "$control/env.log"; then
    printf 'Inherited Composer variables reached Composer:\n' >&2
    cat "$control/env.log" >&2
    exit 1
fi
grep -q '^COMPOSER_HOME=' "$control/env.log"
grep -q '^COMPOSER_CACHE_DIR=' "$control/env.log"
grep -q '"preferred-install": "dist"' "$control/consumer-composer.json"
grep -q '"packagist.org": false' "$control/consumer-composer.json"
printf 'Checked: Composer received only the isolated environment and the controlled root\n'

reset_fixture
sed -i.bak 's/"installation-source":"dist"/"installation-source":"source"/' "$control/installed.json"
expect_failure 'Source install after a dist fallback' 'Composer installed the package from "source", not dist' "$version" "$sha"

reset_fixture
printf '{"name":"%s","versions":["v%s"],"source":%s}\n' "$package" "$version" "$source" > "$control/metadata.json"
expect_failure 'Channel without a dist' 'the channel exposes no dist for this version' "$version" "$sha"

reset_fixture
sed -i.bak "s/\"reference\":\"$sha\"}}/\"reference\":\"0000000000000000000000000000000000000000\"}}/" "$control/metadata.json"
expect_failure 'Channel dist for another commit' 'the channel dist reference 0000000000000000000000000000000000000000' \
    "$version" "$sha"

reset_fixture
sed -i.bak 's/zipball/tarball/' "$control/installed.json"
expect_failure 'Installed dist differs from the channel' 'the installed dist type, URL, or reference differs' "$version" "$sha"

reset_fixture
sed -i.bak "s/\"v$version\"/\"v9.8.7-rc.0\"/" "$control/installed.json"
expect_failure 'Another installed version' 'instead of 9.8.7-rc.1' "$version" "$sha"

reset_fixture
sed -i.bak 's/zipball/tarball/' "$control/composer.lock"
expect_failure 'Lock file records another dist' 'composer.lock does not record the same dist' "$version" "$sha"

reset_fixture
printf 'other\n' > "$control/preferred-install"
expect_failure 'Uncontrolled install preference' 'does not use the controlled configuration' "$version" "$sha"

reset_fixture
printf 'changed\n' >> "$control/package/README.md"
expect_failure 'Installed content differs from the tag' 'installed content differs from the archive' "$version" "$sha"

reset_fixture
mkdir "$control/package/vendor"
expect_failure 'Installed package bundles vendor' 'installed content differs from the archive' "$version" "$sha"

reset_fixture
git -C "$repo" rm -q llms.txt
git -C "$repo" commit -qm 'Fixture without llms.txt'
short_sha="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" tag -f "v$version" "$short_sha" >/dev/null
dist_short="${dist//$sha/$short_sha}"
source_short="${source//$sha/$short_sha}"
rm -rf "$control/package" && mkdir "$control/package"
git -C "$repo" archive "$short_sha" | tar -xf - -C "$control/package"
printf '{"name":"%s","versions":["v%s"],"source":%s,"dist":%s}\n' "$package" "$version" "$source_short" "$dist_short" \
    > "$control/metadata.json"
printf '{"packages":[{"name":"%s","version":"v%s","installation-source":"dist","source":%s,"dist":%s}]}\n' \
    "$package" "$version" "$source_short" "$dist_short" > "$control/installed.json"
printf '{"packages":[{"name":"%s","version":"v%s","source":%s,"dist":%s}]}\n' "$package" "$version" "$source_short" "$dist_short" \
    > "$control/composer.lock"
expect_failure 'Required file missing from the tag and the dist' 'installed package is missing llms.txt' "$version" "$short_sha"
git -C "$repo" tag -f "v$version" "$sha" >/dev/null

reset_fixture
expect_failure 'Tag differs from the qualified SHA' "is $sha, not the qualified SHA" "$version" "$short_sha"
expect_failure 'Missing tag' 'tag v9.8.7-rc.2 is missing' 9.8.7-rc.2 "$sha"
expect_failure 'Abbreviated SHA' 'Usage:' "$version" "${sha:0:12}"
expect_failure 'Version range' 'Usage:' '^9.8' "$sha"
