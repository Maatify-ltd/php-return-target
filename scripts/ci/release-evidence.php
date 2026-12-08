<?php

declare(strict_types=1);

/*
 * File hashes of release archives, and their use as retained Release Artifact Verification evidence.
 *
 *   manifest <dir>
 *       Prints one `<sha256>  <path>` line per regular file under <dir>, sorted by path. A symbolic
 *       link or other non-regular entry prints `NONREGULAR  <path>`, so it can never match a file.
 *   compare <evidence> <package> <version> <sha> <installed-dir>
 *       Fails closed unless the evidence is complete and names exactly this package, version, and
 *       SHA, and every file of <installed-dir> matches the qualified Composer archive, no more
 *       and no less. Exit 1: the evidence is missing, incomplete, or for another target. Exit 3:
 *       the installed content differs from the qualified Composer archive.
 *   matches-git <evidence> <dir>
 *       Exit 0 only when <dir> has exactly the files and hashes the evidence retains for the Git
 *       archive, which shows that the qualified content is intact at its source.
 *
 * Mechanical correspondence only. It does not judge meaning, and it records no semantic verdict.
 */

const RELEASE_FACING_FILES = [
    'composer.json', 'README.md', 'CHANGELOG.md', 'SECURITY.md', 'LICENSE', 'llms.txt',
    'RETURN_TARGET_PACKAGE_REFERENCE.md', 'docs/guides/USAGE_GUIDE.md', 'examples/basic_usage.php',
];

/**
 * @return array<string, string> path => sha256 (or NONREGULAR), sorted by path
 */
function manifestOf(string $directory): array
{
    $root = realpath($directory);
    if ($root === false || !is_dir($root)) {
        fwrite(STDERR, "Not a directory: $directory\n");
        exit(1);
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
            $files[$path] = hash_file('sha256', $entry->getPathname()) ?: 'UNREADABLE';
        }
    }
    ksort($files, SORT_STRING);

    return $files;
}

/**
 * @return array{header: array<string, string>, git: array<string, string>, composer: array<string, string>}|null
 */
function readEvidence(string $path): ?array
{
    $contents = @file_get_contents($path);
    if ($contents === false) {
        return null;
    }
    $evidence = ['header' => [], 'git' => [], 'composer' => []];
    $section = null;
    foreach (preg_split('/\R/', $contents) ?: [] as $line) {
        if ($line === '') {
            continue;
        }
        if ($line === '[git-archive-files]') {
            $section = 'git';
        } elseif ($line === '[composer-archive-files]') {
            $section = 'composer';
        } elseif ($section === null && preg_match('/^([a-z0-9-]+): (.+)$/', $line, $match) === 1) {
            $evidence['header'][$match[1]] = $match[2];
        } elseif ($section !== null && preg_match('/^([0-9a-f]{64})  (.+)$/', $line, $match) === 1) {
            $evidence[$section][$match[2]] = $match[1];
        } else {
            return null;
        }
    }

    return $evidence;
}

function failEvidence(int $code, string $message): never
{
    fwrite(STDERR, "[release-evidence] $message\n");
    exit($code);
}

$arguments = $argv ?? [];
$mode = $arguments[1] ?? '';

if ($mode === 'manifest' && count($arguments) === 3) {
    foreach (manifestOf($arguments[2]) as $path => $hash) {
        printf("%s  %s\n", $hash, $path);
    }
    exit(0);
}

if ($mode === 'compare' && count($arguments) === 7) {
    [, , $evidencePath, $package, $version, $sha, $installed] = $arguments;
    $evidence = readEvidence($evidencePath);
    if ($evidence === null) {
        failEvidence(1, 'the retained Release Artifact Verification evidence is missing or malformed');
    }
    $expected = ['package' => $package, 'target' => $version, 'sha' => $sha];
    foreach ($expected as $key => $value) {
        if (($evidence['header'][$key] ?? null) !== $value) {
            failEvidence(1, "the retained evidence $key is " . json_encode($evidence['header'][$key] ?? null) . ", not $value");
        }
    }
    foreach (['git-archive-sha256', 'composer-archive-sha256'] as $key) {
        if (preg_match('/^[0-9a-f]{64}$/', $evidence['header'][$key] ?? '') !== 1) {
            failEvidence(1, "the retained evidence records no $key");
        }
    }
    foreach (['git', 'composer'] as $archive) {
        foreach (RELEASE_FACING_FILES as $required) {
            if (!isset($evidence[$archive][$required])) {
                failEvidence(1, "the retained $archive archive evidence has no hash for $required");
            }
        }
        $runtime = array_filter(array_keys($evidence[$archive]), static fn(string $path): bool => str_starts_with($path, 'src/'));
        if ($runtime === []) {
            failEvidence(1, "the retained $archive archive evidence has no runtime file under src");
        }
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

fwrite(STDERR, "Usage: release-evidence.php manifest <dir> | compare <evidence> <package> <version> <sha> <installed-dir> | matches-git <evidence> <dir>\n");
exit(2);
