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
 * Splits each Composer invocation into shell words.
 *
 * Quotes keep separators inside a word. Unquoted shell separators, comments,
 * Markdown code delimiters, and line ends close the invocation.
 *
 * @return list<list<string>>
 */
function composerInvocations(string $text): array
{
    $invocations = [];
    preg_match_all('~(?<![\w.-])composer(?:\.phar)?(?![\w.-])~i', $text, $starts, PREG_OFFSET_CAPTURE);
    foreach ($starts[0] as [$match, $offset]) {
        $words = [];
        $word = null;
        $quote = null;
        $length = strlen($text);
        for ($index = $offset + strlen($match); $index < $length; $index++) {
            $char = $text[$index];
            if (in_array($char, ["\r", "\n", '`'], true)) {
                break;
            }

            $escaped = $char === '\\' && $quote !== "'" && $index + 1 < $length
                && ! in_array($text[$index + 1], ["\r", "\n", '`'], true);
            if ($escaped) {
                $word = ($word ?? '') . $text[++$index];
            } elseif ($quote !== null) {
                $quote = $char === $quote ? null : $quote;
                $word .= $quote === null ? '' : $char;
            } elseif ($char === ' ' || $char === "\t") {
                if ($word !== null) {
                    $words[] = $word;
                    $word = null;
                }
            } elseif (in_array($char, [';', '&', '|', '<', '>', '(', ')'], true) || ($char === '#' && $word === null)) {
                break;
            } elseif ($char === '"' || $char === "'") {
                $quote = $char;
                $word ??= '';
            } else {
                $word = ($word ?? '') . $char;
            }
        }

        if ($word !== null) {
            $words[] = $word;
        }
        $invocations[] = $words;
    }

    return $invocations;
}

/**
 * Returns the arguments of a Composer require invocation, or null for other commands.
 *
 * Composer accepts the `r` alias and unambiguous abbreviations of `require` and
 * `global`; `-d`/`--working-dir` is its only global option with a separate value.
 *
 * @param list<string> $words
 *
 * @return list<string>|null
 */
function requireArguments(array $words): ?array
{
    $requireNames = ['r', 'req', 'requ', 'requi', 'requir', 'require'];
    $globalNames = ['g', 'gl', 'glo', 'glob', 'globa', 'global'];
    for ($index = 0; $index < count($words); $index++) {
        $word = $words[$index];
        if (str_starts_with($word, '-')) {
            $index += in_array($word, ['-d', '--working-dir'], true) ? 1 : 0;
            continue;
        }

        $name = strtolower($word);
        if (in_array($name, $globalNames, true)) {
            continue;
        }

        return in_array($name, $requireNames, true) ? array_slice($words, $index + 1) : null;
    }

    return null;
}

$packagePattern = '~(?<![\w./-])maatify/php-return-target(?![\w./-])(?::(\S+))?~i';
$installs = [];
foreach (composerInvocations($readme) as $words) {
    foreach (requireArguments($words) ?? [] as $argument) {
        if (preg_match_all($packagePattern, $argument, $matches) > 0) {
            array_push($installs, ...$matches[1]);
        }
    }
}

if ($installs === [] || array_diff($installs, [$target . '@RC']) !== []) {
    fwrite(STDERR, "$format archive README does not declare the exact unpublished RC and its install target.\n");
    exit(1);
}

// Catch direct support declarations. Conditional statements still need semantic review.
$security = str_replace(['*', '_', '`', '>'], '', $security);
$stableSupportPattern = <<<'REGEX'
~
    (?:\A|\R|[.!?]\h+)\h*(?:[#-]+\h+)?
    stable\s+(?:support(?:\s+line)?|releases?)\s+(?:is|are)\s+
    (?:(?:now|already|currently)\s+)?(?:active|available|enabled|published|supported)
    (?:\s+for\s+(?:the\s+)?[\w.]+\s+release\s+line)?
    \h*(?=[.!?]|\R\h*(?:\R|\z)|\z)
~ix
REGEX;
if (preg_match($stableSupportPattern, $security) !== 0) {
    fwrite(STDERR, "$format archive SECURITY contradicts its RC support state.\n");
    exit(1);
}
