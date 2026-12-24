<?php

declare(strict_types=1);

/**
 * Verifies the actual interpreter before any package check runs, as CI Workflow Standard §7.1
 * requires: it must be the expected PHP minor and an unsuffixed Stable release. The installed
 * patch and the outcome are printed as evidence of what was tested. This is compatibility
 * evidence, not a security certification: the patch level is recorded and never judged (DEC-008).
 *
 * Usage: check-php-interpreter.php <minor>       (for example 8.4)
 *        check-php-interpreter.php --self-test   (synthetic interpreter identities)
 */

/**
 * Returns null when the interpreter is a Stable release of the expected minor, else the reason.
 */
function interpreterFailure(string $expectedMinor, string $actualMinor, string $extraVersion): ?string
{
    if (preg_match('/^\d+\.\d+$/D', $expectedMinor) !== 1) {
        return 'the expected PHP minor is missing or malformed; pass it as <major>.<minor>';
    }
    if ($actualMinor !== $expectedMinor) {
        return "the interpreter is PHP $actualMinor, not the expected minor $expectedMinor";
    }
    if ($extraVersion !== '') {
        return "the interpreter has the version suffix '$extraVersion', which is not an unsuffixed Stable release";
    }

    return null;
}

$argument = $argv[1] ?? '';

if ($argument === '--self-test') {
    // label => [expected minor, actual minor, extra version, accepted]
    $cases = [
        'Stable 8.4' => ['8.4', '8.4', '', true],
        'Stable 8.5' => ['8.5', '8.5', '', true],
        'Stable 8.6' => ['8.6', '8.6', '', true],
        'later minor than expected' => ['8.4', '8.5', '', false],
        'earlier minor than expected' => ['8.6', '8.5', '', false],
        'alpha' => ['8.4', '8.4', 'alpha1', false],
        'beta' => ['8.5', '8.5', 'beta1', false],
        'release candidate' => ['8.6', '8.6', 'RC1', false],
        'development build' => ['8.5', '8.5', '-dev', false],
        'unverified suffix' => ['8.5', '8.5', '-extra', false],
        'missing expected minor' => ['', '8.5', '', false],
        'expected minor given as a patch' => ['8.5.13', '8.5', '', false],
        'undetermined interpreter' => ['8.5', '', '', false],
    ];

    foreach ($cases as $label => [$expected, $actual, $extra, $accepted]) {
        if ((interpreterFailure($expected, $actual, $extra) === null) !== $accepted) {
            fwrite(STDERR, "Unexpected PHP interpreter result for $label.\n");
            exit(1);
        }
    }

    printf("PHP interpreter self-test passed for %d cases.\n", count($cases));
    exit(0);
}

$failure = interpreterFailure($argument, PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION, PHP_EXTRA_VERSION);

printf(
    "PHP interpreter verification: expected minor %s, actual version %s, outcome: %s\n",
    $argument === '' ? '(none)' : $argument,
    PHP_VERSION,
    $failure === null ? 'PASS' : 'FAIL',
);

if ($failure !== null) {
    fwrite(STDERR, "PHP interpreter verification failed: $failure.\n");
    exit(1);
}
