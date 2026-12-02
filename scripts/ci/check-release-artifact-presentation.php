<?php

declare(strict_types=1);

/*
 * Structural presentation checks for this package's release candidates, as defined in
 * docs/guides/RELEASE_ARTIFACT_VERIFICATION.md. Matching is lexical: the checks do not
 * parse shell, Markdown, or HTML, and do not interpret prose. Whether the required lines
 * are visible to readers, and whether the wording is correct, is decided by the rendered
 * and semantic review of the same archives.
 */

$arguments = $argv ?? [];
if (count($arguments) !== 5) {
    fwrite(STDERR, "Usage: check-release-artifact-presentation.php <README.md> <SECURITY.md> <target> <format>\n");
    exit(2);
}
[, $readmePath, $securityPath, $target, $format] = $arguments;
$readme = file_get_contents($readmePath);
$security = file_get_contents($securityPath);
if ($readme === false || $security === false) {
    exit(1);
}

const PACKAGE_PATTERN = '#(?<![\w.-])maatify/php-return-target(?![\w-])#i';
// The Composer executable or PHAR, but not files such as composer.json; a trailing full stop still matches.
const COMPOSER_PATTERN = '#(?<![\w.-])composer(?:\.phar)?(?![\w-]|\.\w)#i';
const STABLE_PATTERN = '#\bstable\b#i';
const STABLE_ABSENCE_LINE = 'No Stable release or Stable support line exists.';

/**
 * Lists the indexes of the lines that equal $expected exactly.
 *
 * @param list<string> $lines
 * @return list<int>
 */
function exactLines(array $lines, string $expected): array
{
    return array_keys($lines, $expected, true);
}

/**
 * Returns why the README breaks the profile, or null when it complies.
 */
function readmeViolation(string $readme, string $target): ?string
{
    $lines = preg_split('/\R/', $readme) ?: [];
    if (count(exactLines($lines, "**Release artifact target — `$target` (Release Candidate)**")) !== 1) {
        return 'the target marker line must appear exactly once';
    }
    if (substr_count($readme, "At qualification, `$target` is unpublished.") !== 1) {
        return 'the unpublished statement must appear exactly once';
    }

    $install = exactLines($lines, "composer require maatify/php-return-target:$target@RC");
    if (count($install) !== 1) {
        return 'the install command line must appear exactly once';
    }
    $line = $install[0];
    if (($lines[$line - 1] ?? null) !== '```shell' || ($lines[$line + 1] ?? null) !== '```') {
        return 'the install command must be the only line of a ```shell block';
    }

    // Any other unit that names both Composer and the package is a competing install instruction.
    array_splice($lines, $line - 1, 3, ['']);
    foreach (preg_split('/\R\h*\R/', implode("\n", $lines)) ?: [] as $unit) {
        if (preg_match(COMPOSER_PATTERN, $unit) === 1 && preg_match(PACKAGE_PATTERN, $unit) === 1) {
            return 'text outside the install block names Composer and the package';
        }
    }

    return null;
}

/**
 * Returns why the SECURITY file breaks the profile, or null when it complies.
 */
function securityViolation(string $security, string $target): ?string
{
    $lines = preg_split('/\R/', $security) ?: [];
    if (count(exactLines($lines, "Release artifact target: `$target` (Release Candidate).")) !== 1) {
        return 'the target marker line must appear exactly once';
    }
    if (count(exactLines($lines, STABLE_ABSENCE_LINE)) !== 1) {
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
        if ($line !== STABLE_ABSENCE_LINE && preg_match(STABLE_PATTERN, $line) === 1) {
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

$violation = securityViolation($security, $target);
if ($violation !== null) {
    fwrite(STDERR, "$format archive SECURITY does not declare the exact RC and absence of Stable support: $violation.\n");
    exit(1);
}

$violation = stableViolation($security);
if ($violation !== null) {
    fwrite(STDERR, "$format archive SECURITY contradicts its RC support state: $violation.\n");
    exit(1);
}
