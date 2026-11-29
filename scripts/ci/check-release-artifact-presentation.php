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
const FENCE_LIKE_PATTERN = '/^\h*(`{3,}|~{3,})/';
const FENCE_PATTERN = '/^```[A-Za-z0-9_+-]*$/';
const HTML_START_PATTERN = '#<(?=[A-Za-z/!?])#';
const HTML_TAG_PATTERN = '#\G<(/?)([A-Za-z][A-Za-z0-9-]*)((?:\s+[A-Za-z-]+(?:="[^"<>]*")?)*)\s*/?>#';
const HTML_ATTRIBUTE_PATTERN = '#([A-Za-z-]+)(?:="[^"<>]*")?#';
const ALLOWED_HTML_TAGS = ['div', 'picture', 'source', 'img', 'br'];
const ALLOWED_HTML_ATTRIBUTES = ['align', 'media', 'srcset', 'alt', 'src'];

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
 * Returns why one line outside code fences uses raw HTML beyond the allowed list, or null.
 */
function htmlViolation(string $line, int $number): ?string
{
    if (preg_match_all(HTML_START_PATTERN, $line, $starts, PREG_OFFSET_CAPTURE) === 0) {
        return null;
    }
    foreach ($starts[0] as [, $offset]) {
        if (preg_match(HTML_TAG_PATTERN, $line, $tag, 0, $offset) !== 1) {
            return "line $number uses an HTML comment, declaration, or incomplete tag";
        }
        $attributes = preg_match_all(HTML_ATTRIBUTE_PATTERN, $tag[3], $names) > 0 ? $names[1] : [];
        $closingWithAttributes = $tag[1] === '/' && $attributes !== [];
        if (
            $closingWithAttributes
            || !in_array(strtolower($tag[2]), ALLOWED_HTML_TAGS, true)
            || array_diff(array_map('strtolower', $attributes), ALLOWED_HTML_ATTRIBUTES) !== []
        ) {
            return "line $number uses raw HTML outside the allowed tags and attributes";
        }
    }

    return null;
}

/**
 * Checks code fences and raw HTML, and returns the lines that belong to a fence.
 *
 * Every fence-like line must be an unindented three-backtick fence. Fences open and close in order
 * and do not nest, so a fence opener inside an open fence is rejected. Lines outside fences may
 * use only the allowed HTML tags and attributes.
 *
 * @param list<string> $lines
 * @return array<int, true>|string the fenced line indexes, or a violation
 */
function layout(array $lines): array|string
{
    $fenced = [];
    $open = false;
    foreach ($lines as $index => $line) {
        $number = $index + 1;
        if (preg_match(FENCE_LIKE_PATTERN, $line) === 1) {
            if (preg_match(FENCE_PATTERN, $line) !== 1) {
                return "line $number is not an unindented three-backtick fence";
            }
            if ($open && $line !== '```') {
                return "line $number opens a fence inside another fence";
            }
            $fenced[$index] = true;
            $open = !$open;
            continue;
        }
        if ($open) {
            $fenced[$index] = true;
            continue;
        }
        $violation = htmlViolation($line, $number);
        if ($violation !== null) {
            return $violation;
        }
    }

    return $open ? 'a code fence is not closed' : $fenced;
}

/**
 * Returns why the README breaks the install contract, or null when it complies.
 */
function readmeViolation(string $readme, string $target): ?string
{
    $lines = preg_split('/\R/', $readme) ?: [];
    $fenced = layout($lines);
    if (is_string($fenced)) {
        return $fenced;
    }

    $marker = "**Release artifact target — `$target` (Release Candidate)**";
    if (exactLineCount($lines, $marker) !== 1) {
        return 'the target marker line must appear exactly once';
    }
    if (isset($fenced[array_search($marker, $lines, true)])) {
        return 'the target marker line must be outside code fences';
    }
    $statement = "At qualification, `$target` is unpublished.";
    if (substr_count($readme, $statement) !== 1) {
        return 'the unpublished statement must appear exactly once';
    }
    foreach ($lines as $index => $text) {
        if (str_contains($text, $statement) && isset($fenced[$index])) {
            return 'the unpublished statement must be outside code fences';
        }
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
    $fenced = layout($lines);
    if (is_string($fenced)) {
        return $fenced;
    }
    $marker = "Release artifact target: `$target` (Release Candidate).";
    if (exactLineCount($lines, $marker) !== 1) {
        return 'the target marker line must appear exactly once';
    }
    if (isset($fenced[array_search($marker, $lines, true)])) {
        return 'the target marker line must be outside code fences';
    }
    if (exactLineCount($lines, APPROVED_STABLE_LINE) !== 1) {
        return 'the Stable absence line must appear exactly once';
    }
    if (isset($fenced[array_search(APPROVED_STABLE_LINE, $lines, true)])) {
        return 'the Stable absence line must be outside code fences';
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
