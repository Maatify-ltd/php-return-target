<?php

declare(strict_types=1);

/**
 * Qualifies the actual interpreter for Stable PHP verification, before any package check runs.
 *
 * The canonical per-minor floors belong to the pinned PHP Runtime Security Standard and are read
 * from its local copy, so this gate holds no second floor table. A minor without a canonical floor
 * qualifies only with official php.net evidence for the exact actual patch, recorded for the
 * pinned policy snapshot (standard, version, adoption commit) in scripts/ci/php-security-evidence.json.
 * A patch the evidence does not list explicitly never qualifies by inference from a lower patch.
 * The gate refuses a minor mismatch, a prerelease or suffixed build, an EOL or unknown branch, and
 * missing, malformed, conflicting or uncovered evidence.
 */

const FLOOR_STANDARD = 'docs/php-engineering-standards/standards/php/PHP_RUNTIME_SECURITY_STANDARD.md';
const ADOPTION_MANIFEST = 'docs/php-engineering-standards/STANDARDS_MANIFEST.md';
const EVIDENCE_FILE = 'scripts/ci/php-security-evidence.json';

/**
 * Reads the canonical floors table (minor => minimum accepted patch) from the Standard.
 *
 * @return array<string, string>
 */
function parseFloors(string $standard): array
{
    $floors = [];
    foreach (preg_split('/\R/', $standard) ?: [] as $line) {
        if (preg_match('/^\|\s*(\d+\.\d+)\s*\|\s*(\d+\.\d+\.\d+)\s*\|/', $line, $match) === 1) {
            $floors[$match[1]] = $match[2];
        }
    }

    return $floors;
}

function versionId(string $version): int
{
    [$major, $minor, $patch] = array_map('intval', explode('.', $version));

    return $major * 10000 + $minor * 100 + $patch;
}

/**
 * Validates the official php.net evidence for one exact actual patch of a minor without a
 * canonical floor. Returns null when the evidence covers that patch, else the reason; $basis
 * receives the inspectable evidence (patch, retrieval date, sources and security basis).
 *
 * @param array<mixed>|null $evidence
 */
function officialEvidenceFailure(
    string $minor,
    string $actualPatch,
    ?array $evidence,
    string $adoptionCommit,
    string $standardVersion,
    string &$basis,
): ?string {
    $entry = is_array($evidence['branches'] ?? null) ? ($evidence['branches'][$minor] ?? null) : null;
    if (!is_array($entry)) {
        return "PHP $minor has no canonical floor and no official branch security evidence";
    }
    $pin = is_array($evidence['pinned_policy'] ?? null) ? $evidence['pinned_policy'] : [];
    if (($pin['standard'] ?? null) !== 'std-php-runtime-security'
        || ($pin['adoption_commit'] ?? null) !== $adoptionCommit
        || ($pin['version'] ?? null) !== $standardVersion) {
        return 'the official branch security evidence is not recorded for the pinned policy snapshot';
    }
    $status = $entry['status'] ?? null;
    if ($status === 'EOL') {
        return "the official evidence marks PHP $minor as an end-of-life branch";
    }
    if ($status !== 'Stable') {
        return "the official evidence does not mark PHP $minor as a Stable branch (unknown status)";
    }
    $patches = $entry['patches'] ?? null;
    if (!is_array($patches) || $patches === []) {
        return "the official evidence records no verified patch for PHP $minor";
    }
    $matching = [];
    foreach ($patches as $candidate) {
        $patch = is_array($candidate) ? ($candidate['patch'] ?? null) : null;
        if (!is_string($patch) || preg_match('/^\d+\.\d+\.\d+$/', $patch) !== 1 || !str_starts_with($patch, $minor . '.')) {
            return "the official evidence records a malformed patch for PHP $minor";
        }
        if ($patch === $actualPatch) {
            $matching[] = $candidate;
        }
    }
    if (count($matching) > 1) {
        return "the official evidence records PHP $actualPatch more than once (inconsistent)";
    }
    if ($matching === []) {
        return "the official evidence does not cover the actual patch $actualPatch";
    }
    $record = $matching[0];
    $retrieved = $record['retrieved'] ?? null;
    $date = is_string($retrieved) ? DateTimeImmutable::createFromFormat('!Y-m-d', $retrieved) : false;
    if ($date === false || $date->format('Y-m-d') !== $retrieved) {
        return "the official evidence for PHP $actualPatch records no valid retrieval date";
    }
    $securityBasis = $record['basis'] ?? null;
    if (!is_string($securityBasis) || trim($securityBasis) === '') {
        return "the official evidence for PHP $actualPatch states no security basis";
    }
    $sources = $record['sources'] ?? null;
    if (!is_array($sources) || $sources === []) {
        return "the official evidence for PHP $actualPatch lists no php.net sources";
    }
    $specific = [
        'https://www.php.net/releases/' . str_replace('.', '_', $actualPatch) . '.php',
        'https://www.php.net/ChangeLog-' . explode('.', $minor)[0] . '.php#PHP_' . str_replace('.', '_', $minor),
    ];
    $hasSpecific = false;
    $listed = [];
    foreach ($sources as $source) {
        if (!is_string($source) || preg_match('#^https://www\.php\.net/[A-Za-z0-9_./\#-]+$#', $source) !== 1) {
            return 'the official evidence cites a source outside https://www.php.net/ paths';
        }
        $listed[] = $source;
        $hasSpecific = $hasSpecific || in_array($source, $specific, true);
    }
    if (!$hasSpecific) {
        return "the official evidence cites no source specific to PHP $actualPatch or the $minor branch";
    }
    $basis = sprintf(
        'official evidence for PHP %s (retrieved %s; sources: %s; security basis: %s)',
        $actualPatch,
        $retrieved,
        implode(', ', $listed),
        $securityBasis,
    );

    return null;
}

