#!/usr/bin/env bash
# Deterministic regressions for scripts/ci/verify-published-artifact.sh. Fixture `composer` and `git`
# commands on PATH stand in for the channel and for a system gitattributes file, so the test needs no
# network, live documentation, or real tag. `composer archive` runs the real Composer.
# The fixture release is a qualified candidate whose Release Artifact Verification evidence is retained:
# the file hashes of its Git and Composer archives. Published Artifact Verification consumes that
# evidence and does not run the release artifact verifier again.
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
acceptance="$control/acceptance.txt"

git init -q "$repo"
mkdir -p "$repo/scripts/ci" "$repo/docs/guides" "$repo/examples" "$repo/src"
cp "$script_dir/verify-published-artifact.sh" "$script_dir/check-published-artifact-evidence.php" \
    "$script_dir/verify-release-artifact.sh" "$script_dir/check-release-artifact-presentation.php" \
    "$script_dir/release-evidence.php" "$repo/scripts/ci/"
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
    show)
        [[ ! -f "$control/show-fail" ]] || { cat "$control/show-fail" >&2; exit 1; }
        cat "$control/metadata.json"
        ;;
    require)
        [[ ! -f "$control/require-fail" ]] || { cat "$control/require-fail" >&2; exit 1; }
        cp "$working_dir/composer.json" "$control/consumer-composer.json"
        installed="$working_dir/vendor/maatify/php-return-target"
        mkdir -p "$working_dir/vendor/composer" "$working_dir/vendor/maatify"
        if [[ -f "$control/root-symlink" ]]; then
            ln -s "$control/package" "$installed"
        else
            mkdir -p "$installed"
            cp -R "$control/package/." "$installed/"
        fi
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

# Writes the retained evidence for a SHA from its real Git and Composer archives, in the format the
# release artifact verifier writes.
make_evidence() {
    local sha=$1 target=${2:-$version} work
    work="$(mktemp -d "$scratch/evidence.XXXXXX")"
    mkdir "$work/git" "$work/src" "$work/composer"
    git -C "$repo" archive "$sha" > "$work/git.tar"
    tar -xf "$work/git.tar" -C "$work/git"
    tar -xf "$work/git.tar" -C "$work/src"
    COMPOSER_DISABLE_NETWORK=1 "$(cat "$control/real-composer")" --no-plugins --no-scripts --working-dir="$work/src" \
        archive --format=tar --dir="$work" --file=composer >/dev/null 2>&1
    tar -xf "$work/composer.tar" -C "$work/composer"
    {
        printf 'release-artifact-evidence: 1\npackage: %s\ntarget: %s\nsha: %s\n' "$package" "$target" "$sha"
        printf 'git-archive-sha256: %s\ncomposer-archive-sha256: %s\n' \
            "$(php -r 'echo hash_file("sha256", $argv[1]);' "$work/git.tar")" \
            "$(php -r 'echo hash_file("sha256", $argv[1]);' "$work/composer.tar")"
        printf '[mechanical-results]\n'
        for obligation in RP-MANIFEST RP-FILES RP-DIST RP-CL-STRUCT RP-ID-TARGET RP-INSTALL RP-SEC-LIFECYCLE; do
            printf '%s A=PASS\n' "$obligation"
        done
        printf '[git-archive-files]\n'
        php "$script_dir/release-evidence.php" manifest "$work/git"
        printf '[composer-archive-files]\n'
        php "$script_dir/release-evidence.php" manifest "$work/composer"
    } > "$control/evidence"
    rm -rf "$work"
    bind_acceptance "$sha" "$target"
}

