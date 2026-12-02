<?php

declare(strict_types=1);

/**
 * Checks the interpreter identity used for Stable PHP qualification.
 *
 * An extra version suffix needs separate evidence, so this gate accepts only
 * unsuffixed release builds.
 */
function qualifiesPhpPatchFloor(
    string $expectedMinor,
    int $floor,
    string $actualMinor,
    int $versionId,
    string $extraVersion,
): bool {
    return $actualMinor === $expectedMinor && $versionId >= $floor && $extraVersion === '';
}

$floors = ['8.4' => 80427, '8.5' => 80512];
$expectedMinor = $argv[1] ?? '';

if ($expectedMinor === '--self-test') {
    // Synthetic PHP version data keeps the rejected interpreters out of CI.
    $cases = [
        '8.4 below floor' => ['8.4', '8.4', 80426, '', false],
        '8.4 at floor' => ['8.4', '8.4', 80427, '', true],
        '8.5 below floor' => ['8.5', '8.5', 80511, '', false],
        '8.5 at floor' => ['8.5', '8.5', 80512, '', true],
        '8.5 above floor' => ['8.5', '8.5', 80513, '', true],
        'wrong minor' => ['8.4', '8.5', 80512, '', false],
        'alpha' => ['8.4', '8.4', 80427, 'alpha1', false],
        'beta' => ['8.5', '8.5', 80512, 'beta1', false],
        'release candidate' => ['8.5', '8.5', 80512, 'RC1', false],
        'development build' => ['8.5', '8.5', 80513, '-dev', false],
        'unverified suffix' => ['8.5', '8.5', 80513, '-extra', false],
    ];

    foreach ($cases as $label => [$minor, $actualMinor, $versionId, $extraVersion, $expected]) {
        if (qualifiesPhpPatchFloor($minor, $floors[$minor], $actualMinor, $versionId, $extraVersion) !== $expected) {
            fwrite(STDERR, "Unexpected PHP patch floor result for $label.\n");
            exit(1);
        }
    }

    printf("PHP Stable patch floor self-test passed for %d cases.\n", count($cases));
    exit(0);
}

printf("Actual PHP version: %s\n", PHP_VERSION);

$floor = $floors[$expectedMinor] ?? null;
if ($floor === null) {
    fwrite(STDERR, "Expected a PHP minor with a defined patch floor (8.4 or 8.5).\n");
    exit(1);
}

$actualMinor = PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION;
if (! qualifiesPhpPatchFloor($expectedMinor, $floor, $actualMinor, PHP_VERSION_ID, PHP_EXTRA_VERSION)) {
    fprintf(
        STDERR,
        "Expected an unsuffixed Stable PHP release at or above %s.%d within PHP %s.\n",
        $expectedMinor,
        $floor % 100,
        $expectedMinor,
    );
    exit(1);
}