/**
 * Decides whether an interpreter identity qualifies. Returns null when it does, else the reason;
 * $basis receives the floor or evidence the decision rests on.
 *
 * @param array<string, string> $floors
 * @param array<mixed>|null $evidence
 */
function qualificationFailure(
    string $expectedMinor,
    string $actualMinor,
    int $actualId,
    string $extraVersion,
    array $floors,
    ?array $evidence,
    string $adoptionCommit,
    string $standardVersion,
    string &$basis,
): ?string {
    $basis = 'none';
    if ($actualMinor !== $expectedMinor) {
        return "the interpreter is PHP $actualMinor, not the expected minor $expectedMinor";
    }
    if ($extraVersion !== '') {
        return "the interpreter has the version suffix '$extraVersion', which is not an unsuffixed Stable release";
    }

    if (isset($floors[$expectedMinor])) {
        $floor = $floors[$expectedMinor];
        $basis = "canonical floor $floor";

        return $actualId >= versionId($floor)
            ? null
            : "the interpreter is below the canonical floor $floor for PHP $expectedMinor";
    }

    // No canonical floor: only official evidence for this exact actual patch qualifies, never an
    // inference from a lower evidenced patch.
    $actualPatch = sprintf('%d.%d.%d', intdiv($actualId, 10000), intdiv($actualId % 10000, 100), $actualId % 100);

    return officialEvidenceFailure($expectedMinor, $actualPatch, $evidence, $adoptionCommit, $standardVersion, $basis);
}

/**
 * @return array<mixed>|null
 */
function readEvidence(string $root): ?array
{
    $contents = @file_get_contents($root . '/' . EVIDENCE_FILE);
    $data = $contents === false ? null : json_decode($contents, true);

    return is_array($data) ? $data : null;
}

function standardVersion(string $standard): string
{
    return preg_match('/\*\*Standard Version:\*\* `([^`]+)`/', $standard, $match) === 1 ? $match[1] : 'unknown';
}

function adoptionCommit(string $root): string
{
    $manifest = @file_get_contents($root . '/' . ADOPTION_MANIFEST);
    if ($manifest !== false && preg_match('/\*\*Adoption Commit:\*\* `([0-9a-f]{40})`/', $manifest, $match) === 1) {
        return $match[1];
    }

    return '';
}

$root = dirname(__DIR__, 2);
$argument = $argv[1] ?? '';

