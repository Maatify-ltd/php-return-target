<?php

declare(strict_types=1);

/*
 * Mechanical (A) facts for this package's release candidates, as described in
 * docs/guides/RELEASE_ARTIFACT_VERIFICATION.md: the exact lines that identify the target, the
 * install command, and the lifecycle marker, each present exactly once, and the real undated target
 * section of the changelog, first among its release sections (directly below `[Unreleased]` when
 * present). README and SECURITY are matched lexically. The changelog is read with the maintained
 * CommonMark parser (league/commonmark, Core only), a development tool bound to the candidate's own
 * manifest and installation: the document-level level-2 headings are taken from the parsed
 * document, so an example in code, escaped text, a comment, a list, or a block quote is never
 * mistaken for a heading. Raw HTML that the parser itself identifies (an HTML block or an inline
 * tag) is the only place an h2 element can hide from it: such a heading cannot be placed, so it does
 * not yield A=PASS.
 * The checks interpret no prose and require no wording: whether a statement such as "unpublished"
 * is true, visible, correctly scoped, or competed with is the Lead's review (B) of the same archives.
 */

use Composer\Semver\Semver;
use League\CommonMark\Environment\Environment;
use League\CommonMark\Extension\CommonMark\CommonMarkCoreExtension;
use League\CommonMark\Extension\CommonMark\Node\Block\Heading;
use League\CommonMark\Extension\CommonMark\Node\Block\HtmlBlock;
use League\CommonMark\Extension\CommonMark\Node\Inline\Code;
use League\CommonMark\Extension\CommonMark\Node\Inline\HtmlInline;
use League\CommonMark\Extension\CommonMark\Node\Inline\Link;
use League\CommonMark\Node\Block\Paragraph;
use League\CommonMark\Node\Node;
use League\CommonMark\Parser\MarkdownParser;

$arguments = $argv ?? [];
if (count($arguments) !== 7) {
    fwrite(STDERR, "Usage: check-release-artifact-presentation.php <README.md> <SECURITY.md> <CHANGELOG.md> <target> <format> <candidate-composer.json>\n");
    exit(2);
}
[, $readmePath, $securityPath, $changelogPath, $target, $format, $manifestPath] = $arguments;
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
 * Loads the changelog parser from this checkout's own Composer installation, after checking that the
 * exact candidate manifest (the commit's composer.json, not the checkout's mutable copy) declares it
 * and that the installed version satisfies that declaration. A missing, mismatched, or undeclared
 * tool stops the check; nothing falls back to another vendor directory.
 *
 * @return array{version: string, source: string}
 */
function bindParser(string $root, string $manifestPath): array
{
    $stop = static function (string $reason): never {
        fwrite(STDERR, "The changelog parser is not bound to the candidate: $reason; there is no mechanical PASS.\n");
        exit(1);
    };
    $manifest = json_decode((string) @file_get_contents($manifestPath), true);
    $development = is_array($manifest) ? ($manifest['require-dev'] ?? null) : null;
    $constraint = is_array($development) ? ($development['league/commonmark'] ?? null) : null;
    if (!is_string($constraint)) {
        $stop('the candidate manifest does not declare league/commonmark in require-dev');
    }
    $installedFile = "$root/vendor/composer/installed.json";
    if (!is_file("$root/vendor/autoload.php") || !is_file($installedFile)) {
        $stop('this checkout has no installed development dependencies (run composer install in the candidate checkout)');
    }
    require_once "$root/vendor/autoload.php";
    $installed = json_decode((string) file_get_contents($installedFile), true);
    $package = null;
    $entries = is_array($installed) ? ($installed['packages'] ?? null) : null;
    foreach (is_array($entries) ? $entries : [] as $entry) {
        if (is_array($entry) && ($entry['name'] ?? null) === 'league/commonmark') {
            $package = $entry;
        }
    }
    if ($package === null || !is_string($package['version'] ?? null)) {
        $stop('league/commonmark is not installed');
    }
    $version = ltrim($package['version'], 'v');
    if (!class_exists(Semver::class) || !Semver::satisfies($version, $constraint)) {
        $stop("installed league/commonmark $version does not satisfy $constraint declared by the candidate");
    }
    if (!class_exists(MarkdownParser::class)) {
        $stop('the parser cannot be loaded from this installation');
    }
    $source = $package['source'] ?? null;
    $reference = is_array($source) ? ($source['reference'] ?? null) : null;

    return ['version' => $version, 'source' => is_string($reference) ? $reference : 'unknown'];
}

