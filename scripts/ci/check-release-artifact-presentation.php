<?php

declare(strict_types=1);

/*
 * Mechanical presentation facts for this package's release candidates, as defined in
 * docs/guides/RELEASE_ARTIFACT_VERIFICATION.md: the exact lines that identify the target, the
 * unpublished state, the install target, and the lifecycle marker, each present exactly once.
 * Matching is lexical. The checks do not parse shell, Markdown, or HTML and do not interpret
 * prose, so they prove no meaning: whether the lines are visible, whether the wording is correct,
 * and whether anything competes with them is the Lead's review of the same archives.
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
    if (count(exactLines($lines, "composer require maatify/php-return-target:$target@RC")) !== 1) {
        return 'the install command line must appear exactly once';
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