if ($argument === '--self-test') {
    // Synthetic interpreter identities keep rejected interpreters out of CI. The floors and the
    // evidence below are test data, not policy.
    $floors = ['8.4' => '8.4.28', '8.5' => '8.5.13'];
    $pin = str_repeat('a', 40);
    $version = '1.0.0';
    $recordFor = static fn(array $override = []): array => array_merge([
        'patch' => '8.6.0',
        'retrieved' => '2026-12-08',
        'basis' => 'Synthetic security basis.',
        'sources' => ['https://www.php.net/releases/8_6_0.php', 'https://www.php.net/supported-versions.php'],
    ], $override);
    $evidenceFor = static fn(array $recordOverride = [], string $commit = '', string $standardVersion = '', string $status = 'Stable', ?array $patches = null): array => [
        'pinned_policy' => [
            'standard' => 'std-php-runtime-security',
            'version' => $standardVersion === '' ? $version : $standardVersion,
            'adoption_commit' => $commit === '' ? $pin : $commit,
        ],
        'branches' => ['8.6' => ['status' => $status, 'patches' => $patches ?? [$recordFor($recordOverride)]]],
    ];
    $withoutKey = static function (string $key) use ($evidenceFor, $recordFor): array {
        $record = $recordFor();
        unset($record[$key]);

        return $evidenceFor([], '', '', 'Stable', [$record]);
    };

    // label => [expected minor, actual minor, version id, extra, evidence, qualifies]
    $cases = [
        '8.4 at floor' => ['8.4', '8.4', 80428, '', null, true],
        '8.4 above floor' => ['8.4', '8.4', 80430, '', null, true],
        '8.5 at floor' => ['8.5', '8.5', 80513, '', null, true],
        '8.5 above floor' => ['8.5', '8.5', 80514, '', null, true],
        '8.4 previous floor now rejected' => ['8.4', '8.4', 80427, '', null, false],
        '8.5 previous floor now rejected' => ['8.5', '8.5', 80512, '', null, false],
        '8.4 below floor' => ['8.4', '8.4', 80400, '', null, false],
        '8.5 below floor' => ['8.5', '8.5', 80511, '', null, false],
        'wrong minor' => ['8.4', '8.5', 80513, '', null, false],
        'alpha' => ['8.4', '8.4', 80428, 'alpha1', null, false],
        'beta' => ['8.5', '8.5', 80513, 'beta1', null, false],
        'release candidate' => ['8.5', '8.5', 80513, 'RC1', null, false],
        'development build' => ['8.5', '8.5', 80514, '-dev', null, false],
        'unverified suffix' => ['8.5', '8.5', 80514, '-extra', null, false],
        'EOL minor without evidence' => ['8.1', '8.1', 80130, '', null, false],
        'unknown future minor without evidence' => ['8.7', '8.7', 80700, '', $evidenceFor(), false],
        'absent minor with evidence covering the actual patch' => ['8.6', '8.6', 80600, '', $evidenceFor(), true],
        'absent minor with a later patch the evidence does not cover' => ['8.6', '8.6', 80601, '', $evidenceFor(), false],
        'absent minor with a later patch the evidence lists' => ['8.6', '8.6', 80601, '', $evidenceFor([], '', '', 'Stable', [$recordFor(), $recordFor(['patch' => '8.6.1', 'sources' => ['https://www.php.net/releases/8_6_1.php']])]), true],
        'absent minor without evidence' => ['8.6', '8.6', 80600, '', null, false],
        'absent minor on another actual minor' => ['8.6', '8.5', 80513, '', $evidenceFor(), false],
        'absent minor evidence for another adoption commit' => ['8.6', '8.6', 80600, '', $evidenceFor([], str_repeat('b', 40)), false],
        'absent minor evidence for another Standard version' => ['8.6', '8.6', 80600, '', $evidenceFor([], '', '2.0.0'), false],
        'absent minor evidence with a non-php.net source' => ['8.6', '8.6', 80600, '', $evidenceFor(['sources' => ['https://example.invalid/8.6']]), false],
        'absent minor evidence with only the generic php.net root' => ['8.6', '8.6', 80600, '', $evidenceFor(['sources' => ['https://www.php.net/']]), false],
        'absent minor evidence with only a generic php.net page' => ['8.6', '8.6', 80600, '', $evidenceFor(['sources' => ['https://www.php.net/supported-versions.php']]), false],
        'absent minor evidence without sources' => ['8.6', '8.6', 80600, '', $withoutKey('sources'), false],
        'absent minor evidence without a security basis' => ['8.6', '8.6', 80600, '', $withoutKey('basis'), false],
        'absent minor evidence with a blank security basis' => ['8.6', '8.6', 80600, '', $evidenceFor(['basis' => '  ']), false],
        'absent minor evidence without a retrieval date' => ['8.6', '8.6', 80600, '', $withoutKey('retrieved'), false],
        'absent minor evidence with an impossible retrieval date' => ['8.6', '8.6', 80600, '', $evidenceFor(['retrieved' => '2026-13-40']), false],
        'absent minor evidence without a patch' => ['8.6', '8.6', 80600, '', $withoutKey('patch'), false],
        'absent minor evidence for a mismatched patch minor' => ['8.6', '8.6', 80600, '', $evidenceFor(['patch' => '8.5.13']), false],
        'absent minor evidence with a duplicated patch' => ['8.6', '8.6', 80600, '', $evidenceFor([], '', '', 'Stable', [$recordFor(), $recordFor()]), false],
        'absent minor evidence with no patches' => ['8.6', '8.6', 80600, '', $evidenceFor([], '', '', 'Stable', []), false],
        'absent minor evidence marking the branch EOL' => ['8.6', '8.6', 80600, '', $evidenceFor([], '', '', 'EOL'), false],
        'absent minor evidence with an unknown branch status' => ['8.6', '8.6', 80600, '', $evidenceFor([], '', '', 'Unknown'), false],
        'absent minor prerelease with correct evidence' => ['8.6', '8.6', 80600, 'RC1', $evidenceFor(), false],
    ];

    foreach ($cases as $label => [$expected, $actualMinor, $id, $extra, $evidence, $qualifies]) {
        $basis = '';
        $failure = qualificationFailure($expected, $actualMinor, $id, $extra, $floors, $evidence, $pin, $version, $basis);
        if (($failure === null) !== $qualifies) {
            fwrite(STDERR, "Unexpected PHP qualification result for $label.\n");
            exit(1);
        }
    }

    // The recorded repository evidence must itself qualify exactly the Stable 8.6.0 identity it
    // verified: not a lower or later patch, and not another pinned policy snapshot.
    $realFloors = parseFloors((string) @file_get_contents($root . '/' . FLOOR_STANDARD));
    $realCommit = adoptionCommit($root);
    $realVersion = standardVersion((string) @file_get_contents($root . '/' . FLOOR_STANDARD));
    $recorded = readEvidence($root);
    $basis = '';
    if (qualificationFailure('8.6', '8.6', 80600, '', $realFloors, $recorded, $realCommit, $realVersion, $basis) !== null
        || qualificationFailure('8.6', '8.6', 80599, '', $realFloors, $recorded, $realCommit, $realVersion, $basis) === null
        || qualificationFailure('8.6', '8.6', 80601, '', $realFloors, $recorded, $realCommit, $realVersion, $basis) === null
        || qualificationFailure('8.6', '8.6', 80600, '', $realFloors, $recorded, str_repeat('0', 40), $realVersion, $basis) === null) {
        fwrite(STDERR, "The recorded PHP 8.6 evidence does not behave as the pinned policy snapshot requires.\n");
        exit(1);
    }

    $table = "| PHP minor | Minimum accepted patch | Rejected |\n|---|---|---|\n"
        . "| 8.4 | 8.4.28 | 8.4.0 through 8.4.27 |\n| 8.5 | 8.5.13 | 8.5.0 through 8.5.12 |\n";
    if (parseFloors($table) !== $floors) {
        fwrite(STDERR, "The canonical floors table was not parsed as the pinned Standard states it.\n");
        exit(1);
    }

    printf("PHP Stable qualification self-test passed for %d cases.\n", count($cases));
    exit(0);
}

