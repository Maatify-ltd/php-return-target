<?php

declare(strict_types=1);

/**
 * Qualifies the actual interpreter for Stable PHP verification, before any package check runs.
 *
 * The canonical per-minor floors belong to the pinned PHP Runtime Security Standard and are read
 * from its local copy, so this gate holds no second floor table. A minor without a canonical floor
 * qualifies only with branch-specific official php.net evidence recorded for the pinned policy
 * snapshot in scripts/ci/php-security-evidence.json. The gate refuses a minor mismatch, a
 * prerelease or suffixed build, an EOL branch, and an unknown or unevidenced minor.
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

    $entry = is_array($evidence['branches'] ?? null) ? ($evidence['branches'][$expectedMinor] ?? null) : null;
    if (!is_array($entry)) {
        return "PHP $expectedMinor has no canonical floor and no official branch security evidence";
    }
    $pin = is_array($evidence['pinned_policy'] ?? null) ? $evidence['pinned_policy'] : [];
    if (($pin['standard'] ?? null) !== 'std-php-runtime-security' || ($pin['adoption_commit'] ?? null) !== $adoptionCommit) {
        return 'the official branch security evidence is not recorded for the pinned policy snapshot';
    }
    if (($entry['status'] ?? null) !== 'Stable') {
        return "the official evidence does not mark PHP $expectedMinor as a Stable branch (EOL or unknown)";
    }
    $verified = $entry['verified_patch'] ?? null;
    if (!is_string($verified) || preg_match('/^\d+\.\d+\.\d+$/', $verified) !== 1
        || !str_starts_with($verified, $expectedMinor . '.')) {
        return "the official evidence names no verified patch for PHP $expectedMinor";
    }
    $sources = $entry['sources'] ?? null;
    if (!is_array($sources) || $sources === []) {
        return 'the official evidence lists no php.net sources';
    }
    foreach ($sources as $source) {
        if (!is_string($source) || preg_match('#^https://www\.php\.net/#', $source) !== 1) {
            return 'the official evidence cites a source outside https://www.php.net/';
        }
    }
    $basis = "official evidence for PHP $verified";

    return $actualId >= versionId($verified)
        ? null
        : "the interpreter is below the patch $verified that the official evidence verified";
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
    $evidenceFor = static fn(array $override = [], string $commit = ''): array => [
        'pinned_policy' => ['standard' => 'std-php-runtime-security', 'adoption_commit' => $commit === '' ? $pin : $commit],
        'branches' => ['8.6' => array_merge([
            'verified_patch' => '8.6.0',
            'status' => 'Stable',
            'sources' => ['https://www.php.net/ChangeLog-8.php#PHP_8_6'],
        ], $override)],
    ];
    $without = static function (string $key) use ($evidenceFor): array {
        $evidence = $evidenceFor();
        unset($evidence['branches']['8.6'][$key]);

        return $evidence;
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
        'EOL minor without evidence' => ['8.3', '8.3', 80330, '', null, false],
        'unknown future minor without evidence' => ['8.7', '8.7', 80700, '', $evidenceFor(), false],
        'absent minor with correct evidence' => ['8.6', '8.6', 80600, '', $evidenceFor(), true],
        'absent minor above evidenced patch' => ['8.6', '8.6', 80601, '', $evidenceFor(), true],
        'absent minor without evidence' => ['8.6', '8.6', 80600, '', null, false],
        'absent minor on another actual minor' => ['8.6', '8.5', 80513, '', $evidenceFor(), false],
        'absent minor evidence for another pin' => ['8.6', '8.6', 80600, '', $evidenceFor([], str_repeat('b', 40)), false],
        'absent minor evidence with a non-php.net source' => ['8.6', '8.6', 80600, '', $evidenceFor(['sources' => ['https://example.invalid/8.6']]), false],
        'absent minor evidence without sources' => ['8.6', '8.6', 80600, '', $without('sources'), false],
        'absent minor evidence without a verified patch' => ['8.6', '8.6', 80600, '', $without('verified_patch'), false],
        'absent minor evidence for a mismatched patch minor' => ['8.6', '8.6', 80600, '', $evidenceFor(['verified_patch' => '8.5.13']), false],
        'absent minor evidence marking the branch EOL' => ['8.6', '8.6', 80600, '', $evidenceFor(['status' => 'EOL']), false],
        'absent minor prerelease with correct evidence' => ['8.6', '8.6', 80600, 'RC1', $evidenceFor(), false],
        'absent minor below the evidenced patch' => ['8.6', '8.6', 80600, '', $evidenceFor(['verified_patch' => '8.6.2']), false],
    ];

    foreach ($cases as $label => [$expected, $actualMinor, $id, $extra, $evidence, $qualifies]) {
        $basis = '';
        $failure = qualificationFailure($expected, $actualMinor, $id, $extra, $floors, $evidence, $pin, $basis);
        if (($failure === null) !== $qualifies) {
            fwrite(STDERR, "Unexpected PHP qualification result for $label.\n");
            exit(1);
        }
    }

    // The recorded repository evidence must itself qualify the Stable 8.6.0 identity it verified,
    // and no identity below it, under the pinned adoption commit.
    $realFloors = parseFloors((string) @file_get_contents($root . '/' . FLOOR_STANDARD));
    $realCommit = adoptionCommit($root);
    $recorded = readEvidence($root);
    $basis = '';
    if (qualificationFailure('8.6', '8.6', 80600, '', $realFloors, $recorded, $realCommit, $basis) !== null
        || qualificationFailure('8.6', '8.6', 80599, '', $realFloors, $recorded, $realCommit, $basis) === null
        || qualificationFailure('8.6', '8.6', 80600, '', $realFloors, $recorded, str_repeat('0', 40), $basis) === null) {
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
$standardVersion = preg_match('/\*\*Standard Version:\*\* `([^`]+)`/', $standard, $match) === 1 ? $match[1] : 'unknown';

$basis = '';
$failure = qualificationFailure(
    $argument,
    PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION,
    PHP_VERSION_ID,
    PHP_EXTRA_VERSION,
    $floors,
    readEvidence($root),
    $commit,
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