/**
 * Whether raw HTML that the parser identified contains an h2 start tag. This is not a search of the
 * document text: code spans, escaped text, and comments never reach it.
 */
function htmlHasH2Element(string $html): bool
{
    return preg_match('#<h2[\s>/]#i', (string) preg_replace('/<!--.*?-->/s', '', $html)) === 1;
}

/**
 * The plain text of a heading's inline content, as the document shows it: comments are not shown,
 * and a link is kept with its brackets (a reference link) or its destination (an inline link), so
 * the text is the exact heading and nothing is dropped.
 */
function inlineHeadingText(Node $node): string
{
    $text = '';
    foreach ($node->children() as $child) {
        if ($child instanceof Link) {
            $label = inlineHeadingText($child);
            $text .= $child->data->has('reference') ? "[$label]" : "[$label](" . $child->getUrl() . ')';
        } elseif ($child instanceof HtmlInline) {
            if (!str_starts_with($child->getLiteral(), '<!--')) {
                $text .= $child->getLiteral();
            }
        } elseif ($child instanceof \League\CommonMark\Node\Inline\Text || $child instanceof Code) {
            $text .= $child->getLiteral();
        } else {
            $text .= inlineHeadingText($child);
        }
    }

    return $text;
}

/**
 * Reads the changelog with the CommonMark parser and lists the texts of the document-level level-2
 * headings. Headings inside lists, block quotes, code, and comments are not document-level. Raw
 * HTML that the parser identifies, a block or the inline tags of a paragraph or heading, is parsed
 * as HTML: an actual h2 element is a rendered heading that this check cannot place, so uniqueness
 * and position cannot be proven and it is reported as unprovable.
 *
 * @return array{headings: list<string>, unprovable: ?string}
 */
function changelogStructure(string $changelog): array
{
    $environment = new Environment([]);
    $environment->addExtension(new CommonMarkCoreExtension());
    $document = (new MarkdownParser($environment))->parse($changelog);

    $headings = [];
    foreach ($document->children() as $block) {
        if ($block instanceof Heading && $block->getLevel() === 2) {
            $headings[] = trim(inlineHeadingText($block));
        }
    }

    $unprovable = null;
    foreach ($document->iterator() as $node) {
        $html = null;
        if ($node instanceof HtmlBlock) {
            $html = $node->getLiteral();
        } elseif ($node instanceof Paragraph || $node instanceof Heading) {
            // Inline tags in document order; every other inline is neutral text, so the tags keep
            // the context a browser gives them, such as a text-only element that is still open.
            $sequence = '';
            $hasHtml = false;
            foreach ($node->iterator() as $inline) {
                if ($inline instanceof HtmlInline) {
                    $sequence .= $inline->getLiteral();
                    $hasHtml = true;
                } elseif (!$inline->hasChildren()) {
                    $sequence .= 'x';
                }
            }
            $html = $hasHtml ? $sequence : null;
        }
        if ($html !== null && htmlHasH2Element($html)) {
            $unprovable = 'a raw HTML h2 element is a rendered heading that this check cannot place';
        }
    }

    return ['headings' => $headings, 'unprovable' => $unprovable];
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

$parser = bindParser(dirname(__DIR__, 2), $manifestPath);
printf("[release-artifact] %s archive changelog parser: league/commonmark %s (source %s)\n", $format, $parser['version'], $parser['source']);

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
