<?php

declare(strict_types=1);

/*
 * Mechanical (A) facts for this package's release candidates, as described in
 * docs/guides/RELEASE_ARTIFACT_VERIFICATION.md: the exact lines that identify the target, the
 * install command, and the lifecycle marker, each present exactly once, and the real undated target
 * section of the changelog, first among its release sections (directly below `[Unreleased]` when
 * present). Matching is lexical, except that the changelog is read block by block for the real
 * document-level headings, so an example in fenced code, a comment, a literal HTML block, a list, or
 * a block quote is never mistaken for a heading. A construct it cannot place, such as a raw HTML
 * heading, does not yield A=PASS.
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
 * Reads the changelog as blocks, in order, and lists the texts of the document-level level-2
 * headings that a renderer would show. Each line is first placed in its block context, and only
 * then is text taken from it:
 *  - fenced code, HTML comment blocks (a line that opens with a comment, to the line that closes it),
 *    and literal HTML blocks (CommonMark kinds 1, 6 and 7) are skipped whole;
 *  - list items and block quotes are containers: their content, including a heading-looking line,
 *    is not a document-level heading, and a thematic break after them is not a setext underline;
 *  - an ATX heading of any level, a thematic break, or a list item is not paragraph text, so only
 *    a paragraph can become a setext heading, with the whole paragraph as its text;
 *  - a level-2 ATX heading may be indented by up to three spaces and may end with a closing
 *    sequence of hashes that follows a space or tab.
 * A raw HTML `h2` element is a rendered release heading that this check cannot read, so uniqueness
 * and position cannot be proven: it is reported as unprovable, never skipped as a literal block.
 * This is block recognition for the constructs a changelog uses, not a Markdown renderer.
 *
 * @return array{headings: list<string>, unprovable: ?string}
 */
