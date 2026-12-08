#!/usr/bin/env bash
set -euo pipefail

if [[ ( $# != 2 && $# != 3 ) || ! $1 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-rc\.(0|[1-9][0-9]*)$ ||
    ! $2 =~ ^[0-9a-f]{40}$ ]]; then
    echo 'Usage: verify-release-artifact.sh <exact-rc> <candidate-sha> [<evidence-file>]' >&2
    exit 1
fi

target=$1
sha=$2
evidence_file=${3:-}

# Read Git objects and references as they are, as the historical verifier does: no inherited
# repository context and no replacement objects.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
unset GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1
# Build the archives from Git's own defaults: no global or system configuration, no system or
# user gitattributes (including ~/.config/git/attributes), no configuration passed through the
# environment, and no template directory, so local settings cannot shape what is qualified.
unset GIT_CONFIG_PARAMETERS
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.attributesFile GIT_CONFIG_VALUE_0=/dev/null
# GNU tar reads default options from TAR_OPTIONS, such as --exclude, which could hide files.
unset TAR_OPTIONS

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# Without global configuration, safe.directory cannot be set, so Git accepts only a checkout
# owned by the current user.
root="$(git -C "$script_dir" rev-parse --show-toplevel)" || {
    echo 'The verifier must run from a Git checkout owned by the current user.' >&2
    exit 1
}
if [[ "$(git -C "$root" rev-parse --verify "$sha^{commit}")" != "$sha" ]]; then
    echo "Expected the SHA of a candidate commit: $sha" >&2
    exit 1
fi

# The result belongs to the candidate's own verification contract, so this verifier, the
# presentation checker, and the evidence helper it runs must be byte-identical to the candidate's copies. The checks below
# hash the files at scripts/ci, so the running verifier must be that file, not a copy elsewhere. The
# evidence helper is part of the same contract, because it writes the retained hashes.
if [[ "$script_dir" != "$(cd "$root/scripts/ci" 2>/dev/null && pwd -P)" ]]; then
    echo 'Run scripts/ci/verify-release-artifact.sh from the candidate checkout itself, not a copy elsewhere.' >&2
    exit 1
fi
for input in scripts/ci/verify-release-artifact.sh scripts/ci/check-release-artifact-presentation.php \
    scripts/ci/release-evidence.php; do
    candidate_blob="$(git -C "$root" rev-parse --verify --quiet "$sha:$input")" || {
        echo "Candidate $sha has no $input; it cannot be verified under its own contract." >&2
        exit 1
    }
    if [[ "$(git -C "$root" hash-object --no-filters -- "$root/$input")" != "$candidate_blob" ]]; then
        echo "$input in this checkout differs from candidate $sha; run the verifier from a checkout of $sha." >&2
        exit 1
    fi
done

work="$(mktemp -d)"
finish() {
    local status=$?
    rm -rf "$work"
    printf '[release-artifact] target=%s sha=%s exit=%s\n' "$target" "$sha" "$status"
}
trap finish EXIT

git init --quiet --template= "$work/source"
git -C "$work/source" fetch --quiet --no-tags --update-shallow "$root" "$sha"
git -C "$work/source" checkout --quiet --detach "$sha"
git -C "$work/source" archive --format=tar "$sha" > "$work/git.tar"
composer --no-plugins --no-scripts --working-dir="$work/source" archive --format=tar --dir="$work" --file=composer

check_presentation() {
    local format=$1 artifact=$2 expected_headings headings target_headings
    if ! grep -Fxq "**Release artifact target — \`$target\` (Release Candidate)**" "$artifact/README.md" ||
        ! grep -Fq "At qualification, \`$target\` is unpublished." "$artifact/README.md" ||
        ! grep -Fxq "composer require maatify/php-return-target:$target@RC" "$artifact/README.md"; then
        echo "$format archive README does not declare the exact unpublished RC and its install target." >&2
        return 1
    fi
    expected_headings="$(printf '## [Unreleased]\n## [%s]' "$target")"
    headings="$(awk '/^## \[/ { print; if (++headings == 2) exit }' "$artifact/CHANGELOG.md")"
    target_headings="$(grep -F "## [$target]" "$artifact/CHANGELOG.md" || true)"
    if [[ "$headings" != "$expected_headings" || "$target_headings" != "## [$target]" ]]; then
        echo "$format archive CHANGELOG does not contain a unique undated RC directly below Unreleased." >&2
        return 1
    fi
    if ! grep -Fxq "Release artifact target: \`$target\` (Release Candidate)." "$artifact/SECURITY.md" ||
        ! grep -Fxq 'No Stable release or Stable support line exists.' "$artifact/SECURITY.md"; then
        echo "$format archive SECURITY does not declare the exact RC and absence of Stable support." >&2
        return 1
    fi
    php "$script_dir/check-release-artifact-presentation.php" "$artifact/README.md" "$artifact/SECURITY.md" "$target" "$format" ||
        return 1
}

presentation_failed=0
for format in git composer; do
    artifact="$work/$format"
    mkdir "$artifact"
    tar -xf "$work/$format.tar" -C "$artifact"
    if ! diff -qr "$work/source/src" "$artifact/src"; then
        printf '%s archive runtime tree differs from candidate %s\n' "$format" "$sha" >&2
        exit 1
    fi
    for file in composer.json README.md CHANGELOG.md SECURITY.md LICENSE llms.txt \
        RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md examples/basic_usage.php; do
        test -f "$artifact/$file" || { echo "$format archive missing $file" >&2; exit 1; }
        cmp "$work/source/$file" "$artifact/$file"
    done
    unexpected="$(find "$artifact" \( -name vendor -o -name composer.lock -o -name .git \
        -o -name .idea -o -name .env -o -name '.env.*' -o -name auth.json -o -name '*.pem' -o -name '*.key' \) -print)"
    test -z "$unexpected" || { printf '%s archive has unexpected files:\n%s\n' "$format" "$unexpected" >&2; exit 1; }
    php -r '
        $manifest = json_decode(file_get_contents($argv[1]), true, flags: JSON_THROW_ON_ERROR);
        exit(($manifest["name"] ?? null) === "maatify/php-return-target" ? 0 : 1);
    ' "$artifact/composer.json"

    if check_presentation "$format" "$artifact"; then
        printf '[release-artifact] %s archive passed structural checks\n' "$format"
    else
        presentation_failed=1
    fi
done

# Each archive reports its own presentation result before the verifier decides.
test "$presentation_failed" = 0

# Retain the identity and the hashes that Published Artifact Verification consumes: both archives,
# and every file of each. The evidence is written only after every mechanical check passed.
file_hash() { php -r 'echo hash_file("sha256", $argv[1]);' "$1"; }
evidence="$work/evidence"
{
    printf 'release-artifact-evidence: 1\n'
    printf 'package: maatify/php-return-target\n'
    printf 'target: %s\n' "$target"
    printf 'sha: %s\n' "$sha"
    printf 'git-archive-sha256: %s\n' "$(file_hash "$work/git.tar")"
    printf 'composer-archive-sha256: %s\n' "$(file_hash "$work/composer.tar")"
    printf '[git-archive-files]\n'
    php "$script_dir/release-evidence.php" manifest "$work/git"
    printf '[composer-archive-files]\n'
    php "$script_dir/release-evidence.php" manifest "$work/composer"
} > "$evidence"
printf '[release-artifact] evidence: target=%s sha=%s git-archive-sha256=%s composer-archive-sha256=%s\n' \
    "$target" "$sha" "$(file_hash "$work/git.tar")" "$(file_hash "$work/composer.tar")"
if [[ -n "$evidence_file" ]]; then
    cp "$evidence" "$evidence_file"
    printf '[release-artifact] evidence file written: %s (sha256 %s)\n' "$evidence_file" "$(file_hash "$evidence")"
fi

# Coverage of the release presentation obligations. This verifier establishes only the mechanical
# components. Every B component, and each B-only obligation, is the Lead's review of the complete
# raw files and evidence; this output is not that judgment.
for obligation in RP-MANIFEST RP-FILES RP-DIST RP-CL-STRUCT; do
    printf '[release-artifact] %s A=PASS (A-only; no semantic verdict required)\n' "$obligation"
done
for obligation in RP-ID-TARGET RP-INSTALL RP-SEC-LIFECYCLE; do
    printf '[release-artifact] %s A=PASS B=LEAD-REVIEW-REQUIRED\n' "$obligation"
done
for obligation in RP-NO-FALSE-PUB RP-TIME-SCOPE RP-CL-SEMANTIC; do
    printf '[release-artifact] %s B=LEAD-REVIEW-REQUIRED (no mechanical verdict)\n' "$obligation"
done
printf '[release-artifact] mechanical components PASS; Release Artifact Verification is not PASS until the Lead records the semantic review\n'
