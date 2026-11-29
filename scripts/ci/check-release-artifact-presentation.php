<?php

declare(strict_types=1);

[, $readmePath, $securityPath, $target, $format] = $argv;
$readme = file_get_contents($readmePath);
$security = file_get_contents($securityPath);
if ($readme === false || $security === false) {
    exit(1);
}

$readme = str_replace(["\\\r\n", "\\\n"], '', $readme);

// Keep shell separators and Markdown code delimiters as command boundaries.
$composerRequirePattern = <<<'REGEX'
~
    (?<![\w.-])composer(?:\.phar)?
    (?:\h+--?[\w-]+(?:(?:=|\h+(?!require\b|-))(?&optionValue))?)*
    \h+require\h+(?<arguments>[^`\r\n;&|]+)
    (?(DEFINE)
        (?<optionValue>"[^"`\r\n]*"|\x27[^\x27`\r\n]*\x27|[^\s`;"\x27&|]+)
    )
~ix
REGEX;
$shellCommentPattern = <<<'REGEX'
~
    "(?:\\.|[^"\\\r\n])*"(*SKIP)(*F)
    | \x27[^\x27\r\n]*\x27(*SKIP)(*F)
    | (?<!\S)\#[^\r\n]*
~x
REGEX;
$packagePattern = <<<'REGEX'
~
    (?<![\w./-])maatify/php-return-target(?![\w./-])
    (?::([^\s`"\x27;&|<>]+))?
~ix
REGEX;
$commandCount = preg_match_all($composerRequirePattern, $readme, $commands);
$arguments = $commandCount === false ? null : preg_replace($shellCommentPattern, '', implode("\n", $commands['arguments']));
$installCount = $arguments === null ? false : preg_match_all($packagePattern, $arguments, $installMatches);
if ($installCount === false || $installCount === 0 || array_diff($installMatches[1], [$target . '@RC']) !== []) {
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
