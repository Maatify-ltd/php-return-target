<?php

declare(strict_types=1);

/*
 * File hashes of release archives, and their use as retained Release Artifact Verification evidence.
 *
 *   manifest <dir>
 *       Prints one `<sha256>  <path>` line per regular file under <dir>, sorted by path. A symbolic
 *       link, special file, or unreadable file fails closed (exit 1): the distribution contract
 *       ships regular files only, so such an entry can never be retained as evidence.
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
 *       Exit 0 only when the existing Lead acceptance record names this package, version, SHA, and
 *       the SHA-256 of this exact evidence file, and states a Release Artifact Verification PASS
 *       with no conflicting failure statement. It consumes the record; it does not judge it.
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

const EVIDENCE_HEADER_KEYS = [
    'release-artifact-evidence', 'package', 'target', 'sha', 'git-archive-sha256', 'composer-archive-sha256',
];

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
            if (preg_match('#(^|/)(vendor|\.git|\.idea)(/|$)#', $path) === 1 || in_array($path, ['composer.lock', 'auth.json'], true)) {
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
 * Returns why the Lead acceptance record does not accept exactly this evidence, or null.
 */
function acceptanceFailure(string $record, string $package, string $version, string $sha, string $evidenceHash): ?string
{
    if (trim($record) === '') {
        return 'the Lead acceptance record is empty';
    }
    $token = static fn(string $value): bool => preg_match('/(?<![A-Za-z0-9.\-])' . preg_quote($value, '/') . '(?![A-Za-z0-9\-]|\.[A-Za-z0-9])/', $record) === 1;
    foreach (['package' => $package, 'target' => $version, 'SHA' => $sha, 'retained evidence SHA-256' => $evidenceHash] as $label => $value) {
        if (!$token($value)) {
            return "the Lead acceptance record does not name the $label $value";
        }
    }
    $accepted = false;
    foreach (preg_split('/\R/', $record) ?: [] as $line) {
        if (preg_match('/\b(Release Artifact Verification|RAV)\b/', $line) !== 1) {
            continue;
        }
        if (preg_match('/\b(NOT PASS|FAIL|FAILED|UNRESOLVED|REJECTED)\b/', $line) === 1) {
            return 'the Lead acceptance record states a Release Artifact Verification failure';
        }
        $accepted = $accepted || preg_match('/\bPASS\b/', $line) === 1;
    }

    return $accepted ? null : 'the Lead acceptance record states no Release Artifact Verification PASS';
}

$arguments = $argv ?? [];
$mode = $arguments[1] ?? '';

if ($mode === 'manifest' && count($arguments) === 3) {
    $manifest = manifestOf($arguments[2]);
    foreach ($manifest as $path => $hash) {
        if ($hash === 'NONREGULAR' || $hash === 'UNREADABLE') {
            failEvidence(1, "the archive entry $path is a symbolic link, special file, or unreadable file ($hash)");
        }
    }
    foreach ($manifest as $path => $hash) {
        printf("%s  %s\n", $hash, $path);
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

fwrite(STDERR, "Usage: release-evidence.php manifest <dir> | validate <evidence> <package> <version> <sha> | compare <evidence> <package> <version> <sha> <installed-dir> | matches-git <evidence> <dir> | acceptance <acceptance-file> <evidence> <package> <version> <sha>\n");
exit(2);
