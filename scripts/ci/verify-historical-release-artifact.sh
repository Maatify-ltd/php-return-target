#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 4 || ! $2 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-rc\.(0|[1-9][0-9]*)$ ||
    $3 != "refs/tags/v$2" || ! $4 =~ ^[0-9a-f]{40}$ ]]; then
    echo 'Usage: verify-historical-release-artifact.sh <checkout> <exact-rc> <release-tag-ref> <qualified-sha>' >&2
    exit 1
fi

target=$2
tag=$3
sha=$4
verifier=scripts/ci/verify-release-artifact.sh

fail() {
    printf '[historical-release-artifact] %s\n' "$1" >&2
    exit 1
}

report() {
    local status=$?
    printf '[historical-release-artifact] target=%s tag=%s qualified_sha=%s verifier=%s:%s exit=%s\n' \
        "$target" "$tag" "$sha" "$sha" "$verifier" "$status"
}
trap report EXIT

unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
unset GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1

cd -- "$1"
[[ "$(git rev-parse --show-toplevel)" == "$(pwd -P)" ]] || fail 'Expected the historical checkout root.'
[[ "$(git rev-parse --verify --quiet "$tag^{commit}")" == "$sha" ]] ||
    fail 'The configured release tag is missing or differs from the recorded qualified SHA.'
[[ "$(git rev-parse --verify 'HEAD^{commit}')" == "$sha" ]] ||
    fail 'The historical checkout HEAD differs from the recorded qualified SHA.'

checkout_changes="$(git status --porcelain --untracked-files=all --ignored=matching)"
[[ -z "$checkout_changes" ]] || fail 'The historical checkout contains local changes or extra files.'

git ls-tree -rz "$sha" |
    while IFS= read -r -d '' entry; do
        metadata="${entry%%$'\t'*}"
        path="${entry#*$'\t'}"
        [[ -f "$path" && ! -L "$path" ]] || fail "Expected a regular historical input: $path"
        [[ "$(git hash-object --no-filters -- "$path")" == "${metadata##* }" ]] ||
            fail "Historical input bytes differ from the recorded blob: $path"

        case "${metadata%% *}" in
            100644) [[ ! -x "$path" ]] || fail "Historical input should not be executable: $path" ;;
            100755) [[ -x "$path" ]] || fail "Historical input should be executable: $path" ;;
            *) fail "Unexpected Git mode for historical input: $path" ;;
        esac
    done

bash "$verifier" "$sha"
