#!/usr/bin/env bash
# Published Artifact Verification, as described in docs/guides/PUBLISHED_ARTIFACT_VERIFICATION.md.
# Installs the exact published version into a fresh, isolated Composer root and proves that
# Composer installed the dist artifact for the qualified tag, and that every installed file matches
# the hash retained in the qualified Release Artifact Verification evidence for the Composer
# archive. It consumes that evidence and the Lead's acceptance reference as immutable input. It does
# not re-run Release Artifact Verification, re-review the release, or re-qualify the version.
set -euo pipefail

package=maatify/php-return-target

usage() {
    printf 'Usage: %s <exact-version> <qualified-sha> <rav-evidence-file> <lead-acceptance-reference>\n' "$0" >&2
    exit 2
}

# NOT PASS always records its cause: `evidence` (the retained RAV input is missing, incomplete, or
# for another target), `channel` (the distribution channel failed to serve the qualified content),
# `content` (the published immutable content no longer matches the retained evidence), or
# `undetermined` (the cause cannot be established, which stays NOT PASS).
fail() {
    local cause=$1
    shift
    printf '[published-artifact] NOT PASS (%s): %s\n' "$cause" "$1" >&2
    exit 1
}

[[ $# -eq 4 ]] || usage
version=$1
sha=$2
evidence_file=$3
acceptance=$4
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]] || usage
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || usage

case "$version" in
    *-alpha.*) stability_flag=@alpha ;;
    *-beta.*) stability_flag=@beta ;;
    *-rc.*) stability_flag=@RC ;;
    *) stability_flag= ;;
esac

# Read Git objects and references as they are, as the historical verifier does: no inherited
# repository context and no replacement objects.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
unset GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1
# GNU tar reads default options from TAR_OPTIONS, such as --exclude, which could hide files.
unset TAR_OPTIONS

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo="$(git -C "$script_dir" rev-parse --show-toplevel)" || fail undetermined "$script_dir is not inside a Git checkout"
tag_sha="$(git -C "$repo" rev-parse --verify --quiet "refs/tags/v$version^{commit}")" \
    || fail content "tag v$version is missing from this checkout"
[[ "$tag_sha" == "$sha" ]] || fail content "tag v$version is $tag_sha, not the qualified SHA $sha"
[[ -f "$evidence_file" ]] || fail evidence "the retained Release Artifact Verification evidence $evidence_file is missing"
[[ -n "${acceptance//[[:space:]]/}" ]] || fail evidence 'the reference to the Lead acceptance of the Release Artifact Verification is empty'

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/consumer" "$work/home"

# Every tool runs from an empty environment with an isolated home, so inherited variables such as
# COMPOSER, COMPOSER_VENDOR_DIR, COMPOSER_AUTH, proxy settings, or Git configuration cannot change
# the manifest, the install path, repository resolution, the install mode, or the reference.
isolated() {
    env -i PATH="$PATH" HOME="$work/home" \
        GIT_NO_REPLACE_OBJECTS=1 GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1 \
        COMPOSER_HOME="$work/composer-home" COMPOSER_CACHE_DIR="$work/cache" "$@"
}

# Build the reference from a fresh clone of the qualified SHA, not from this checkout: local Git
# configuration, .git/info/attributes, or system-wide gitattributes could otherwise drop files from
# the reference archive. GIT_ATTR_NOSYSTEM is separate from GIT_CONFIG_NOSYSTEM, so both are set.
# Export rules committed in the tree still apply.
qualified="$work/qualified"
# --template= keeps a compiled-in template directory, such as one with info/attributes, out of the
# clone. --update-shallow lets a shallow calling checkout, such as a CI checkout, provide the SHA.
{ isolated git init --quiet --template= "$qualified" \
    && isolated git -C "$qualified" fetch --quiet --no-tags --update-shallow "$repo" "$sha" \
    && isolated git -C "$qualified" checkout --quiet --detach "$sha"; } \
    || fail undetermined "could not clone the qualified SHA $sha into an isolated checkout; run from a checkout owned by the current user"
[[ "$(isolated git -C "$qualified" rev-parse --verify 'HEAD^{commit}')" == "$sha" ]] \
    || fail undetermined "the isolated clone is not at the qualified SHA $sha"

# Pin the channel and the install preference in the fresh root instead of inheriting them.
cat > "$work/consumer/composer.json" <<'JSON'
{
    "minimum-stability": "stable",
    "repositories": [
        {"packagist.org": false},
        {"type": "composer", "url": "https://repo.packagist.org"}
    ],
    "config": {
        "allow-plugins": false,
        "preferred-install": "dist",
        "vendor-dir": "vendor"
    }
}
JSON

