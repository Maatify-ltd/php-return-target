<?php

declare(strict_types=1);

/*
 * Mechanical (A) facts for this package's release candidates, as described in
 * docs/guides/RELEASE_ARTIFACT_VERIFICATION.md: the exact lines that identify the target, the
 * install command, and the lifecycle marker, each present exactly once, and the real undated target
 * section of the changelog directly below `[Unreleased]`. Matching is lexical, except that the
 * changelog is read for real headings, so a fenced code example is never mistaken for a heading.
 * The checks interpret no prose and require no wording: whether a statement such as "unpublished"
 * is true, visible, correctly scoped, or competed with is the Lead's review (B) of the same archives.
 */

$arguments = $argv ?? [];
if (count($arguments) !== 6) {
    fwrite(STDERR, "Usage: check-release-artifact-presentation.php <README.md> <SECURITY.md> <CHANGELOG.md> <target> <format>\n");
    exit(2);
}
[, $readmePath, $securityPath, $changelogPath, $target, $format] = $arguments;
$readme = file_get_contents($readmePath);
$security = file_get_contents($securityPath);
$changelog = file_get_contents($changelogPath);
if ($readme === false || $security === false || $changelog === false) {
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

/**
 * Lists the texts of the level-2 headings that a renderer would show, in order. Fenced code blocks
 * and HTML comments are skipped, ATX headings may be indented by up to three spaces and may close
 * with hashes, and a setext underline (`---`) turns the preceding text line into a heading.
 *
 * @return list<string>
 */
function changelogHeadings(string $changelog): array
{
    $headings = [];
    $fence = null;
    $inComment = false;
    $previous = '';
    foreach (preg_split('/\R/', $changelog) ?: [] as $line) {
        if (!$inComment) {
            if ($fence === null && preg_match('/^ {0,3}(`{3,}|~{3,})(.*)$/', $line, $match) === 1) {
                $fence = $match[1];
                $previous = '';
                continue;
            }
            if ($fence !== null) {
                if (preg_match('/^ {0,3}(`{3,}|~{3,})\s*$/', $line, $match) === 1
                    && $match[1][0] === $fence[0] && strlen($match[1]) >= strlen($fence)) {
                    $fence = null;
                }
                continue;
            }
        }
        // Remove the HTML comment spans, which can open and close across lines.
        $visible = '';
        $offset = 0;
        while ($offset < strlen($line)) {
            if ($inComment) {
                $end = strpos($line, '-->', $offset);
                if ($end === false) {
                    break;
                }
                $inComment = false;
                $offset = $end + 3;
                continue;
            }
            $start = strpos($line, '<!--', $offset);
            if ($start === false) {
                $visible .= substr($line, $offset);
                break;
            }
            $visible .= substr($line, $offset, $start - $offset);
            $inComment = true;
            $offset = $start + 4;
        }
        if (preg_match('/^ {0,3}##(?!#)(?:[ \t]+(.*?))?[ \t]*(?:#+[ \t]*)?$/', $visible, $match) === 1) {
            $headings[] = trim($match[1] ?? '');
            $previous = '';
        } elseif ($previous !== '' && preg_match('/^ {0,3}-+[ \t]*$/', $visible) === 1) {
            $headings[] = $previous;
            $previous = '';
        } else {
            $previous = preg_match('/^ {4}/', $visible) === 1 ? '' : trim($visible);
        }
    }

    return $headings;
}

/**
 * Returns why the changelog lacks the unique undated target section directly below Unreleased.
 */
function changelogViolation(string $changelog, string $target): ?string
{
    $headings = changelogHeadings($changelog);
    if (array_slice($headings, 0, 2) !== ['[Unreleased]', "[$target]"]) {
        return 'the first two level-2 headings must be Unreleased and the undated target section';
    }
    if (count(array_filter($headings, static fn(string $heading): bool => str_starts_with($heading, "[$target]"))) !== 1) {
        return 'the target section must be unique';
    }

    return null;
}

$violation = readmeViolation($readme, $target);
if ($violation !== null) {
    fwrite(STDERR, "$format archive README does not declare the exact RC target and install command: $violation.\n");
    exit(1);
}

$violation = securityViolation($security, $target);
if ($violation !== null) {
    fwrite(STDERR, "$format archive SECURITY does not declare the exact RC and absence of Stable support: $violation.\n");
    exit(1);
}

$violation = changelogViolation($changelog, $target);
if ($violation !== null) {
    fwrite(STDERR, "$format archive CHANGELOG does not contain a unique undated RC directly below Unreleased: $violation.\n");
    exit(1);
}