printf("Actual PHP version: %s\n", PHP_VERSION);

$standard = @file_get_contents($root . '/' . FLOOR_STANDARD);
$floors = $standard === false ? [] : parseFloors($standard);
if ($standard === false || $floors === []) {
    fwrite(STDERR, "The pinned PHP Runtime Security Standard has no readable floors table; qualification fails closed.\n");
    exit(1);
}
$commit = adoptionCommit($root);
if ($commit === '') {
    fwrite(STDERR, "The adoption manifest records no exact Adoption Commit; qualification fails closed.\n");
    exit(1);
}
$standardVersion = standardVersion($standard);

$basis = '';
$failure = qualificationFailure(
    $argument,
    PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION,
    PHP_VERSION_ID,
    PHP_EXTRA_VERSION,
    $floors,
    readEvidence($root),
    $commit,
    $standardVersion,
    $basis,
);

printf(
    "PHP security qualification: expected minor %s, version id %d, policy std-php-runtime-security %s at adoption commit %s, basis: %s, outcome: %s\n",
    $argument,
    PHP_VERSION_ID,
    $standardVersion,
    $commit,
    $basis,
    $failure === null ? 'PASS' : 'FAIL',
);

if ($failure !== null) {
    fwrite(STDERR, "PHP security qualification failed: $failure.\n");
    exit(1);
}
