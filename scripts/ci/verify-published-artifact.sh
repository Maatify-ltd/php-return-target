#!/usr/bin/env bash
# Published Artifact Verification, as described in docs/guides/PUBLISHED_ARTIFACT_VERIFICATION.md.
# Installs the exact published version into a fresh, isolated Composer root and proves that
# Composer installed the dist artifact for the qualified tag, and that every installed file matches
# the hash retained in the qualified Release Artifact Verification evidence for the Composer
# archive. It consumes the retained evidence as immutable input, together with two values taken
# from the Lead's existing acceptance record in the ordinary work record: the SHA-256 of the
# accepted evidence and a reference to that record. The command checks that the evidence file is
# exactly the accepted digest; it never reads, parses, or judges the record, and it cannot prove that
# the acceptance exists. Its PASS is therefore mechanical: PAV is PASS only when the Lead's existing
# acceptance for that evidence digest is recorded with this result (CI Workflow Standard §2.6), and
# a missing or conflicting acceptance means NOT PASS there. It does not re-run Release Artifact
# Verification, re-review the release, or re-qualify the version.
set -euo pipefail

package=maatify/php-return-target

usage() {
    printf 'Usage: %s <exact-version> <qualified-sha> <rav-evidence-file> <accepted-evidence-sha256> <acceptance-reference>\n' "$0" >&2
    exit 2
}

# NOT PASS always records its cause, established only by evidence that was checked first:
#   evidence      the retained RAV evidence is missing, malformed, inconsistent, is not the
#                 evidence digest that the Lead accepted, or does not correspond to the content
#                 of the qualified SHA; or the acceptance inputs are missing or malformed;
#   channel       the evidence is valid and the qualified content is intact at its source, but the
#                 channel did not serve exactly that content: it publishes metadata that does not
#                 identify the qualified dist installation (including a source fallback), or
#                 serves bytes that differ from the retained Composer archive;
#   undetermined  the cause cannot be established here: a missing or different tag in this
#                 checkout, or any failing Composer call, whose output is kept but never read as
#                 evidence of the cause. It stays NOT PASS.
# This command never states that the published immutable content itself is faulty. Metadata and a
# local tag alone cannot show that, and availability is not integrity: a content fault established
# independently, with its own evidence, requires a new exact release (CI Workflow Standard
# 2.6 and 2.7); it is not attributed to Publication State alone.
fail() {
    local cause=$1
    shift
    printf '[published-artifact] NOT PASS (%s): %s\n' "$cause" "$1" >&2
    exit 1
}

[[ $# -eq 5 ]] || usage
version=$1
sha=$2
evidence_file=$3
accepted_digest=$4
acceptance=$5
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]] || usage
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || usage
[[ "$accepted_digest" =~ ^[0-9a-f]{64}$ ]] || usage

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
[[ -f "$evidence_file" && ! -L "$evidence_file" ]] \
    || fail evidence "the retained Release Artifact Verification evidence $evidence_file is missing"
[[ -n "${acceptance//[[:space:]]/}" ]] \
    || fail evidence 'the reference to the Lead acceptance record is empty'

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/consumer" "$work/home"

# The evidence is read once. Its bytes are copied into the isolated work directory and every later
# step uses that copy, so the digest that is checked against the Lead's accepted digest is the digest
# of the bytes that are validated, matched to the Git archive, and compared with the installation. A
# change to the source path during the run cannot move the run to other bytes.
snapshot="$work/retained-evidence"
cp -- "$evidence_file" "$snapshot" || fail evidence "the retained evidence $evidence_file could not be read"

# The evidence file must be exactly the evidence the Lead accepted, and it must be well formed and
# name this exact package, version, and SHA. Both are checked before anything is attributed to the
# channel. The acceptance itself is recorded by the Lead and is not read here.
evidence_digest="$(php -r 'echo hash_file("sha256", $argv[1]);' "$snapshot")"
[[ "$evidence_digest" == "$accepted_digest" ]] \
    || fail evidence "the retained evidence file has sha256 $evidence_digest, not the accepted digest $accepted_digest"
if ! evidence_output="$(php "$script_dir/release-evidence.php" validate "$snapshot" "$package" "$version" "$sha" 2>&1)"; then
    fail evidence "${evidence_output#\[release-evidence\] }"
fi

# This checkout's tag is a local reference: a missing or different tag cannot establish a published
# content fault, so it leaves the cause undetermined.
tag_sha="$(git -C "$repo" rev-parse --verify --quiet "refs/tags/v$version^{commit}")" \
    || fail undetermined "tag v$version is missing from this checkout"
[[ "$tag_sha" == "$sha" ]] || fail undetermined "tag v$version is $tag_sha, not the qualified SHA $sha"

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

# The Git archive evidence must correspond to the content of the qualified SHA itself. A SHA's
# content cannot change, so a mismatch is a fault of the evidence, never of the published content.
mkdir "$work/qualified-archive"
isolated git -C "$qualified" archive "$sha" | tar -xf - -C "$work/qualified-archive" \
    || fail undetermined "could not archive the qualified SHA $sha"
