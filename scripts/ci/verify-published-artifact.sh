#!/usr/bin/env bash
# Published Artifact Verification, as described in docs/guides/PUBLISHED_ARTIFACT_VERIFICATION.md.
# Installs the exact published version into a fresh, isolated Composer root and proves that
# Composer installed the dist artifact for the qualified tag, that its content matches the tag, and
# that the archives of the qualified SHA meet the qualification contract recorded at that SHA.
set -euo pipefail

package=maatify/php-return-target

usage() {
    printf 'Usage: %s <exact-version> <qualified-sha>\n' "$0" >&2
    exit 2
}

fail() {
    printf '[published-artifact] FAIL: %s\n' "$1" >&2
    exit 1
}

[[ $# -eq 2 ]] || usage
version=$1
sha=$2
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
repo="$(git -C "$script_dir" rev-parse --show-toplevel)" || fail "$script_dir is not inside a Git checkout"
tag_sha="$(git -C "$repo" rev-parse --verify --quiet "refs/tags/v$version^{commit}")" \
    || fail "tag v$version is missing from this checkout"
[[ "$tag_sha" == "$sha" ]] || fail "tag v$version is $tag_sha, not the qualified SHA $sha"

# The content comparison needs a diff that compares file types without following symbolic links.
diff --no-dereference /dev/null /dev/null >/dev/null 2>&1 \
    || fail 'diff does not support --no-dereference; use GNU diffutils 3.3 or later, or the macOS diff'

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/expected" "$work/consumer" "$work/home"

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
# Export rules committed in the tree still apply. The same clone runs the qualification contract.
qualified="$work/qualified"
# --template= keeps a compiled-in template directory, such as one with info/attributes, out of the
# clone. --update-shallow lets a shallow calling checkout, such as a CI checkout, provide the SHA.
{ isolated git init --quiet --template= "$qualified" \
    && isolated git -C "$qualified" fetch --quiet --no-tags --update-shallow "$repo" "$sha" \
    && isolated git -C "$qualified" checkout --quiet --detach "$sha"; } \
    || fail "could not clone the qualified SHA $sha into an isolated checkout; run from a checkout owned by the current user"
[[ "$(isolated git -C "$qualified" rev-parse --verify 'HEAD^{commit}')" == "$sha" ]] \
    || fail "the isolated clone is not at the qualified SHA $sha"
isolated git -C "$qualified" archive "$sha" | tar -xf - -C "$work/expected" \
    || fail "could not archive $sha from the isolated checkout"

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
composer_version="$(composer_isolated --version 2>/dev/null | grep -m1 '^Composer version' || true)"
[[ -n "$composer_version" ]] || fail 'could not record the Composer version'
printf '[published-artifact] %s\n' "$composer_version"

preferred_install="$(composer_isolated config preferred-install)" \
    || fail 'could not read the effective Composer configuration'
vendor_dir="$(composer_isolated config vendor-dir)" || fail 'could not read the effective Composer configuration'
printf '[published-artifact] effective config: preferred-install=%s vendor-dir=%s repository=https://repo.packagist.org\n' \
    "$preferred_install" "$vendor_dir"
[[ "$preferred_install" == dist && "$vendor_dir" == vendor ]] \
    || fail 'the isolated Composer root does not use the controlled configuration'

composer_isolated show --all --format=json "$package" "$version" > "$work/metadata.json" \
    || fail "the channel does not resolve $package $version"
composer_isolated require "$package:$version$stability_flag" --prefer-install=dist --no-progress \
    || fail "Composer could not install $package $version"

php "$script_dir/check-published-artifact-evidence.php" \
    "$work/metadata.json" "$work/consumer/vendor/composer/installed.json" "$work/consumer/composer.lock" \
    "$package" "$version" "$sha" "$work/consumer/vendor/$package" \
    || fail 'the Composer evidence does not identify the qualified dist installation'

installed="$work/consumer/vendor/$package"
# --no-dereference compares file types too, so a symbolic link cannot stand in for a file.
diff --no-dereference -qr "$work/expected" "$installed" || fail "installed content differs from the archive of $sha"
for file in composer.json README.md LICENSE CHANGELOG.md SECURITY.md \
    RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md \
    examples/basic_usage.php llms.txt; do
    [[ -f "$installed/$file" ]] || fail "installed package is missing $file"
done
# The archive comparison cannot see files that export rules drop from both sides, so check the
# runtime sources against the tag's tree directly.
runtime_files=0
while IFS= read -r file; do
    [[ -f "$installed/$file" ]] || fail "installed package is missing runtime file $file"
    runtime_files=$((runtime_files + 1))
done < <(isolated git -C "$qualified" ls-tree -r --name-only "$sha" -- src)
[[ "$runtime_files" -gt 0 ]] || fail "the tag has no runtime files under src"
[[ ! -e "$installed/vendor" ]] || fail 'installed package bundles a vendor directory'
[[ ! -e "$installed/composer.lock" ]] || fail 'installed package bundles composer.lock'

printf '[published-artifact] installed content matches the archive of %s (%s files)\n' \
    "$sha" "$(find "$installed" -type f | wc -l | tr -d ' ')"
# The installed bytes equal the archive of $sha from the isolated clone, so the qualification
# contract recorded at $sha applies to them. Run that SHA's own release artifact verifier in the
# same clone, so each release is held to its own contract rather than to the one in this checkout.
[[ -f "$qualified/scripts/ci/verify-release-artifact.sh" ]] \
    || fail "$sha records no scripts/ci/verify-release-artifact.sh qualification verifier"
# 1.0.0-rc.3 predates the target argument: its verifier names its own target.
if [[ "$version" == 1.0.0-rc.3 ]]; then
    verifier_args=("$sha")
else
    verifier_args=("$version" "$sha")
fi
(cd "$qualified" && isolated bash scripts/ci/verify-release-artifact.sh "${verifier_args[@]}") \
    || fail "the archives of $sha do not meet the qualification contract recorded at $sha"
printf '[published-artifact] the archives of %s meet the qualification contract recorded at %s\n' "$sha" "$sha"

printf '[published-artifact] PASS: %s %s installed from dist at %s\n' "$package" "$version" "$sha"