# Writes the existing Lead acceptance record the way a Lead record names its subject: the package,
# the exact target and SHA, the exact retained evidence file by its SHA-256, and a Release Artifact
# Verification PASS. Tests that alter the evidence call it again to reach the structural checks.
bind_acceptance() {
    local sha=${1:-$base_sha} target=${2:-$version} hash
    hash="$(php -r 'echo hash_file("sha256", $argv[1]);' "$control/evidence")"
    {
        printf 'Release Artifact Verification: PASS - %s %s at %s, evidence sha256 %s\n' "$package" "$target" "$sha" "$hash"
        for obligation in RP-MANIFEST RP-FILES RP-DIST RP-CL-STRUCT; do printf '%s A=PASS\n' "$obligation"; done
        for obligation in RP-ID-TARGET RP-INSTALL RP-SEC-LIFECYCLE; do printf '%s A=PASS B=PASS\n' "$obligation"; done
        for obligation in RP-NO-FALSE-PUB RP-TIME-SCOPE RP-CL-SEMANTIC; do printf '%s B=PASS\n' "$obligation"; done
    } > "$control/acceptance.txt"
}

# Writes a valid channel and dist installation of $1, tagged as the version; each case then
# changes one fact.
use_release() {
    local sha=$1 dist source
    git -C "$repo" tag -f "v$version" "$sha" >/dev/null
    dist="{\"type\":\"zip\",\"url\":\"https://api.github.com/repos/Maatify-ltd/php-return-target/zipball/$sha\",\"reference\":\"$sha\"}"
    source="{\"type\":\"git\",\"url\":\"https://github.com/Maatify-ltd/php-return-target.git\",\"reference\":\"$sha\"}"
    rm -rf "$control/package" "$control/vendor-extra" "$control/env.log" "$control/consumer-composer.json" "$control/root-symlink" "$control/show-fail" "$control/require-fail"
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
    make_evidence "$sha"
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

# A call with only the version and the SHA receives the retained evidence and the acceptance reference.
verify() {
    local arguments=("$@")
    [[ $# -ne 2 ]] || arguments+=("$control/evidence" "$acceptance")
    (cd "$scratch" && PATH="$fake:$PATH" bash "$repo/scripts/ci/verify-published-artifact.sh" "${arguments[@]}")
}

expect_pass() {
    local description=$1 output
    output="$(verify "$version" "$base_sha" 2>&1)" || {
        printf 'Expected PASS for %s:\n%s\n' "$description" "$output" >&2
        exit 1
    }
    [[ "$output" == *"[published-artifact] PASS: $package $version installed from dist at $base_sha"* \
        && "$output" == *'[published-artifact] Composer version 2.99.0 fixture'* \
        && "$output" == *"Lead acceptance record: $acceptance"* \
        && "$output" == *"installed files match the qualified Composer archive of $base_sha"* ]] || {
        printf 'Missing PASS, Composer version, acceptance record, or evidence line for %s:\n%s\n' "$description" "$output" >&2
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
[[ "$calls" -eq 5 ]] || { printf 'Expected 5 Composer calls, saw %s\n' "$calls" >&2; exit 1; }
if grep -Eiq '^(COMPOSER=|COMPOSER_VENDOR_DIR=|COMPOSER_AUTH=|COMPOSER_PREFER_LOWEST=|COMPOSER_MIRROR_PATH_REPOS=|COMPOSER_ROOT_VERSION=|https_proxy=)' \
    "$control/env.log"; then
    printf 'Inherited Composer variables reached Composer:\n' >&2
    cat "$control/env.log" >&2
    exit 1
fi
[[ "$(grep -c '^COMPOSER_HOME=' "$control/env.log")" -eq 5 && "$(grep -c '^COMPOSER_CACHE_DIR=' "$control/env.log")" -eq 5 ]] \
    || { printf 'Not every Composer call received the isolated home and cache\n' >&2; exit 1; }
grep -q '"preferred-install": "dist"' "$control/consumer-composer.json" \
    || { printf 'The consumer root does not prefer dist\n' >&2; exit 1; }
grep -q '"packagist.org": false' "$control/consumer-composer.json" \
    || { printf 'The consumer root does not pin the repository\n' >&2; exit 1; }
printf 'Checked: all 5 Composer calls received only the isolated environment and the controlled root\n'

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
expect_failure 'Installed content differs from the tag' 'installed content differs from the qualified Composer archive' "$version" "$base_sha"

use_release "$base_sha"
mkdir "$control/package/extra"
printf 'extra\n' > "$control/package/extra/file.txt"
expect_failure 'Installed package gains a file' 'unexpected extra/file.txt' "$version" "$base_sha"

sha="$(release_with 'Fixture without llms.txt' git -C "$repo" rm -q llms.txt)"
use_release "$sha"
expect_failure 'Required file missing from the tag and the dist' 'NOT PASS (evidence): the retained git archive evidence has no hash for llms.txt' "$version" "$sha"

export_ignored() { printf 'src/Fixture.php export-ignore\n' > "$repo/.gitattributes"; }
sha="$(release_with 'Fixture that exports no runtime source' export_ignored)"
use_release "$sha"
expect_failure 'Runtime file dropped by an export rule' 'NOT PASS (evidence): the retained evidence has no runtime file under src' \
    "$version" "$sha"

bundled_lock() { printf '{}\n' > "$repo/composer.lock"; }
sha="$(release_with 'Fixture that bundles composer.lock' bundled_lock)"
use_release "$sha"
expect_failure 'Tag and dist bundle composer.lock' 'NOT PASS (evidence): the retained git archive evidence lists the prohibited path composer.lock' "$version" "$sha"

bundled_vendor() { mkdir -p "$repo/vendor/acme"; printf 'x\n' > "$repo/vendor/acme/file.txt"; }
sha="$(release_with 'Fixture that bundles vendor' bundled_vendor)"
use_release "$sha"
expect_failure 'Tag and dist bundle vendor' 'NOT PASS (evidence): the retained git archive evidence lists the prohibited path vendor/acme/file.txt' "$version" "$sha"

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
expect_failure 'Replacement object for the qualified commit' 'installed content differs from the qualified Composer archive' \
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
    "$version" "$replacement" "$control/evidence" "$acceptance" 2>&1)" || { printf 'Expected PASS from a shallow checkout:\n%s\n' "$output" >&2; exit 1; }
[[ "$output" == *"[published-artifact] PASS"* ]] || { printf 'Missing PASS from a shallow checkout:\n%s\n' "$output" >&2; exit 1; }
printf 'Passed: Shallow calling checkout\n'

# A symbolic link with the same bytes must not stand in for a file.
use_release "$base_sha"
cp "$control/package/README.md" "$scratch/outside-readme.md"
rm "$control/package/README.md"
ln -s "$scratch/outside-readme.md" "$control/package/README.md"
expect_failure 'Symbolic link in place of a file' 'installed content differs from the qualified Composer archive' "$version" "$base_sha"

# A version without retained Release Artifact Verification evidence, such as the historical
# 1.0.0-rc.3, is NOT PASS here: the historical verifier and its recorded result are separate.
use_release "$base_sha"
expect_failure 'No retained evidence file' 'NOT PASS (evidence): the retained Release Artifact Verification evidence' \
    "$version" "$base_sha" "$scratch/no-such-evidence" "$acceptance"
expect_failure 'Missing Lead acceptance record' 'NOT PASS (evidence): the Lead acceptance record' \
    "$version" "$base_sha" "$control/evidence" "$scratch/no-such-acceptance"
: > "$scratch/empty-acceptance"
expect_failure 'Empty Lead acceptance record' 'NOT PASS (evidence): the Lead acceptance record' \
    "$version" "$base_sha" "$control/evidence" "$scratch/empty-acceptance"
printf '   \n' > "$scratch/blank-acceptance"
expect_failure 'Blank Lead acceptance record' 'NOT PASS (evidence): the Lead acceptance record' \
    "$version" "$base_sha" "$control/evidence" "$scratch/blank-acceptance"

# Local overrides in the caller's checkout must not shape the reference. With an export-ignore rule
# in .git/info/attributes or in a core.attributesFile, a dist that lacks the file must still fail,
# and the complete dist must still pass. Export rules committed in the tree still apply.
use_release "$base_sha"
rm "$control/package/scripts/ci/check-published-artifact-evidence.php"
expect_failure 'Dist without a file that only a local attributes rule drops (no override)' \
    'NOT PASS (channel): installed content differs from the qualified Composer archive' "$version" "$base_sha"
mkdir -p "$repo/.git/info"
printf 'scripts/ci/check-published-artifact-evidence.php export-ignore\n' > "$repo/.git/info/attributes"
expect_failure 'Dist without a file that .git/info/attributes drops locally' \
    'NOT PASS (channel): installed content differs from the qualified Composer archive' "$version" "$base_sha"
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
    'NOT PASS (channel): installed content differs from the qualified Composer archive' "$version" "$base_sha"
git -C "$repo" config --unset core.attributesFile

# A system-wide gitattributes rule must not shape the reference either, and every Git call in the
# isolated environment must carry both isolation flags.
use_release "$base_sha"
rm -f "$control/git-env.log"
rm "$control/package/scripts/ci/check-published-artifact-evidence.php"
printf 'scripts/ci/check-published-artifact-evidence.php export-ignore\n' > "$control/system-attributes"
expect_failure 'Dist without a file that a system gitattributes rule drops' \
    'NOT PASS (channel): installed content differs from the qualified Composer archive' "$version" "$base_sha"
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

# A tag that is missing or differs in this checkout is a local reference: it leaves the cause
# undetermined and never claims a published content fault.
use_release "$base_sha"
make_evidence "$replacement"
expect_failure 'Tag differs from the qualified SHA' "NOT PASS (undetermined): tag v$version is $base_sha, not the qualified SHA" \
    "$version" "$replacement" "$control/evidence" "$acceptance"
make_evidence "$base_sha" 9.8.7-rc.2
expect_failure 'Missing tag' 'NOT PASS (undetermined): tag v9.8.7-rc.2 is missing' 9.8.7-rc.2 "$base_sha" "$control/evidence" "$acceptance"
use_release "$base_sha"
expect_failure 'Abbreviated SHA' 'Usage:' "$version" "${base_sha:0:12}"
expect_failure 'Version range' 'Usage:' '^9.8' "$base_sha"

# The Lead acceptance record is consumed as the Lead's recorded result, not found by keywords: every
# obligation needs its stated A and B components, and one overall PASS names this exact candidate and
# evidence on its own line. A-only, pending, failing, duplicated, missing, or mixed results fail.
use_release "$base_sha"
evidence_hash="$(php -r 'echo hash_file("sha256", $argv[1]);' "$control/evidence")"
accept_case() {
    local description=$1 expected=$2 expression=$3
    bind_acceptance "$base_sha"
    perl -0pi -e "$expression" "$control/acceptance.txt"
    cmp -s "$control/acceptance.txt" "$scratch/unchanged-acceptance" && { printf 'The acceptance case %s changed nothing\n' "$description" >&2; exit 1; }
    expect_failure "$description" "NOT PASS (evidence): $expected" "$version" "$base_sha"
}
bind_acceptance "$base_sha"
cp "$control/acceptance.txt" "$scratch/unchanged-acceptance"
accept_case 'Acceptance record that is A-only for a B obligation' 'the Lead acceptance record does not state RP-INSTALL B=PASS' 's/^(RP-INSTALL A=PASS) B=PASS$/$1/m'
accept_case 'Acceptance record with B pending' 'the Lead acceptance record states a failing, pending, or unresolved' 's/^(RP-INSTALL A=PASS) B=PASS$/$1 B=LEAD-REVIEW-REQUIRED/m'
accept_case 'Acceptance record with a failing B' 'the Lead acceptance record states a failing, pending, or unresolved' 's/^(RP-CL-SEMANTIC) B=PASS$/$1 B=FAIL/m'
accept_case 'Acceptance record with a lowercase failure' 'the Lead acceptance record states a failing, pending, or unresolved' 's/^(RP-TIME-SCOPE B=PASS)$/$1\nRP-TIME-SCOPE review is pending/m'
accept_case 'Acceptance record that says RAV is not PASS' 'the Lead acceptance record states a failing, pending, or unresolved' 's/\z/RAV is not PASS until the Lead reviews the release.\n/'
accept_case 'Acceptance record with mechanical PASS and B pending in prose' 'the Lead acceptance record states a failing, pending, or unresolved' 's/\z/RAV mechanical A=PASS; B review pending.\n/'
accept_case 'Acceptance record without an obligation' 'the Lead acceptance record states no result for RP-FILES' 's/^RP-FILES A=PASS\n//m'
accept_case 'Acceptance record with a duplicated obligation' 'the Lead acceptance record states RP-DIST more than once' 's/^(RP-DIST A=PASS\n)/$1$1/m'
accept_case 'Acceptance record with an unknown obligation' 'the Lead acceptance record names the unknown obligation RP-EXTRA' 's/\z/RP-EXTRA A=PASS\n/'
accept_case 'Acceptance record without the overall PASS' 'the Lead acceptance record does not name the package' 's/^Release Artifact Verification: PASS.*\n//m'
accept_case 'Acceptance record with PASS for another candidate and this one only in pending context' 'the Lead acceptance record states a Release Artifact Verification PASS that does not name' "s#^Release Artifact Verification: PASS.*\$#Release Artifact Verification: PASS - $package 9.8.7-rc.0 at 3333333333333333333333333333333333333333\nThis candidate $version at $base_sha with evidence sha256 $evidence_hash is pending.#m"
accept_case 'Acceptance record whose overall PASS does not name this evidence on its line' 'the Lead acceptance record states a Release Artifact Verification PASS that does not name' "s/, evidence sha256 [0-9a-f]{64}\n/\nEvidence sha256 $evidence_hash\n/m"
accept_case 'Acceptance record for another target' "the Lead acceptance record does not name the target $version" "s/$version/9.8.7-rc.0/g"
accept_case 'Acceptance record for a target that only extends this one' "the Lead acceptance record does not name the target $version" "s/ $version / $version.1 /"
accept_case 'Acceptance record for another SHA' "the Lead acceptance record does not name the SHA $base_sha" "s/$base_sha/3333333333333333333333333333333333333333/g"
accept_case 'Acceptance record for another package' "the Lead acceptance record does not name the package $package" 's/maatify\/php-return-target/maatify\/another-package/g'
accept_case 'Acceptance record for other evidence' 'the Lead acceptance record does not name the retained evidence SHA-256' "s/$evidence_hash/4444444444444444444444444444444444444444444444444444444444444444/g"
bind_acceptance "$base_sha"
expect_pass 'Acceptance record with every obligation result and one overall PASS for this evidence'

# Retained evidence is immutable input. Each case changes one fact of an otherwise valid release.
# Changing the evidence without a new acceptance fails on the exact-evidence binding...
use_release "$base_sha"
sed -i.bak '/^\[composer-archive-files\]$/,$ s/^[0-9a-f]\{64\}  README.md$/0000000000000000000000000000000000000000000000000000000000000000  README.md/' "$control/evidence"
expect_failure 'Evidence altered after its acceptance' 'NOT PASS (evidence): the Lead acceptance record does not name the retained evidence SHA-256' \
    "$version" "$base_sha"

# ...so each of the following cases re-binds the acceptance to the altered evidence and reaches the
# structural checks of the evidence itself.
evidence_case() {
    local description=$1 expected=$2
    shift 2
    bind_acceptance "$base_sha"
    expect_failure "$description" "NOT PASS (evidence): $expected" "$@"
}
alter_evidence() { sed -i.bak "$1" "$control/evidence"; }

use_release "$base_sha"
alter_evidence "s/^sha: .*/sha: 2222222222222222222222222222222222222222/"
evidence_case 'Evidence for another SHA' 'the retained evidence sha is "2222222222222222222222222222222222222222"' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^target: .*/target: 9.8.7-rc.0/'
evidence_case 'Evidence for another target' 'the retained evidence target is "9.8.7-rc.0"' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's#^package: .*#package: maatify/another-package#'
evidence_case 'Evidence for another package' 'the retained evidence package is' "$version" "$base_sha"

use_release "$base_sha"
printf 'not evidence\n' > "$control/evidence"
evidence_case 'Malformed evidence' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^release-artifact-evidence: 1$/release-artifact-evidence: 2/'
evidence_case 'Evidence with another schema version' 'the retained evidence has an unsupported schema version' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence '/^release-artifact-evidence: 1$/d'
evidence_case 'Evidence without the schema header' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence '/^composer-archive-sha256: /d'
evidence_case 'Evidence without the Composer archive hash' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^composer-archive-sha256: .*/composer-archive-sha256: not-a-hash/'
evidence_case 'Evidence with a malformed Composer archive hash' 'the retained evidence records no composer-archive-sha256' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^\(target: .*\)$/\1\ntarget: 9.8.7-rc.0/'
evidence_case 'Evidence with a duplicated header key' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence '/^RP-CL-STRUCT A=PASS$/d'
evidence_case 'Evidence without a mechanical result' 'the retained evidence records no mechanical PASS for RP-CL-STRUCT' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^RP-DIST A=PASS$/RP-DIST A=FAIL/'
evidence_case 'Evidence with a failing mechanical result' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence '/^[0-9a-f]\{64\}  llms.txt$/d'
evidence_case 'Evidence without a required file hash' 'the retained git archive evidence has no hash for llms.txt' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence '/^[0-9a-f]\{64\}  src\//d'
evidence_case 'Evidence without runtime files' 'the retained evidence has no runtime file under src' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^\[git-archive-files\]$/[git-archive-files]\n0000000000000000000000000000000000000000000000000000000000000000  README.md/'
evidence_case 'Evidence with a conflicting duplicate path (conflicting hash first)' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^\(\[composer-archive-files\]\)$/\1\n\1/'
evidence_case 'Evidence with a duplicated section' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
php -r '
    $text = file_get_contents($argv[1]);
    [$head, $rest] = explode("[git-archive-files]\n", $text, 2);
    [$git, $composer] = explode("[composer-archive-files]\n", $rest, 2);
    file_put_contents($argv[1], $head . "[composer-archive-files]\n" . $composer . "[git-archive-files]\n" . $git);
' "$control/evidence"
evidence_case 'Evidence with its sections out of order' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
printf 'unexpected extra line\n' >> "$control/evidence"
evidence_case 'Evidence with an unknown line' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^\([0-9a-f]\{64\}\)  README.md$/\1  ..\/README.md/'
evidence_case 'Evidence with a path outside the archive' 'the retained Release Artifact Verification evidence is missing or malformed' "$version" "$base_sha"

# Cross-checks between the two archives and the qualified content: a Git-only change of one file's
# hash is inconsistent, and a change in both sections does not correspond to the qualified SHA.
use_release "$base_sha"
alter_evidence '/^\[git-archive-files\]$/,/^\[composer-archive-files\]$/ s/^[0-9a-f]\{64\}  README.md$/0000000000000000000000000000000000000000000000000000000000000000  README.md/'
evidence_case 'Git-only hash mismatch of a required file' 'the retained evidence lists different hashes for README.md in the Git and Composer archives' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence '/^\[git-archive-files\]$/,/^\[composer-archive-files\]$/ s/^[0-9a-f]\{64\}  src\/Fixture.php$/0000000000000000000000000000000000000000000000000000000000000000  src\/Fixture.php/'
evidence_case 'Git-only hash mismatch of a runtime file' 'the retained evidence lists different runtime files or hashes for the Git and Composer archives' "$version" "$base_sha"

use_release "$base_sha"
alter_evidence 's/^[0-9a-f]\{64\}  README.md$/0000000000000000000000000000000000000000000000000000000000000000  README.md/'
evidence_case 'Both sections altered consistently, not the qualified content' \
    "the retained Git archive evidence does not correspond to the content of the qualified SHA $base_sha" "$version" "$base_sha"

# An altered retained hash is a fault of the evidence, never proof that the published tag changed.
# A moved or unknown local tag, in turn, is only undetermined (above).

# The installed package differs from the retained Composer archive hash while the evidence is valid
# and bound and the qualified content is intact at its source: the channel did not serve it as qualified.
use_release "$base_sha"
printf 'changed\n' >> "$control/package/README.md"
expect_failure 'Installed content changed, qualified content intact' 'NOT PASS (channel): installed content differs' "$version" "$base_sha"

use_release "$base_sha"
rm "$control/package/src/Fixture.php"
expect_failure 'Installed package misses a runtime file' 'NOT PASS (channel): installed package is missing runtime file src/Fixture.php' \
    "$version" "$base_sha"

use_release "$base_sha"
: > "$control/root-symlink"
expect_failure 'Installed package directory is a symbolic link' 'NOT PASS (channel): the installed package directory is a symbolic link' \
    "$version" "$base_sha"
rm "$control/root-symlink"

use_release "$base_sha"
sed -i.bak 's/"installation-source":"dist"/"installation-source":"source"/' "$control/installed.json"
expect_failure 'Source fallback is a channel fault' 'NOT PASS (channel): the Composer evidence does not identify the qualified dist installation' \
    "$version" "$base_sha"

# Metadata alone, even one naming another commit, never proves that the published immutable content is
# faulty, so the tool does not claim a content fault: with the qualified content intact it is a channel fault.
use_release "$base_sha"
sed -i.bak "s/zipball\/$base_sha\",\"reference\":\"$base_sha\"/zipball\/$base_sha\",\"reference\":\"0000000000000000000000000000000000000000\"/" \
    "$control/metadata.json"
expect_failure 'Channel metadata names another reference' 'NOT PASS (channel): the Composer evidence does not identify the qualified dist installation' \
    "$version" "$base_sha"

# A Composer call that fails is a channel fault only when the channel reports the version or its dist
# as not found or not downloadable; a solver or platform failure, or silence, stays undetermined.
use_release "$base_sha"
printf 'Could not find package maatify/php-return-target with version 9.8.7-rc.1.\n' > "$control/show-fail"
expect_failure 'Channel reports the version as not found' 'NOT PASS (channel): Composer could not read the metadata' "$version" "$base_sha"
rm "$control/show-fail"
use_release "$base_sha"
printf 'The "https://api.github.com/zipball/x" file could not be downloaded (HTTP/2 404)\n' > "$control/require-fail"
expect_failure 'Channel reports the dist as not downloadable' 'NOT PASS (channel): Composer could not install' "$version" "$base_sha"
rm "$control/require-fail"
use_release "$base_sha"
printf 'Your requirements could not be resolved to an installable set of packages. php 8.2.0 does not satisfy ^8.4\n' > "$control/require-fail"
expect_failure 'A solver or platform failure is undetermined' 'NOT PASS (undetermined): Composer could not install' "$version" "$base_sha"
rm "$control/require-fail"
use_release "$base_sha"
printf 'unexpected local failure\n' > "$control/show-fail"
expect_failure 'An unclassified Composer failure is undetermined' 'NOT PASS (undetermined): Composer could not read the metadata' "$version" "$base_sha"
rm "$control/show-fail"

# A prohibited directory in the installed tree fails even when it is empty and changes no hash.
use_release "$base_sha"
mkdir "$control/package/docs/.git"
expect_failure 'Empty prohibited directory in the installed tree' 'NOT PASS (channel): installed content differs from the qualified Composer archive: prohibited docs/.git' \
    "$version" "$base_sha"
use_release "$base_sha"
mkdir "$control/package/src/vendor"
expect_failure 'Empty vendor directory below the installed package root' 'NOT PASS (channel): installed content differs from the qualified Composer archive: prohibited src/vendor' \
    "$version" "$base_sha"

# A local tool failure is not a channel fault: it stays undetermined.
use_release "$base_sha"
printf 'Composer could not start\n' > "$control/version"
expect_failure 'Composer version not recorded is undetermined' 'NOT PASS (undetermined): could not record the Composer version' "$version" "$base_sha"

use_release "$base_sha"
printf 'other\n' > "$control/preferred-install"
expect_failure 'Uncontrolled install preference is undetermined' 'NOT PASS (undetermined): the isolated Composer root does not use the controlled configuration' \
    "$version" "$base_sha"

# The evidence that the release artifact verifier itself writes, and an acceptance record bound to it,
# are what the verification consumes.
use_release "$base_sha"
git -C "$repo" checkout -q --detach "$base_sha"
rm -f "$control/evidence"
(cd "$repo" && bash scripts/ci/verify-release-artifact.sh "$version" "$base_sha" "$control/evidence") > /dev/null 2>&1 \
    || { printf 'The release artifact verifier rejected the fixture release\n' >&2; exit 1; }
bind_acceptance "$base_sha"
expect_pass 'Evidence written by the release artifact verifier'
