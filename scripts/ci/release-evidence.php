<?php

declare(strict_types=1);

/*
 * File hashes of release archives, and their use as retained Release Artifact Verification evidence.
 *
 *   manifest <dir>
 *       Prints one `<sha256>  <path>` line per regular file under <dir>, sorted by path. A symbolic
 *       link, special file, or unreadable file fails closed (exit 1): the distribution contract
 *       ships regular files only, so such an entry can never be retained as evidence.
 *   prohibited <dir>
 *       Prints every entry under <dir>, files and directories (empty ones included), that the
 *       distribution contract prohibits, one path per line. Exit 0 when it prints nothing.
 *   validate <evidence> <package> <version> <sha>
 *       Exit 0 only when the evidence is well formed, complete, internally consistent, and names
 *       exactly this package, version, and SHA. Exit 1 otherwise.
 *   compare <evidence> <package> <version> <sha> <installed-dir>
 *       Fails closed unless the evidence is well formed and complete and names exactly this package,
 *       version, and SHA, and every file of <installed-dir> matches the qualified Composer archive,
 *       no more and no less. Exit 1: the evidence is missing, malformed, inconsistent, or for
 *       another target. Exit 3: the installed content differs from the qualified Composer archive.
 *   matches-git <evidence> <dir>
 *       Exit 0 only when <dir> has exactly the files and hashes the evidence retains for the Git
 *       archive, which shows that the evidence corresponds to the qualified source content.
 *   acceptance <acceptance-file> <evidence> <package> <version> <sha>
 *       Exit 0 only when the existing Lead acceptance record states the result of every release
 *       presentation obligation (`A=PASS` for each A component, `B=PASS` for each B component) and
 *       one Release Artifact Verification PASS naming this package, version, SHA, and the SHA-256
 *       of this exact evidence file, with no failing, pending, or conflicting statement. It
 *       consumes the Lead's recorded result; it neither judges nor derives it.
 *
 * Mechanical correspondence only. It does not judge meaning, and it records no semantic verdict.
 */

const RELEASE_FACING_FILES = [
    'composer.json', 'README.md', 'CHANGELOG.md', 'SECURITY.md', 'LICENSE', 'llms.txt',
    'RETURN_TARGET_PACKAGE_REFERENCE.md', 'docs/guides/USAGE_GUIDE.md', 'examples/basic_usage.php',
];

// The mechanical (A) components every verified candidate reports, in the order RAV writes them.
const MECHANICAL_OBLIGATIONS = [
    'RP-MANIFEST', 'RP-FILES', 'RP-DIST', 'RP-CL-STRUCT', 'RP-ID-TARGET', 'RP-INSTALL', 'RP-SEC-LIFECYCLE',
];

/**
 * Whether a path, or any directory on it, is prohibited from a release archive: dependency and
 * lock files, version control and editor state, and secret or key files. This single list serves
 * Release Artifact Verification, the retained evidence, and Published Artifact Verification.
 */
function prohibitedPath(string $path): bool
{
    foreach (explode('/', $path) as $name) {
        if (in_array($name, ['vendor', 'composer.lock', '.git', '.idea', '.env', 'auth.json'], true)
            || str_starts_with($name, '.env.') || str_ends_with($name, '.pem') || str_ends_with($name, '.key')) {
            return true;
        }
    }

    return false;
}

/**
 * Whether a path can be written to, and read back from, the line-oriented evidence unchanged.
 */
function representablePath(string $path): bool
{
    return $path !== '' && preg_match('/[\x00-\x1f\x7f]/', $path) !== 1;
}

const EVIDENCE_HEADER_KEYS = [
    'release-artifact-evidence', 'package', 'target', 'sha', 'git-archive-sha256', 'composer-archive-sha256',
];

/**
 * Lists every entry under a directory, files and directories, as relative paths.
 *
 * @return list<string>
 */
function entriesOf(string $directory): array
{
    $root = is_link($directory) ? false : realpath($directory);
    if ($root === false || !is_dir($root)) {
        failEvidence(1, "Not a directory (or a symbolic link): $directory");
    }
    $entries = [];
    $iterator = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($root, FilesystemIterator::SKIP_DOTS),
        RecursiveIteratorIterator::SELF_FIRST,
    );
    foreach ($iterator as $entry) {
        /** @var SplFileInfo $entry */
        $entries[] = substr($entry->getPathname(), strlen($root) + 1);
    }
    sort($entries, SORT_STRING);

    return $entries;
}

/**
 * @return array<string, string> path => sha256, sorted by path
 */