composer_isolated() {
    isolated composer --no-plugins --no-scripts --no-interaction --working-dir="$work/consumer" "$@"
}

printf '[published-artifact] package %s, version %s, qualified SHA %s\n' "$package" "$version" "$sha"
printf '[published-artifact] retained evidence: %s (sha256 %s)\n' "$evidence_file" \
    "$(php -r 'echo hash_file("sha256", $argv[1]);' "$evidence_file")"
printf '[published-artifact] Lead acceptance reference: %s\n' "$acceptance"
composer_version="$(composer_isolated --version 2>/dev/null | grep -m1 '^Composer version' || true)"
[[ -n "$composer_version" ]] || fail channel 'could not record the Composer version'
printf '[published-artifact] %s\n' "$composer_version"

preferred_install="$(composer_isolated config preferred-install)" \
    || fail channel 'could not read the effective Composer configuration'
vendor_dir="$(composer_isolated config vendor-dir)" || fail channel 'could not read the effective Composer configuration'
printf '[published-artifact] effective config: preferred-install=%s vendor-dir=%s repository=https://repo.packagist.org\n' \
    "$preferred_install" "$vendor_dir"
[[ "$preferred_install" == dist && "$vendor_dir" == vendor ]] \
    || fail channel 'the isolated Composer root does not use the controlled configuration'

composer_isolated show --all --format=json "$package" "$version" > "$work/metadata.json" \
    || fail channel "the channel does not resolve $package $version"
composer_isolated require "$package:$version$stability_flag" --prefer-install=dist --no-progress \
    || fail channel "Composer could not install $package $version"

php "$script_dir/check-published-artifact-evidence.php" \
    "$work/metadata.json" "$work/consumer/vendor/composer/installed.json" "$work/consumer/composer.lock" \
    "$package" "$version" "$sha" "$work/consumer/vendor/$package" \
    || fail channel 'the Composer evidence does not identify the qualified dist installation'

installed="$work/consumer/vendor/$package"

# The installed package differs from what was qualified. When the qualified content still matches
# the retained evidence at its source, the channel served the wrong content; when it does not, the
# published immutable content changed; when the evidence cannot say, the cause stays undetermined.
installed_fault() {
    local message=$1
    mkdir "$work/qualified-archive"
    if isolated git -C "$qualified" archive "$sha" | tar -xf - -C "$work/qualified-archive" 2>/dev/null; then
        if php "$script_dir/release-evidence.php" matches-git "$evidence_file" "$work/qualified-archive"; then
            fail channel "$message; the qualified content is intact at the tag"
        fi
        fail content "$message; the tag's content no longer matches the retained evidence"
    fi
    fail undetermined "$message"
}

for file in composer.json README.md LICENSE CHANGELOG.md SECURITY.md \
    RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md \
    examples/basic_usage.php llms.txt; do
    [[ -f "$installed/$file" ]] || installed_fault "installed package is missing $file"
done
# Export rules can drop files from both sides, so check the runtime sources against the tag's tree.
runtime_files=0
while IFS= read -r file; do
    [[ -f "$installed/$file" ]] || installed_fault "installed package is missing runtime file $file"
    runtime_files=$((runtime_files + 1))
done < <(isolated git -C "$qualified" ls-tree -r --name-only "$sha" -- src)
[[ "$runtime_files" -gt 0 ]] || fail content "the tag has no runtime files under src"
[[ ! -e "$installed/vendor" ]] || installed_fault 'installed package bundles a vendor directory'
[[ ! -e "$installed/composer.lock" ]] || installed_fault 'installed package bundles composer.lock'

# Every installed file, no more and no less, must match its hash in the qualified Composer archive
# retained by Release Artifact Verification. A symbolic link or special file matches nothing.
set +e
compare_output="$(php "$script_dir/release-evidence.php" compare "$evidence_file" "$package" "$version" "$sha" "$installed" 2>&1)"
compare_status=$?
set -e
case "$compare_status" in
    0) printf '%s\n' "$compare_output" ;;
    1) fail evidence "${compare_output#\[release-evidence\] }" ;;
    3) installed_fault "installed content differs from the qualified Composer archive: ${compare_output#*archive: }" ;;
    *) fail undetermined "the retained evidence could not be compared: $compare_output" ;;
esac

printf '[published-artifact] PASS: %s %s installed from dist at %s\n' "$package" "$version" "$sha"