php "$script_dir/release-evidence.php" matches-git "$snapshot" "$work/qualified-archive" \
    || fail evidence "the retained Git archive evidence does not correspond to the content of the qualified SHA $sha"
printf '[published-artifact] the retained Git archive evidence corresponds to the content of %s\n' "$sha"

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
printf '[published-artifact] retained evidence: %s (sha256 %s, the snapshot used for every check)\n' "$evidence_file" \
    "$(php -r 'echo hash_file("sha256", $argv[1]);' "$snapshot")"
printf '[published-artifact] accepted evidence digest: %s; Lead acceptance reference: %s\n' "$accepted_digest" "$acceptance"
composer_version="$(composer_isolated --version 2>/dev/null | grep -m1 '^Composer version' || true)"
[[ -n "$composer_version" ]] || fail undetermined 'could not record the Composer version'
printf '[published-artifact] %s\n' "$composer_version"

preferred_install="$(composer_isolated config preferred-install)" \
    || fail undetermined 'could not read the effective Composer configuration'
vendor_dir="$(composer_isolated config vendor-dir)" || fail undetermined 'could not read the effective Composer configuration'
printf '[published-artifact] effective config: preferred-install=%s vendor-dir=%s repository=https://repo.packagist.org\n' \
    "$preferred_install" "$vendor_dir"
[[ "$preferred_install" == dist && "$vendor_dir" == vendor ]] \
    || fail undetermined 'the isolated Composer root does not use the controlled configuration'

# A failing Composer call is never attributed to the channel from its output. Error prose cannot
# identify the request, the version, or the reason: a message about another version, a local
# executable, a DNS failure, or a solver or platform problem all read alike. The cause stays
# undetermined with the log kept; the Lead may settle it in the ordinary work record from evidence,
# without requalification. Confirmed failures remain channel faults below: metadata that does not
# identify the qualified dist installation, a source fallback, and installed bytes that differ.
composer_call_failed() {
    local message=$1 log=$2
    cat "$log" >&2
    fail undetermined "$message; the output is kept and does not establish the cause"
}
composer_isolated show --all --format=json "$package" "$version" > "$work/metadata.json" 2> "$work/show.err" \
    || composer_call_failed "Composer could not read the metadata of $package $version" "$work/show.err"
composer_isolated require "$package:$version$stability_flag" --prefer-install=dist --no-progress > "$work/require.out" 2>&1 \
    || composer_call_failed "Composer could not install $package $version" "$work/require.out"

# Metadata that does not identify the qualified dist installation, including a published reference
# other than the qualified SHA, is a channel fault: the qualified content is intact at its source.
if ! metadata_output="$(php "$script_dir/check-published-artifact-evidence.php" \
    "$work/metadata.json" "$work/consumer/vendor/composer/installed.json" "$work/consumer/composer.lock" \
    "$package" "$version" "$sha" "$work/consumer/vendor/$package" 2>&1)"; then
    printf '%s\n' "$metadata_output" >&2
    fail channel 'the Composer evidence does not identify the qualified dist installation'
fi
printf '%s\n' "$metadata_output"

installed="$work/consumer/vendor/$package"

# The evidence is valid and the qualified content is intact at its source (checked above), so an
# installed package that differs from it was not served exactly as qualified: a channel fault.
installed_fault() {
    fail channel "$1; the qualified content is intact at its source"
}

[[ ! -L "$installed" && -d "$installed" ]] || installed_fault 'the installed package directory is a symbolic link or missing'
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
[[ "$runtime_files" -gt 0 ]] || fail evidence "the qualified SHA has no runtime files under src"
[[ ! -e "$installed/vendor" ]] || installed_fault 'installed package bundles a vendor directory'
[[ ! -e "$installed/composer.lock" ]] || installed_fault 'installed package bundles composer.lock'

# Every installed file, no more and no less, must match its hash in the qualified Composer archive
# retained by Release Artifact Verification. A symbolic link or special file matches nothing.
set +e
compare_output="$(php "$script_dir/release-evidence.php" compare "$snapshot" "$package" "$version" "$sha" "$installed" 2>&1)"
compare_status=$?
set -e
case "$compare_status" in
    0) printf '%s\n' "$compare_output" ;;
    1) fail evidence "${compare_output#\[release-evidence\] }" ;;
    3) installed_fault "installed content differs from the qualified Composer archive: ${compare_output#*archive: }" ;;
    *) fail undetermined "the retained evidence could not be compared: $compare_output" ;;
esac

printf '[published-artifact] PASS (mechanical): %s %s installed from dist at %s\n' "$package" "$version" "$sha"
printf '[published-artifact] This is the mechanical result only. Published Artifact Verification is PASS when the Lead'"'"'s existing acceptance (%s) of evidence sha256 %s is recorded with this result; a missing or conflicting acceptance there means NOT PASS.\n' "$acceptance" "$accepted_digest"