function manifestOf(string $directory): array
{
    $root = is_link($directory) ? false : realpath($directory);
    if ($root === false || !is_dir($root)) {
        failEvidence(1, "Not a directory (or a symbolic link): $directory");
    }
    $files = [];
    $iterator = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($root, FilesystemIterator::SKIP_DOTS),
        RecursiveIteratorIterator::SELF_FIRST,
    );
    foreach ($iterator as $entry) {
        /** @var SplFileInfo $entry */
        $path = substr($entry->getPathname(), strlen($root) + 1);
        if ($entry->isLink() || (!$entry->isFile() && !$entry->isDir())) {
            $files[$path] = 'NONREGULAR';
        } elseif ($entry->isFile()) {
            $hash = hash_file('sha256', $entry->getPathname());
            $files[$path] = $hash === false ? 'UNREADABLE' : $hash;
        }
    }
    ksort($files, SORT_STRING);

    return $files;
}

/**
 * Parses the evidence strictly: a fixed header with each key once, then each section exactly once
 * and in order, with unique relative paths and well-formed hashes. Returns null on any deviation.
 *
 * @return array{header: array<string, string>, results: array<string, string>, git: array<string, string>, composer: array<string, string>}|null
 */
function readEvidence(string $path): ?array
{
    $contents = @file_get_contents($path);
    if ($contents === false || $contents === '' || !str_ends_with($contents, "\n")) {
        return null;
    }
    $evidence = ['header' => [], 'results' => [], 'git' => [], 'composer' => []];
    $sections = ['[mechanical-results]' => 'results', '[git-archive-files]' => 'git', '[composer-archive-files]' => 'composer'];
    $order = array_keys($sections);
    $seen = [];
    $section = null;
    $lines = explode("\n", substr($contents, 0, -1));
    foreach ($lines as $line) {
        if (isset($sections[$line])) {
            if (in_array($line, $seen, true) || $line !== ($order[count($seen)] ?? null)) {
                return null;
            }
            $seen[] = $line;
            $section = $sections[$line];
        } elseif ($section === null && preg_match('/^([a-z0-9-]+): (.+)$/', $line, $match) === 1) {
            if (!in_array($match[1], EVIDENCE_HEADER_KEYS, true) || isset($evidence['header'][$match[1]])) {
                return null;
            }
            $evidence['header'][$match[1]] = $match[2];
        } elseif ($section === 'results' && preg_match('/^(RP-[A-Z-]+) A=PASS$/', $line, $match) === 1) {
            if (isset($evidence['results'][$match[1]])) {
                return null;
            }
            $evidence['results'][$match[1]] = 'PASS';
        } elseif (($section === 'git' || $section === 'composer') && preg_match('/^([0-9a-f]{64})  (.+)$/', $line, $match) === 1) {
            $relative = $match[2];
            if (isset($evidence[$section][$relative]) || str_starts_with($relative, '/')
                || in_array('..', explode('/', $relative), true) || in_array('', explode('/', $relative), true)) {
                return null;
            }
            $evidence[$section][$relative] = $match[1];
        } else {
            return null;
        }
    }
    if (count($seen) !== count($order) || array_keys($evidence['header']) !== EVIDENCE_HEADER_KEYS) {
        return null;
    }

    return $evidence;
}

/**
 * Checks that the evidence is complete and internally consistent for this package, version and SHA.
 *
 * @param array{header: array<string, string>, results: array<string, string>, git: array<string, string>, composer: array<string, string>} $evidence
 */
function evidenceFailure(array $evidence, string $package, string $version, string $sha): ?string
{
    if (($evidence['header']['release-artifact-evidence'] ?? null) !== '1') {
        return 'the retained evidence has an unsupported schema version';
    }
    foreach (['package' => $package, 'target' => $version, 'sha' => $sha] as $key => $value) {
        if (($evidence['header'][$key] ?? null) !== $value) {
            return "the retained evidence $key is " . json_encode($evidence['header'][$key] ?? null) . ", not $value";
        }
    }
    foreach (['git-archive-sha256', 'composer-archive-sha256'] as $key) {
        if (preg_match('/^[0-9a-f]{64}$/', $evidence['header'][$key] ?? '') !== 1) {
            return "the retained evidence records no $key";
        }
    }
    foreach (MECHANICAL_OBLIGATIONS as $obligation) {
        if (($evidence['results'][$obligation] ?? null) !== 'PASS') {
            return "the retained evidence records no mechanical PASS for $obligation";
        }
    }
    if (array_keys($evidence['results']) !== MECHANICAL_OBLIGATIONS) {
        return 'the retained evidence records unexpected mechanical results';
    }
    foreach (['git', 'composer'] as $archive) {
        foreach (RELEASE_FACING_FILES as $required) {
            if (!isset($evidence[$archive][$required])) {
                return "the retained $archive archive evidence has no hash for $required";
            }
        }
        foreach (array_keys($evidence[$archive]) as $path) {
            if (prohibitedPath($path)) {
                return "the retained $archive archive evidence lists the prohibited path $path";
            }
        }
    }
    // Both archives were verified against the same source, so the release-facing and runtime files
    // must carry the same bytes in both.
    $isRuntime = static fn(string $path): bool => str_starts_with($path, 'src/');
    $gitRuntime = array_filter($evidence['git'], static fn(string $hash, string $path): bool => $isRuntime($path), ARRAY_FILTER_USE_BOTH);
    $composerRuntime = array_filter($evidence['composer'], static fn(string $hash, string $path): bool => $isRuntime($path), ARRAY_FILTER_USE_BOTH);
    if ($gitRuntime === []) {
        return 'the retained evidence has no runtime file under src';
    }
    if ($gitRuntime !== $composerRuntime) {
        return 'the retained evidence lists different runtime files or hashes for the Git and Composer archives';
    }
    foreach (RELEASE_FACING_FILES as $required) {
        if ($evidence['git'][$required] !== $evidence['composer'][$required]) {
            return "the retained evidence lists different hashes for $required in the Git and Composer archives";
        }
    }

    return null;
}

