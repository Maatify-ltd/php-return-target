<?php

declare(strict_types=1);

[, $readmePath, $securityPath, $target, $format] = $argv;
$readme = file_get_contents($readmePath);
$security = file_get_contents($securityPath);
if ($readme === false || $security === false) {
    exit(1);
}

$readme = str_replace(["\\\r\n", "\\\n"], '', $readme);

/**
 * Collects the README text that a reader can run as shell input.
 *
 * Each fenced code line and inline code span is a whole unit. Raw prose starts
 * at the word that mentions Composer.
 *
 * @return list<string>
 */
function shellUnits(string $markdown): array
{
    $units = [];
    $fence = null;
    foreach (preg_split('~\R~', $markdown) ?: [] as $line) {
        if (preg_match('/^\h*(`{3,}|~{3,})(.*)$/', $line, $marker) === 1) {
            if ($fence === null) {
                $fence = $marker[1];
                continue;
            }
            if ($marker[1][0] === $fence[0] && strlen($marker[1]) >= strlen($fence) && trim($marker[2]) === '') {
                $fence = null;
                continue;
            }
        }
        if ($fence !== null) {
            $units[] = $line;
            continue;
        }

        $prose = preg_replace_callback(
            '~(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)~',
            static function (array $span) use (&$units): string {
                $units[] = $span[2];

                return "\n";
            },
            $line,
        ) ?? $line;
        foreach (explode("\n", $prose) as $text) {
            if (preg_match('~(?<![\w.-])composer(?:\.phar)?(?![\w.-])~i', $text, $mention, PREG_OFFSET_CAPTURE) === 1) {
                $start = $mention[0][1];
                // Include a quote or path on the executable, but not preceding HTML markup.
                while ($start > 0 && ! ctype_space($text[$start - 1]) && ! in_array($text[$start - 1], ['<', '>'], true)) {
                    $start--;
                }
                $units[] = substr($text, $start);
            }
        }
    }

    return $units;
}

/**
 * Ends the current shell word, if any.
 *
 * @param list<array{kind: 'word', value: string, dynamic: bool}|array{kind: 'separator'|'redirect', value: string}> $tokens
 * @param-out null $word
 * @param-out false $dynamic
 */
function flushWord(array &$tokens, ?string &$word, bool &$dynamic): void
{
    if ($word !== null) {
        $tokens[] = ['kind' => 'word', 'value' => $word, 'dynamic' => $dynamic];
    }
    $word = null;
    $dynamic = false;
}

/**
 * Splits one shell unit into words, separators, and redirections.
 *
 * A word is dynamic when it contains an unquoted or double-quoted `$` expansion.
 *
 * @return list<array{kind: 'word', value: string, dynamic: bool}|array{kind: 'separator'|'redirect', value: string}>|null
 *     Null when a quote is not terminated.
 */
function shellTokens(string $text): ?array
{
    $tokens = [];
    $word = null;
    $dynamic = false;

    $length = strlen($text);
    for ($index = 0; $index < $length; $index++) {
        $char = $text[$index];
        if ($char === "'") {
            $end = strpos($text, "'", $index + 1);
            if ($end === false) {
                return null;
            }
            $word = ($word ?? '') . substr($text, $index + 1, $end - $index - 1);
            $index = $end;
        } elseif ($char === '"') {
            $value = '';
            for ($index++; $index < $length && $text[$index] !== '"'; $index++) {
                if ($text[$index] === '\\' && $index + 1 < $length && str_contains('"\\$`', $text[$index + 1])) {
                    $index++;
                } elseif ($text[$index] === '$' || $text[$index] === '`') {
                    $dynamic = true;
                }
                $value .= $text[$index];
            }
            if ($index >= $length) {
                return null;
            }
            $word = ($word ?? '') . $value;
        } elseif ($char === '\\') {
            $word = ($word ?? '') . ($text[++$index] ?? '');
        } elseif ($char === ' ' || $char === "\t") {
            flushWord($tokens, $word, $dynamic);
        } elseif ($char === '#' && $word === null) {
            break;
        } elseif (preg_match('~\G(?:&>>?|[<>]&|>>|>\||<<<|<<-?|<>|[<>])~', $text, $operator, 0, $index) === 1) {
            if ($word !== null && ctype_digit($word)) {
                $word = null;
            }
            flushWord($tokens, $word, $dynamic);
            $tokens[] = ['kind' => 'redirect', 'value' => $operator[0]];
            $index += strlen($operator[0]) - 1;
        } elseif (preg_match('~\G(?:&&|\|\||;;|[;&|()])~', $text, $operator, 0, $index) === 1) {
            flushWord($tokens, $word, $dynamic);
            $tokens[] = ['kind' => 'separator', 'value' => $operator[0]];
            $index += strlen($operator[0]) - 1;
        } else {
            $dynamic = $dynamic || $char === '$' || $char === '`';
            $word = ($word ?? '') . $char;
        }
    }
    flushWord($tokens, $word, $dynamic);

    return $tokens;
}

/**
 * Groups tokens into simple commands, dropping each redirection and its target.
 *
 * @param list<array{kind: 'word', value: string, dynamic: bool}|array{kind: 'separator'|'redirect', value: string}> $tokens
 *
 * @return list<list<array{value: string, dynamic: bool}>>
 */
