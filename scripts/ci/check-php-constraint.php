<?php

declare(strict_types=1);

use Composer\Semver\Intervals;
use Composer\Semver\Semver;
use Composer\Semver\VersionParser;

/*
 * Non-executing technical check of the declared `require.php`, using Composer's own constraint
 * semantics. The declared constraint must be set-equivalent to the approved `^8.4` (Owner
 * decision recorded in DEC-007): equivalence is decided by Composer's interval arithmetic in
 * both directions, so no wider, narrower, forward-capped or gapped range passes. Probe versions
 * are kept as an independent positive and negative cross-check. Security patch floors belong to
 * the interpreter qualification in check-php-patch-floor.php; no interpreter is installed here.
 *
 * Usage: check-php-constraint.php [composer.json]   (default: the repository manifest)
 *        check-php-constraint.php --self-test        (proves rejected mutations)
 */

require dirname(__DIR__, 2) . '/vendor/autoload.php';

const APPROVED_CONSTRAINT = '^8.4';
const TECHNICAL_MINIMUM = '8.4.0';

// The forward minor 8.7.0 is boundary data only; it claims no support. PHP 9 is outside the range.
const PROBES = [
    '8.3.99' => false,
    '8.4.0' => true,
    '8.4.27' => true,
    '8.4.28' => true,
    '8.5.0' => true,
    '8.5.12' => true,
    '8.5.13' => true,
    '8.6.0' => true,
    '8.7.0' => true,
    '9.0.0' => false,
    '9.1.0' => false,
    '10.0.0' => false,
];

/**
 * @return string|null the first failure, or null when the constraint is equivalent to the approved one
 */
function constraintFailure(string $constraint): ?string
{
    $parser = new VersionParser();
    try {
        $declared = $parser->parseConstraints($constraint);
    } catch (UnexpectedValueException $exception) {
        return 'require.php is not a valid Composer constraint: ' . $exception->getMessage();
    }
    $approved = $parser->parseConstraints(APPROVED_CONSTRAINT);
    if (!Intervals::isSubsetOf($declared, $approved) || !Intervals::isSubsetOf($approved, $declared)) {
        return sprintf('require.php "%s" is not equivalent to the approved "%s".', $constraint, APPROVED_CONSTRAINT);
    }
    foreach (PROBES as $version => $expected) {
        if (Semver::satisfies($version, $constraint) !== $expected) {
            return "Unexpected Composer constraint result for PHP $version.";
        }
    }

    return null;
}

if (in_array('--self-test', $argv ?? [], true)) {
    $mutations = [
        '^8.4 || ^9.1',
        '>=8.4 <=8.7.0',
        '>=8.4 <8.7',
        '>=8.3',
        '^8.3',
        '^8.4.28',
        '~8.4.0',
        '>=8.4 <8.5 || >=8.6 <9.0',
        '>=8.4',
        '*',
        'not a constraint',
    ];
    foreach ($mutations as $mutation) {
        if (constraintFailure($mutation) === null) {
            fwrite(STDERR, "Mutated constraint \"$mutation\" was accepted.\n");
            exit(1);
        }
        printf("rejected mutation: %s\n", $mutation);
    }
    foreach (['^8.4', '>=8.4.0 <9.0.0', '^8.4.0', '8.4.* || ^8.5'] as $equivalent) {
        $failure = constraintFailure($equivalent);
        if ($failure !== null) {
            fwrite(STDERR, "Equivalent constraint \"$equivalent\" was rejected: $failure\n");
            exit(1);
        }
        printf("accepted equivalent: %s\n", $equivalent);
    }
    echo "PASS: constraint self-test\n";
    exit(0);
}

$arguments = array_values(array_filter(array_slice($argv ?? [], 1), static fn(string $a): bool => $a !== ''));
$path = $arguments[0] ?? dirname(__DIR__, 2) . '/composer.json';
$contents = is_file($path) ? file_get_contents($path) : false;
$manifest = $contents === false ? null : json_decode($contents, true, flags: JSON_THROW_ON_ERROR);
$constraint = is_array($manifest) && is_array($manifest['require'] ?? null) ? ($manifest['require']['php'] ?? null) : null;
if (!is_string($constraint)) {
    fwrite(STDERR, "composer.json does not declare a PHP constraint.\n");
    exit(1);
}

$failure = constraintFailure($constraint);
if ($failure !== null) {
    fwrite(STDERR, $failure . "\n");
    exit(1);
}
foreach (PROBES as $version => $expected) {
    printf("PHP %s: %s\n", $version, $expected ? 'accepted' : 'rejected');
}
printf("require.php %s is equivalent to the approved %s\n", $constraint, APPROVED_CONSTRAINT);

// The virtual platform is the lowest concrete version the constraint admits.
$platform = is_array($manifest['config'] ?? null) && is_array($manifest['config']['platform'] ?? null)
    ? ($manifest['config']['platform']['php'] ?? null)
    : null;
if ($platform !== TECHNICAL_MINIMUM || !Semver::satisfies($platform, $constraint)) {
    fwrite(STDERR, "config.platform.php must be the technical minimum " . TECHNICAL_MINIMUM . " admitted by require.php.\n");
    exit(1);
}
printf("Minimum platform %s is the lowest version admitted by %s\n", $platform, $constraint);
