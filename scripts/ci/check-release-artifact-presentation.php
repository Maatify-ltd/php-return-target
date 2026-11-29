<?php

declare(strict_types=1);

/*
 * Checks the release presentation contract in docs/guides/RELEASE_ARTIFACT_VERIFICATION.md.
 * Matching is lexical. The check does not interpret shell commands or prose.
 */

[, $readmePath, $securityPath, $target, $format] = $argv;
$readme = file_get_contents($readmePath);
$security = file_get_contents($securityPath);
if ($readme === false || $security === false) {
    exit(1);
}

const PACKAGE_PATTERN = '#(?<![\w.-])maatify/php-return-target(?![\w-])#i';
const COMPOSER_PATTERN = '#\bcomposer\b#i';
const STABLE_PATTERN = '#\bstable\b#i';
const APPROVED_STABLE_LINE = 'No Stable release or Stable support line exists.';

/**
 * Counts the lines that equal $expected exactly.
 *
 * @param list<string> $lines
 */
function exactLineCount(array $lines, string $expected): int
{
    return count(array_keys($lines, $expected, true));
}

/**
 * Returns why the README breaks the install contract, or null when it complies.
 */
function readmeViolation(string $readme, string $target): ?string
{
    $lines = preg_split('/\R/', $readme) ?: [];
    $marker = "**Release artifact target — `$target` (Release Candidate)**";
    if (exactLineCount($lines, $marker) !== 1) {
        return 'the target marker line must appear exactly once';
    }
    if (substr_count($readme, "At qualification, `$target` is unpublished.") !== 1) {
        return 'the unpublished statement must appear exactly once';
    }

    $install = "composer require maatify/php-return-target:$target@RC";
    $installLines = array_keys($lines, $install, true);
    if (count($installLines) !== 1) {
        return 'the install command line must appear exactly once';
    }
    $line = $installLines[0];
    if (($lines[$line - 1] ?? null) !== '```shell' || ($lines[$line + 1] ?? null) !== '```') {
        return 'the install command must be the only line of a ```shell block';
    }

    array_splice($lines, $line - 1, 3, ['']);
    foreach (preg_split('/\R\h*\R/', implode("\n", $lines)) ?: [] as $unit) {
        if (preg_match(COMPOSER_PATTERN, $unit) === 1 && preg_match(PACKAGE_PATTERN, $unit) === 1) {
            return 'text outside the install block names Composer and the package';
        }
    }

    return null;
}

/**
 * Returns why the SECURITY marker lines are missing or repeated, or null when each appears once.
 */
function securityMarkerViolation(string $security, string $target): ?string
{
    $lines = preg_split('/\R/', $security) ?: [];
    if (exactLineCount($lines, "Release artifact target: `$target` (Release Candidate).") !== 1) {
        return 'the target marker line must appear exactly once';
    }
    if (exactLineCount($lines, APPROVED_STABLE_LINE) !== 1) {
        return 'the Stable absence line must appear exactly once';
    }

    return null;
}

/**
 * Returns the first SECURITY line that mentions Stable outside the approved line, or null.
 */
function stableViolation(string $security): ?string
{
    foreach (preg_split('/\R/', $security) ?: [] as $index => $line) {
        if ($line !== APPROVED_STABLE_LINE && preg_match(STABLE_PATTERN, $line) === 1) {
            return 'line ' . ($index + 1) . ' mentions Stable outside the approved line';
        }
    }

    return null;
}

$violation = readmeViolation($readme, $target);
if ($violation !== null) {
    fwrite(STDERR, "$format archive README does not declare the exact unpublished RC and its install target: $violation.\n");
    exit(1);
}

$violation = securityMarkerViolation($security, $target);
if ($violation !== null) {
    fwrite(STDERR, "$format archive SECURITY does not declare the exact RC and absence of Stable support: $violation.\n");
    exit(1);
}

$violation = stableViolation($security);
if ($violation !== null) {
    fwrite(STDERR, "$format archive SECURITY contradicts its RC support state: $violation.\n");
    exit(1);
}