function failEvidence(int $code, string $message): never
{
    fwrite(STDERR, "[release-evidence] $message\n");
    exit($code);
}

/**
 * Returns why the Lead acceptance record does not carry the complete result of exactly this
 * evidence, or null. The record is the Lead's existing work-record text, copied as written. It must
 * state the result of every release presentation obligation in the vocabulary that the verifier
 * itself prints (`<id> A=PASS`, `<id> A=PASS B=PASS`, `<id> B=PASS`), so an A-only, pending, failing
 * or missing B result can never be read as acceptance, and one overall Release Artifact
 * Verification PASS that names the package, target, SHA, and the evidence SHA-256 on the same line.
 * Nothing here judges meaning or identifies a reviewer: it only requires that the Lead's recorded
 * result is complete, unambiguous, and about this evidence.
 */
function acceptanceFailure(string $record, string $package, string $version, string $sha, string $evidenceHash): ?string
{
    if (trim($record) === '') {
        return 'the Lead acceptance record is empty';
    }
    $token = static fn(string $text, string $value): bool => preg_match('/(?<![A-Za-z0-9.\-])' . preg_quote($value, '/') . '(?![A-Za-z0-9\-]|\.[A-Za-z0-9])/', $text) === 1;
    foreach (['package' => $package, 'target' => $version, 'SHA' => $sha, 'retained evidence SHA-256' => $evidenceHash] as $label => $value) {
        if (!$token($record, $value)) {
            return "the Lead acceptance record does not name the $label $value";
        }
    }

    $failure = '/\b(NOT PASS|FAIL|FAILED|PENDING|UNRESOLVED|REJECTED|REQUIRED|REVIEW-REQUIRED|TBD|TODO)\b/i';
    $components = [
        'RP-MANIFEST' => ['A'], 'RP-FILES' => ['A'], 'RP-DIST' => ['A'], 'RP-CL-STRUCT' => ['A'],
        'RP-ID-TARGET' => ['A', 'B'], 'RP-INSTALL' => ['A', 'B'], 'RP-SEC-LIFECYCLE' => ['A', 'B'],
        'RP-NO-FALSE-PUB' => ['B'], 'RP-TIME-SCOPE' => ['B'], 'RP-CL-SEMANTIC' => ['B'],
    ];
    $stated = [];
    $overall = 0;
    foreach (preg_split('/\R/', $record) ?: [] as $line) {
        $isLabel = preg_match('/\b(Release Artifact Verification|RAV)\b/i', $line) === 1;
        $isObligation = preg_match('/^[\s>*\-`|]*(RP-[A-Z-]+)\b/', $line, $match) === 1;
        if (!$isLabel && !$isObligation && preg_match('/\bRP-[A-Z-]+\b/', $line) !== 1) {
            continue;
        }
        if (preg_match($failure, $line) === 1) {
            return 'the Lead acceptance record states a failing, pending, or unresolved Release Artifact Verification result: ' . trim($line);
        }
        if ($isObligation) {
            $id = $match[1];
            if (!isset($components[$id])) {
                return "the Lead acceptance record names the unknown obligation $id";
            }
            if (isset($stated[$id])) {
                return "the Lead acceptance record states $id more than once";
            }
            foreach ($components[$id] as $component) {
                if (preg_match('/\b' . $component . '=PASS\b/', $line) !== 1) {
                    return "the Lead acceptance record does not state $id $component=PASS";
                }
            }
            $stated[$id] = true;
        } elseif ($isLabel && preg_match('/\bPASS\b/', $line) === 1) {
            foreach ([$package, $version, $sha, $evidenceHash] as $value) {
                if (!$token($line, $value)) {
                    return 'the Lead acceptance record states a Release Artifact Verification PASS that does not name this package, target, SHA, and evidence on the same line';
                }
            }
            $overall++;
        }
    }
    foreach (array_keys($components) as $id) {
        if (!isset($stated[$id])) {
            return "the Lead acceptance record states no result for $id";
        }
    }

    return $overall === 1 ? null : 'the Lead acceptance record must state exactly one Release Artifact Verification PASS for this candidate';
}

