#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fixer="${1:-vendor/bin/php-cs-fixer}"
if ! php -r 'exit(defined("T_PIPE") ? 0 : 1);'; then
    echo 'Pipe style fixtures require PHP 8.5 or later.' >&2
    exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

write_fixture() {
    printf '<?php\n\ndeclare(strict_types=1);\n\n' > "$work/$1.php"
    cat >> "$work/$1.php"
}

write_fixture conforming-placement <<'PHP'
$result = $source /* Normalize the value.
    End of note. */
    |> trim(...);
PHP

write_fixture nonconforming-placement <<'PHP'
$result = $source /* Normalize the value.
    End of note. */ |> trim(...);
PHP

write_fixture conforming-indentation <<'PHP'
$result = $provider
    ->value()
    |> trim(...);
PHP

write_fixture nonconforming-indentation <<'PHP'
$result = $provider
    ->value()
        |> trim(...);
PHP

write_fixture conforming-nested-chain <<'PHP'
$result = collect(
    sanitize($fallback),
    $provider
        ->format(
            $mode,
        )
        |> trim(...)
        |> strtoupper(...),
);
PHP

write_fixture nonconforming-nested-chain <<'PHP'
$result = collect(
    sanitize($fallback),
    $provider
        ->format(
            $mode,
        )
            |> trim(...)
            |> strtoupper(...),
);
PHP

write_fixture conforming-switch-case <<'PHP'
switch ($kind) {
    case 'text':
        $result = $provider
            ->value()
            |> trim(...);
        break;
}
PHP

write_fixture conforming-interpolated-continuation <<'PHP'
$result
    = "$prefix,$suffix"
    |> trim(...);
PHP

failures=0
for fixture in "$work"/*.php; do
    name="$(basename "$fixture" .php)"
    php -l "$fixture" > /dev/null
    expected=0
    if [[ "$name" == nonconforming-* ]]; then
        expected=1
    fi

    formatter_status=0
    php "$fixer" check --config=.php-cs-fixer.dist.php "$fixture" --quiet || formatter_status=$?
    # The formatter may independently detect a style violation in a negative fixture.
    if [[ "$formatter_status" != 0 && ( "$expected" == 0 || "$formatter_status" != 8 ) ]]; then
        printf 'FAIL %s (formatter exit %s)\n' "$name" "$formatter_status" >&2
        failures=$((failures + 1))
        continue
    fi

    status=0
    php scripts/ci/check-per-cs-31-delta.php "$fixture" > "$work/result" 2>&1 || status=$?
    if [[ "$status" != "$expected" ]] || { [[ "$expected" == 1 ]] && ! grep -Fq '[pipe-placement]' "$work/result"; }; then
        printf 'FAIL %s (supplemental exit %s, expected %s)\n' "$name" "$status" "$expected" >&2
        cat "$work/result" >&2
        failures=$((failures + 1))
    else
        printf 'PASS %s\n' "$name"
    fi
done

test "$failures" -eq 0
