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
# A failed attempt must never leave evidence that looks like a success, and a previous result must
# not be overwritten silently: the output path must not exist, and it is written only at the end.
if [[ -n "$evidence_file" ]]; then
    if [[ -e "$evidence_file" || -L "$evidence_file" ]]; then
        echo "The evidence file $evidence_file already exists; choose a new path." >&2
        exit 1
    fi
    [[ -d "$(dirname "$evidence_file")" ]] || { echo "The directory of $evidence_file does not exist." >&2; exit 1; }
fi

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
# The file that Bash is actually running, which can be a saved copy beside the canonical verifier, is
# the one whose bytes must equal the candidate's verifier. Hashing only the canonical path would let a
# modified copy in the same directory run while the canonical file passes.
invoked="$script_dir/$(basename "${BASH_SOURCE[0]}")"
for input in scripts/ci/verify-release-artifact.sh scripts/ci/check-release-artifact-presentation.php \
    scripts/ci/release-evidence.php; do
    candidate_blob="$(git -C "$root" rev-parse --verify --quiet "$sha:$input")" || {
        echo "Candidate $sha has no $input; it cannot be verified under its own contract." >&2
        exit 1
    }
    checked="$root/$input"
    if [[ "$input" == scripts/ci/verify-release-artifact.sh ]]; then
        [[ "$(git -C "$root" hash-object --no-filters -- "$checked")" == "$candidate_blob" ]] || {
            echo "$input in this checkout differs from candidate $sha; run the verifier from a checkout of $sha." >&2
            exit 1
        }
        checked="$invoked"
    fi
    if [[ "$(git -C "$root" hash-object --no-filters -- "$checked")" != "$candidate_blob" ]]; then
        echo "$input in this checkout differs from candidate $sha; run the verifier from a checkout of $sha." >&2
        exit 1
    fi
done

work="$(mktemp -d)"
stage=''
finish() {
    local status=$?
    # Only the private staging file of this run is removed here; a destination is never touched.
    [[ -z "$stage" ]] || rm -f -- "$stage"
    rm -rf "$work"
    printf '[release-artifact] target=%s sha=%s exit=%s\n' "$target" "$sha" "$status"
}
trap finish EXIT

git init --quiet --template= "$work/source"
git -C "$work/source" fetch --quiet --no-tags --update-shallow "$root" "$sha"
git -C "$work/source" checkout --quiet --detach "$sha"
git -C "$work/source" archive --format=tar "$sha" > "$work/git.tar"
# Composer runs from an empty environment with an isolated home, so inherited variables such as
# COMPOSER, COMPOSER_HOME, COMPOSER_AUTH, or proxy settings cannot change the archive.
mkdir "$work/home"
env -i PATH="$PATH" HOME="$work/home" COMPOSER_HOME="$work/composer-home" COMPOSER_CACHE_DIR="$work/cache" \
    GIT_NO_REPLACE_OBJECTS=1 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1 \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.attributesFile GIT_CONFIG_VALUE_0=/dev/null \
    composer --no-plugins --no-scripts --no-interaction --working-dir="$work/source" archive --format=tar --dir="$work" --file=composer

# The development tooling is declared by the candidate commit itself, not by the checkout's mutable
# manifest: the checker reads this exact blob and binds its parser to it.
git -C "$root" cat-file blob "$sha:composer.json" > "$work/candidate-composer.json" || {
    echo "Candidate $sha has no composer.json." >&2
    exit 1
}

check_presentation() {
    local format=$1 artifact=$2
    # The mechanical (A) facts only: the exact target, install, and lifecycle lines, and the real
    # undated target section of the changelog, read outside fenced code. Wording is the Lead's (B).
    php "$script_dir/check-release-artifact-presentation.php" \
        "$artifact/README.md" "$artifact/SECURITY.md" "$artifact/CHANGELOG.md" "$target" "$format" \
        "$work/candidate-composer.json" ||
        return 1
}

