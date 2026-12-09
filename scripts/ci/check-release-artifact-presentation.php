<?php

declare(strict_types=1);

/*
 * Mechanical (A) facts for this package's release candidates, as described in
 * docs/guides/RELEASE_ARTIFACT_VERIFICATION.md: the exact lines that identify the target, the
 * install command, and the lifecycle marker, each present exactly once, and the real undated target
 * section of the changelog, first among its release sections (directly below `[Unreleased]` when present). Matching is lexical, except that the
 * changelog is read for real headings, so a fenced code example is never mistaken for a heading.
 * The changelog recognition covers document-level constructs only: it does not parse headings
 * inside block quotes or lists. A construct it cannot place does not yield A=PASS.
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

// CommonMark HTML block starts of kind 6 (block-level tags) and kind 7 (one complete tag alone).
const HTML_BLOCK_TAGS = '#^ {0,3}</?(address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|h1|h2|h3|h4|h5|h6|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|param|search|section|summary|table|tbody|td|tfoot|th|thead|title|tr|track|ul)(\s|/?>|$)#i';
const HTML_LONE_TAG = '#^ {0,3}(<[A-Za-z][A-Za-z0-9-]*(\s+[A-Za-z_:][A-Za-z0-9_.:-]*(\s*=\s*("[^"]*"|\'[^\']*\'|[^\s"\'=<>`]+))?)*\s*/?>|</[A-Za-z][A-Za-z0-9-]*\s*>)\s*$#';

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
 * Lists the texts of the level-2 headings that a renderer would show, in order. Fenced code blocks,
 * HTML comments, and literal HTML blocks (CommonMark kinds 1, 6 and 7) are skipped, ATX headings may be indented by up to three spaces and may close
 * with hashes, and a setext underline (`---`) turns the whole preceding paragraph into a heading.
 *
 * @return list<string>
 */
function changelogHeadings(string $changelog): array
{
    $headings = [];
    $fence = null;
    $inComment = false;
    $html = null;
    $previous = '';
    foreach (preg_split('/\R/', $changelog) ?: [] as $line) {
        if (!$inComment) {
            // An open HTML block takes priority over every other construct: its lines are literal
            // markup, so a fence marker or a heading-looking line inside it is neither. Kinds 1
            // (pre, script, style, textarea) end at their closing tag; kinds 6 (block-level tags)
            // and 7 (a lone complete tag) end at the next blank line.
            if ($html === 'closing-tag') {
                if (preg_match('#</(pre|script|style|textarea)>#i', $line) === 1) {
                    $html = null;
                }
                continue;
            }
            if ($html === 'blank-line') {
                if (trim($line) === '') {
                    $html = null;
                    $previous = '';
                }
                continue;
            }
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
            if (preg_match('/^ {0,3}<(pre|script|style|textarea)(\s|>|$)/i', $line) === 1) {
                $html = preg_match('#</(pre|script|style|textarea)>#i', $line) === 1 ? null : 'closing-tag';
                $previous = '';
                continue;
            }
            if (preg_match(HTML_BLOCK_TAGS, $line) === 1
                || ($previous === '' && preg_match(HTML_LONE_TAG, $line) === 1)) {
                $html = 'blank-line';
                $previous = '';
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
        if (preg_match('/^ {0,3}##(?!#)(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$/', $visible, $match) === 1) {
            $headings[] = trim($match[1] ?? '');
            $previous = '';
        } elseif ($previous !== '' && preg_match('/^ {0,3}-+[ \t]*$/', $visible) === 1) {
            $headings[] = $previous;
            $previous = '';
        } else {
            // A paragraph keeps all of its lines: a setext underline makes the whole paragraph the
            // heading, so its text is every line joined by a newline, not the last line alone.
            if (trim($visible) === '' || ($previous === '' && preg_match('/^ {4}/', $visible) === 1)) {
                $previous = '';
            } else {
                $previous = $previous === '' ? trim($visible) : $previous . "\n" . trim($visible);
            }
        }
    }

    return $headings;
}

/**
 * Returns why the changelog lacks the unique undated target section first among the release sections, directly below Unreleased when that heading is present.
 */
function changelogViolation(string $changelog, string $target): ?string
{
    $headings = changelogHeadings($changelog);
    // Library Presentation 15: [Unreleased] is required only when unallocated changes are represented
    // and may be omitted, or kept empty, otherwise. Whether it is correctly kept or omitted is the
    // Lead's review (B). Structurally, the target is the first release section: first, or directly
    // after [Unreleased] when that heading is present.
    // The heading is absent only when no level-2 heading is [Unreleased] at all. One that is present
    // must be the first heading, exactly once; a copy after the target or between sections is not an
    // omission and is not in its place.
    $unreleased = array_keys($headings, '[Unreleased]', true);
    if ($unreleased === []) {
        $position = 0;
    } elseif ($unreleased === [0]) {
        $position = 1;
    } else {
        return '[Unreleased], when present, must be the first level-2 heading and appear once';
    }
    if (($headings[$position] ?? null) !== "[$target]") {
        return 'the first release section must be the undated target section, first or directly below Unreleased';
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
    fwrite(STDERR, "$format archive CHANGELOG does not contain a unique undated RC as its first release section: $violation.\n");
    exit(1);
}