$arguments = $argv ?? [];
$mode = $arguments[1] ?? '';

if ($mode === 'manifest' && count($arguments) === 3) {
    $manifest = manifestOf($arguments[2]);
    foreach ($manifest as $path => $hash) {
        if ($hash === 'NONREGULAR' || $hash === 'UNREADABLE') {
            failEvidence(1, "the archive entry $path is a symbolic link, special file, or unreadable file ($hash)");
        }
        if (!representablePath($path)) {
            failEvidence(1, 'the archive has a path that the evidence cannot represent (a control character in ' . json_encode($path) . ')');
        }
    }
    foreach ($manifest as $path => $hash) {
        printf("%s  %s\n", $hash, $path);
    }
    exit(0);
}

if ($mode === 'prohibited' && count($arguments) === 3) {
    foreach (entriesOf($arguments[2]) as $entry) {
        if (prohibitedPath($entry)) {
            echo $entry, "\n";
        }
    }
    exit(0);
}

if ($mode === 'validate' && count($arguments) === 6) {
    [, , $evidencePath, $package, $version, $sha] = $arguments;
    $evidence = readEvidence($evidencePath);
    if ($evidence === null) {
        failEvidence(1, 'the retained Release Artifact Verification evidence is missing or malformed');
    }
    $failure = evidenceFailure($evidence, $package, $version, $sha);
    if ($failure !== null) {
        failEvidence(1, $failure);
    }
    exit(0);
}

if ($mode === 'compare' && count($arguments) === 7) {
    [, , $evidencePath, $package, $version, $sha, $installed] = $arguments;
    $evidence = readEvidence($evidencePath);
    if ($evidence === null) {
        failEvidence(1, 'the retained Release Artifact Verification evidence is missing or malformed');
    }
    $failure = evidenceFailure($evidence, $package, $version, $sha);
    if ($failure !== null) {
        failEvidence(1, $failure);
    }

    $actual = manifestOf($installed);
    $differences = [];
    foreach (entriesOf($installed) as $entry) {
        if (prohibitedPath($entry)) {
            $differences[] = "prohibited $entry";
        }
    }
    foreach ($evidence['composer'] as $path => $hash) {
        if (($actual[$path] ?? null) !== $hash) {
            $differences[] = ($actual[$path] ?? null) === null ? "missing $path" : "differs $path";
        }
    }
    foreach (array_diff_key($actual, $evidence['composer']) as $path => $hash) {
        $differences[] = "unexpected $path";
    }
    if ($differences !== []) {
        failEvidence(3, 'the installed content does not match the qualified Composer archive: ' . implode(', ', array_slice($differences, 0, 10)));
    }
    printf("[release-evidence] %d installed files match the qualified Composer archive of %s\n", count($actual), $sha);
    exit(0);
}

if ($mode === 'matches-git' && count($arguments) === 4) {
    $evidence = readEvidence($arguments[2]);
    exit($evidence !== null && $evidence['git'] !== [] && manifestOf($arguments[3]) === $evidence['git'] ? 0 : 1);
}

if ($mode === 'acceptance' && count($arguments) === 7) {
    [, , $acceptancePath, $evidencePath, $package, $version, $sha] = $arguments;
    $record = is_file($acceptancePath) ? file_get_contents($acceptancePath) : false;
    $evidenceHash = is_file($evidencePath) ? hash_file('sha256', $evidencePath) : false;
    if ($record === false || $evidenceHash === false) {
        failEvidence(1, 'the Lead acceptance record or the retained evidence is not a readable file');
    }
    $failure = acceptanceFailure($record, $package, $version, $sha, $evidenceHash);
    if ($failure !== null) {
        failEvidence(1, $failure);
    }
    printf("[release-evidence] the Lead acceptance record names %s %s at %s and evidence sha256 %s\n", $package, $version, $sha, $evidenceHash);
    exit(0);
}

fwrite(STDERR, "Usage: release-evidence.php manifest <dir> | prohibited <dir> | validate <evidence> <package> <version> <sha> | compare <evidence> <package> <version> <sha> <installed-dir> | matches-git <evidence> <dir> | acceptance <acceptance-file> <evidence> <package> <version> <sha>\n");
exit(2);