function simpleCommands(array $tokens): array
{
    $commands = [[]];
    $skipTarget = false;
    foreach ($tokens as $token) {
        if ($token['kind'] === 'separator') {
            $commands[] = [];
            $skipTarget = false;
        } elseif ($token['kind'] === 'redirect') {
            $skipTarget = true;
        } elseif ($skipTarget) {
            $skipTarget = false;
        } else {
            $commands[array_key_last($commands)][] = ['value' => $token['value'], 'dynamic' => $token['dynamic']];
        }
    }

    return $commands;
}

/**
 * Advances past an option word, including a separate value it consumes.
 *
 * @param list<string> $valueOptions long options whose value may be the next word
 */
function optionWidth(string $word, array $valueOptions): int
{
    if (in_array($word, $valueOptions, true)) {
        return 2;
    }

    // In a short-option cluster, `-d` takes the rest of the cluster or the next word.
    return preg_match('~^-[A-Za-z]*d$~', $word) === 1 ? 2 : 1;
}

/**
 * Returns the package operands of a Composer require command, or null for other commands.
 *
 * Composer accepts the `r` alias and unambiguous abbreviations of `require` and
 * `global`; `-d`/`--working-dir` is its only application option with a value.
 *
 * @param list<array{value: string, dynamic: bool}> $words
 *
 * @return list<array{value: string, dynamic: bool}>|null
 */
function requireOperands(array $words): ?array
{
    $executable = null;
    foreach ($words as $index => $word) {
        if (preg_match('~(?:^|/)composer(?:\.phar)?$~i', $word['value']) === 1) {
            $executable = $index;
            break;
        }
    }
    if ($executable === null) {
        return null;
    }

    $requireNames = ['r', 'req', 'requ', 'requi', 'requir', 'require'];
    $globalNames = ['g', 'gl', 'glo', 'glob', 'globa', 'global'];
    $count = count($words);
    for ($index = $executable + 1; $index < $count; $index++) {
        $value = $words[$index]['value'];
        if (str_starts_with($value, '-')) {
            $index += optionWidth($value, ['--working-dir']) - 1;
            continue;
        }

        $name = strtolower($value);
        if (in_array($name, $globalNames, true)) {
            continue;
        }
        if (! in_array($name, $requireNames, true)) {
            return null;
        }

        $operands = [];
        $optionsEnded = false;
        $requireValueOptions = ['--working-dir', '--prefer-install', '--audit-format', '--ignore-platform-req', '--apcu-autoloader-prefix'];
        for ($index++; $index < $count; $index++) {
            $value = $words[$index]['value'];
            if (! $optionsEnded && $value === '--') {
                $optionsEnded = true;
            } elseif (! $optionsEnded && str_starts_with($value, '-') && $value !== '-') {
                $index += optionWidth($value, $requireValueOptions) - 1;
            } else {
                $operands[] = $words[$index];
            }
        }

        return $operands;
    }

    return null;
}

$package = 'maatify/php-return-target';
$installs = [];
$unresolved = false;
foreach (shellUnits($readme) as $unit) {
    $tokens = shellTokens($unit);
    if ($tokens === null) {
        $unresolved = $unresolved || stripos($unit, $package) !== false;
        continue;
    }

    foreach (simpleCommands($tokens) as $words) {
        $operands = requireOperands($words) ?? [];
        $count = count($operands);
        for ($index = 0; $index < $count; $index++) {
            if ($operands[$index]['dynamic']) {
                $unresolved = $unresolved || stripos($unit, $package) !== false;
                continue;
            }

            // Mirror Composer's name/version pairing: `name:v`, `name=v`, `"name v"`, or `name v`.
            $parts = preg_split('~[=: ]~', trim($operands[$index]['value']), 2) ?: [''];
            $next = $operands[$index + 1]['value'] ?? null;
            if (count($parts) === 1 && $next !== null && ! str_contains($next, '/')) {
                $parts[] = $next;
                $index++;
            }
            if (strcasecmp($parts[0], $package) === 0) {
                $installs[] = trim($parts[1] ?? '');
            } elseif (preg_match('~^maatify/php-return-target(?![\w./-])~i', $parts[0]) === 1) {
                $installs[] = $parts[0];
            }
        }
    }
}

if ($unresolved || $installs === [] || array_diff($installs, [$target . '@RC']) !== []) {
    fwrite(STDERR, "$format archive README does not declare the exact unpublished RC and its install target.\n");
    exit(1);
}

// Reject present-tense Stable availability unless the sentence ties it to a later publication or release.
$security = str_replace(['*', '_', '`', '>'], '', $security);
$stableClaimPattern = '~(?:\A|\R|[.!?]\h+)\h*(?:[#-]+\h+)?'
    . 'stable\s+(?:support(?:\s+line)?|releases?)\s+(?:is|are)\s+(?:(?:now|already|currently)\s+)?'
    . '(?:active|available|enabled|published|supported|provided|offered)\b'
    . '(?<rest>.*?)(?=[.!?](?:\s|\z)|\R\h*\R|\z)~is';
$conditionPattern = '~\A\s+(?:only\s+)?(?:after|once|when|if|until|upon|following)\b.*\b(?:publi\w*|releas\w*)~is';
preg_match_all($stableClaimPattern, $security, $claims);
foreach ($claims['rest'] as $rest) {
    if (preg_match($conditionPattern, $rest) !== 1) {
        fwrite(STDERR, "$format archive SECURITY contradicts its RC support state.\n");
        exit(1);
    }
}