function changelogStructure(string $changelog): array
{
    $headings = [];
    $unprovable = null;
    $fence = null;
    $inComment = false;
    $html = null;
    $paragraph = '';
    $container = null;
    $afterBlank = true;
    foreach (preg_split('/\R/', $changelog) ?: [] as $line) {
        $line = str_replace("\t", '    ', $line);
        $blank = trim($line) === '';
        $indent = strlen($line) - strlen(ltrim($line, ' '));
        if (!$inComment) {
            if ($html === 'comment') {
                if (str_contains($line, '-->')) {
                    $html = null;
                }
                continue;
            }
            if ($html === 'closing-tag') {
                if (preg_match('#</(pre|script|style|textarea)>#i', $line) === 1) {
                    $html = null;
                }
                continue;
            }
            if ($html === 'blank-line') {
                if ($blank) {
                    $html = null;
                    $afterBlank = true;
                } elseif (preg_match('#<h2[\s>/]#i', $line) === 1) {
                    $unprovable = 'a raw HTML h2 element is a rendered heading that this check cannot read';
                }
                continue;
            }
            if ($fence !== null) {
                if (preg_match('/^ {0,3}(`{3,}|~{3,})\s*$/', $line, $match) === 1
                    && $match[1][0] === $fence[0] && strlen($match[1]) >= strlen($fence)) {
                    $fence = null;
                }
                continue;
            }
            // Container context: the content of a list item or block quote is not document-level.
            if ($container !== null) {
                if ($blank) {
                    $afterBlank = true;
                    $paragraph = '';
                    continue;
                }
                if ($container['type'] === 'list' && $indent >= $container['indent']) {
                    $afterBlank = false;
                    continue;
                }
                if ($container['type'] === 'quote' && preg_match('/^ {0,3}>/', $line) === 1) {
                    $afterBlank = false;
                    continue;
                }
                if (!$afterBlank && !changelogBlockStart($line)) {
                    continue; // lazy continuation of the container's paragraph
                }
                if ($container['type'] === 'list' && ($marker = changelogListMarker($line)) !== null) {
                    $container = ['type' => 'list', 'indent' => $marker];
                    $afterBlank = false;
                    $paragraph = '';
                    continue;
                }
                $container = null;
            }
            $afterBlank = false;
            if (preg_match('/^ {0,3}(`{3,}|~{3,})(.*)$/', $line, $match) === 1) {
                $fence = $match[1];
                $paragraph = '';
                continue;
            }
            if (preg_match('/^ {0,3}<!--/', $line) === 1) {
                $html = str_contains(substr($line, strpos($line, '<!--') + 4), '-->') ? null : 'comment';
                $paragraph = '';
                continue;
            }
            if (preg_match('/^ {0,3}<(pre|script|style|textarea)(\s|>|$)/i', $line) === 1) {
                $html = preg_match('#</(pre|script|style|textarea)>#i', $line) === 1 ? null : 'closing-tag';
                $paragraph = '';
                continue;
            }
            if (preg_match(HTML_BLOCK_TAGS, $line) === 1
                || ($paragraph === '' && preg_match(HTML_LONE_TAG, $line) === 1)) {
                if (preg_match('#<h2[\s>/]#i', $line) === 1) {
                    $unprovable = 'a raw HTML h2 element is a rendered heading that this check cannot read';
                }
                $html = 'blank-line';
                $paragraph = '';
                continue;
            }
            if ($paragraph !== '' && preg_match('/^ {0,3}(=+|-+)[ \t]*$/', $line, $match) === 1) {
                if ($match[1][0] === '-') {
                    $headings[] = $paragraph;
                }
                $paragraph = '';
                continue;
            }
            if (preg_match('/^ {0,3}([-*_])( *\1){2,} *$/', $line) === 1) {
                $paragraph = '';
                continue;
            }
            if (($marker = changelogListMarker($line)) !== null) {
                $container = ['type' => 'list', 'indent' => $marker];
                $paragraph = '';
                continue;
            }
            if (preg_match('/^ {0,3}>/', $line) === 1) {
                $container = ['type' => 'quote', 'indent' => 0];
                $paragraph = '';
                continue;
            }
            if ($paragraph === '' && $indent >= 4) {
                continue; // indented code
            }
        }
        // Remove inline HTML comment spans, which can open and close across lines.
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
        if (preg_match('#<h2[\s>/]#i', $visible) === 1) {
            $unprovable = 'a raw HTML h2 element is a rendered heading that this check cannot read';
        }
        if (preg_match('/^ {0,3}(#{1,6})(?=[ \t]|$)(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$/', $visible, $match) === 1) {
            if (strlen($match[1]) === 2) {
                $headings[] = trim($match[2] ?? '');
            }
            $paragraph = '';
        } elseif (trim($visible) === '') {
            $paragraph = $inComment ? $paragraph : '';
        } else {
            $paragraph = $paragraph === '' ? trim($visible) : $paragraph . "\n" . trim($visible);
        }
    }

    return ['headings' => $headings, 'unprovable' => $unprovable];
}

/**
 * Whether a line starts a block that cannot continue a paragraph lazily.
 */
function changelogBlockStart(string $line): bool
{
    return preg_match('/^ {0,3}(#{1,6}(?=[ \t]|$)|`{3,}|~{3,}|>|<!--|([-*_])( *\2){2,} *$)/', $line) === 1
        || changelogListMarker($line) !== null
        || preg_match(HTML_BLOCK_TAGS, $line) === 1;
}

/**
 * The content column of a list item that starts on the line, or null when it starts none.
 */
function changelogListMarker(string $line): ?int
{
    if (preg_match('/^( {0,3})([-+*]|\d{1,9}[.)])( +|$)/', $line, $match) !== 1
        || preg_match('/^ {0,3}([-*_])( *\1){2,} *$/', $line) === 1) {
        return null;
    }
    $spaces = strlen($match[3]);

    return strlen($match[1]) + strlen($match[2]) + ($spaces >= 1 && $spaces <= 4 ? $spaces : 1);
}

/**
 * Returns why the changelog lacks the unique undated target section first among the release sections, directly below Unreleased when that heading is present.
 */
function changelogViolation(string $changelog, string $target): ?string
{
    $structure = changelogStructure($changelog);
    if ($structure['unprovable'] !== null) {
        return 'the structure cannot be proven: ' . $structure['unprovable'];
    }
    $headings = $structure['headings'];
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
