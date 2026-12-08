<?php

declare(strict_types=1);

use Composer\Semver\Semver;

/*
 * Non-executing technical boundary check of the declared `require.php`, using Composer's own
 * constraint semantics. It proves the technical minimum, the supported and forward minors, and
 * the major boundary. It does not test security patch floors: those belong to the interpreter
 * qualification in check-php-patch-floor.php, and no interpreter is installed here.
 */

require dirname(__DIR__, 2) . '/vendor/autoload.php';

const TECHNICAL_MINIMUM = '8.4.0';

$contents = file_get_contents(dirname(__DIR__, 2) . '/composer.json');
$manifest = $contents === false ? null : json_decode($contents, true, flags: JSON_THROW_ON_ERROR);
$constraint = is_array($manifest) && is_array($manifest['require'] ?? null) ? ($manifest['require']['php'] ?? null) : null;
if (!is_string($constraint)) {
    fwrite(STDERR, "composer.json does not declare a PHP constraint.\n");
    exit(1);
}

// The forward minor 8.7.0 is boundary data only; it claims no support. PHP 9 is outside the range.
$cases = [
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
];
foreach ($cases as $version => $expected) {
    $accepted = Semver::satisfies($version, $constraint);
    printf("PHP %s: %s\n", $version, $accepted ? 'accepted' : 'rejected');
    if ($accepted !== $expected) {
        fwrite(STDERR, "Unexpected Composer constraint result for PHP $version.\n");
        exit(1);
    }
}

// The virtual platform is the lowest concrete version the constraint admits.
$platform = is_array($manifest['config'] ?? null) && is_array($manifest['config']['platform'] ?? null)
    ? ($manifest['config']['platform']['php'] ?? null)
    : null;
if ($platform !== TECHNICAL_MINIMUM || !Semver::satisfies($platform, $constraint)) {
    fwrite(STDERR, "config.platform.php must be the technical minimum " . TECHNICAL_MINIMUM . " admitted by require.php.\n");
    exit(1);
}
printf("Minimum platform %s is the lowest version admitted by %s\n", $platform, $constraint);
