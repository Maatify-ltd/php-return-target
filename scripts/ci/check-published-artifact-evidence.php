<?php

declare(strict_types=1);

/*
 * Checks the Composer evidence for Published Artifact Verification: the channel metadata for the
 * exact version, and the package Composer actually installed. It fails closed when the metadata
 * exposes no dist, when Composer installed from source, or when any reference differs from the
 * qualified SHA. Missing, empty, or conflicting evidence fails. See
 * docs/guides/PUBLISHED_ARTIFACT_VERIFICATION.md.
 */

$arguments = $argv ?? [];
if (count($arguments) !== 8) {
    fwrite(STDERR, "Usage: check-published-artifact-evidence.php <metadata.json> <installed.json> <composer.lock> <package> <version> <sha> <inspected-dir>\n");
    exit(2);
}

[, $metadataPath, $installedPath, $lockPath, $package, $version, $sha, $inspectedDir] = $arguments;

function fail(string $message): never
{
    fwrite(STDERR, "[published-artifact] FAIL: $message.\n");
    exit(1);
}

/**
 * @return array<mixed>
 */
function readJson(string $path, string $label): array
{
    $contents = @file_get_contents($path);
    $data = $contents === false ? null : json_decode($contents, true);

    if (!is_array($data)) {
        fail("$label is missing or is not valid JSON");
    }

    return $data;
}

/**
 * Finds the entry for $package in a Composer package list.
 *
 * @param array<mixed> $packages
 * @return array<mixed>
 */
function packageEntry(array $packages, string $package, string $label): array
{
    $entries = array_values(array_filter(
        $packages,
        static fn(mixed $entry): bool => is_array($entry) && ($entry['name'] ?? null) === $package,
    ));

    if (count($entries) !== 1) {
        fail("$label does not contain exactly one entry for $package");
    }

    return $entries[0];
}

/**
 * Returns the type, URL, and reference of a dist or source entry, or null when it is absent.
 *
 * @param array<mixed> $entry
 * @return array{type: string, url: string, reference: string}|null
 */
function origin(array $entry, string $kind): ?array
{
    $origin = $entry[$kind] ?? null;

    if ($origin === null) {
        return null;
    }

    $type = is_array($origin) ? ($origin['type'] ?? null) : null;
    $url = is_array($origin) ? ($origin['url'] ?? null) : null;
    $reference = is_array($origin) ? ($origin['reference'] ?? null) : null;

    if (!is_string($type) || !is_string($url) || !is_string($reference)
        || $type === '' || $url === '' || $reference === '') {
        fail("the $kind entry for the package is incomplete");
    }

    return ['type' => $type, 'url' => $url, 'reference' => $reference];
}

$expectedVersions = [$version, "v$version"];

$metadata = readJson($metadataPath, 'the channel metadata');
$versions = $metadata['versions'] ?? null;

if (($metadata['name'] ?? null) !== $package || !is_array($versions) || count($versions) !== 1
    || !in_array($versions[0], $expectedVersions, true)) {
    fail("the channel metadata does not describe exactly $package $version");
}

$metadataDist = origin($metadata, 'dist');
$metadataSource = origin($metadata, 'source');

if ($metadataDist === null) {
    fail('the channel exposes no dist for this version; source-only verification needs a qualified decision record, which this package does not have');
}
if ($metadataDist['reference'] !== $sha) {
    fail("the channel dist reference {$metadataDist['reference']} is not the qualified SHA $sha");
}
if ($metadataSource !== null && $metadataSource['reference'] !== $sha) {
    fail("the channel source reference {$metadataSource['reference']} is not the qualified SHA $sha");
}

$installedData = readJson($installedPath, 'vendor/composer/installed.json');
$installed = packageEntry(
    is_array($installedData['packages'] ?? null) ? $installedData['packages'] : [],
    $package,
    'vendor/composer/installed.json',
);

if (!in_array($installed['version'] ?? null, $expectedVersions, true)) {
    fail("Composer installed version " . json_encode($installed['version'] ?? null) . " instead of $version");
}

$mode = $installed['installation-source'] ?? null;
if ($mode !== 'dist') {
    fail('Composer installed the package from ' . json_encode($mode) . ', not dist');
}

// The declared install path must be the directory whose content this verification compares.
$installPath = $installed['install-path'] ?? null;
if (!is_string($installPath) || $installPath === '') {
    fail('vendor/composer/installed.json records no install path for the package');
}
$declaredDir = realpath(dirname($installedPath) . '/' . $installPath);
$actualDir = realpath($inspectedDir);
if ($declaredDir === false || $actualDir === false || $declaredDir !== $actualDir) {
    fail('the install path ' . json_encode($installPath, JSON_UNESCAPED_SLASHES) . ' is not the inspected package directory');
}

$installedDist = origin($installed, 'dist');
$installedSource = origin($installed, 'source');

if ($installedDist !== $metadataDist) {
    fail('the installed dist type, URL, or reference differs from the channel metadata');
}
if ($installedSource !== $metadataSource) {
    fail('the installed source type, URL, or reference differs from the channel metadata');
}

$lock = readJson($lockPath, 'composer.lock');
$locked = packageEntry(is_array($lock['packages'] ?? null) ? $lock['packages'] : [], $package, 'composer.lock');

if (!in_array($locked['version'] ?? null, $expectedVersions, true)) {
    fail('composer.lock records version ' . json_encode($locked['version'] ?? null) . " instead of $version");
}
if (origin($locked, 'dist') !== $metadataDist || origin($locked, 'source') !== $metadataSource) {
    fail('composer.lock does not record the same dist and source as the channel metadata');
}

echo '[published-artifact] evidence ', json_encode([
    'name' => $package,
    'version' => $installed['version'],
    'installation-source' => $mode,
    'install-path' => $installPath,
    'inspected-path' => $actualDir,
    'dist' => $installedDist,
    'source' => $installedSource,
], JSON_UNESCAPED_SLASHES), "\n";