presentation_failed=0
for format in git composer; do
    artifact="$work/$format"
    mkdir "$artifact"
    tar -xf "$work/$format.tar" -C "$artifact"
    # --no-dereference compares a symbolic link as a link, so a link can never stand in for a file.
    if ! diff -qr --no-dereference "$work/source/src" "$artifact/src"; then
        printf '%s archive runtime tree differs from candidate %s\n' "$format" "$sha" >&2
        exit 1
    fi
    for file in composer.json README.md CHANGELOG.md SECURITY.md LICENSE llms.txt \
        RETURN_TARGET_PACKAGE_REFERENCE.md docs/guides/USAGE_GUIDE.md examples/basic_usage.php; do
        if [[ -L "$artifact/$file" || ! -f "$artifact/$file" ]]; then
            echo "$format archive is missing the regular file $file" >&2
            exit 1
        fi
        cmp "$work/source/$file" "$artifact/$file"
    done
    # One prohibited-path list for the archive, the evidence, and Published Artifact Verification;
    # directories count even when they are empty.
    unexpected="$(php "$script_dir/release-evidence.php" prohibited "$artifact")" \
        || { echo "$format archive entries could not be listed" >&2; exit 1; }
    test -z "$unexpected" || { printf '%s archive has unexpected files:\n%s\n' "$format" "$unexpected" >&2; exit 1; }
    # The identity is the package name; a committed `version` would contradict the release tag.
    php -r '
        $manifest = json_decode(file_get_contents($argv[1]), true, flags: JSON_THROW_ON_ERROR);
        exit(($manifest["name"] ?? null) === "maatify/php-return-target" && !array_key_exists("version", $manifest) ? 0 : 1);
    ' "$artifact/composer.json" || { echo "$format archive composer.json has a wrong package name or a committed version" >&2; exit 1; }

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
# Each manifest fails closed on a symbolic link, special file, or unreadable file, so it is captured
# on its own: a failure inside a group that is part of a `||` list would not stop the script.
git_files="$(php "$script_dir/release-evidence.php" manifest "$work/git")" \
    || { echo 'The Git archive file hashes could not be retained; no evidence is written.' >&2; exit 1; }
composer_files="$(php "$script_dir/release-evidence.php" manifest "$work/composer")" \
    || { echo 'The Composer archive file hashes could not be retained; no evidence is written.' >&2; exit 1; }
evidence="$work/evidence"
{
    printf 'release-artifact-evidence: 1\n'
    printf 'package: maatify/php-return-target\n'
    printf 'target: %s\n' "$target"
    printf 'sha: %s\n' "$sha"
    printf 'git-archive-sha256: %s\n' "$(file_hash "$work/git.tar")"
    printf 'composer-archive-sha256: %s\n' "$(file_hash "$work/composer.tar")"
    printf '[mechanical-results]\n'
    for obligation in RP-MANIFEST RP-FILES RP-DIST RP-CL-STRUCT RP-ID-TARGET RP-INSTALL RP-SEC-LIFECYCLE; do
        printf '%s A=PASS\n' "$obligation"
    done
    printf '[git-archive-files]\n%s\n' "$git_files"
    printf '[composer-archive-files]\n%s\n' "$composer_files"
} > "$evidence"
# The evidence must be accepted by the same reader that later consumes it, before it is written or
# reported: an archive that cannot be represented is not a mechanical PASS.
php "$script_dir/release-evidence.php" validate "$evidence" maatify/php-return-target "$target" "$sha" \
    || { echo 'The retained evidence does not validate; no evidence is written and there is no mechanical PASS.' >&2; exit 1; }
printf '[release-artifact] evidence: target=%s sha=%s git-archive-sha256=%s composer-archive-sha256=%s\n' \
    "$target" "$sha" "$(file_hash "$work/git.tar")" "$(file_hash "$work/composer.tar")"
if [[ -n "$evidence_file" ]]; then
    # The evidence is completed and verified in a private staging file beside the destination, and only
    # then published under its final name with an atomic no-clobber link. A write that fails part-way
    # leaves a staging file that this command created and removes, never a short file at the final
    # path; a destination that exists, or appears during the run, is never overwritten or removed.
    expected_hash="$(file_hash "$evidence")"
    stage="$(dirname "$evidence_file")/.$(basename "$evidence_file").$$.partial"
    if ! ( set -o noclobber; cat "$evidence" > "$stage" ) 2>/dev/null; then
        rm -f -- "$stage"
        stage=''
        echo "The evidence file $evidence_file could not be written completely; nothing was published and there is no mechanical PASS." >&2
        exit 1
    fi
    if [[ "$(file_hash "$stage")" != "$expected_hash" ]]; then
        echo "The staged evidence for $evidence_file does not hold the evidence of this run; nothing was published and there is no mechanical PASS." >&2
        exit 1
    fi
    if ! ln -- "$stage" "$evidence_file" 2>/dev/null; then
        echo "The evidence file $evidence_file could not be created without overwriting; nothing was published and there is no mechanical PASS." >&2
        exit 1
    fi
    rm -f -- "$stage"
    stage=''
    if [[ "$(file_hash "$evidence_file")" != "$expected_hash" ]]; then
        rm -f -- "$evidence_file"
        echo "The evidence file $evidence_file does not hold the evidence of this run; it was removed and there is no mechanical PASS." >&2
        exit 1
    fi
    printf '[release-artifact] evidence file written: %s (sha256 %s)\n' "$evidence_file" "$expected_hash"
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
