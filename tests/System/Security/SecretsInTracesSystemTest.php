<?php

declare(strict_types=1);

namespace Maatify\ReturnTarget\Tests\System\Security;

use DateTimeImmutable;
use Maatify\Crypto\KeyRotation\DTO\CryptoKeyDTO;
use Maatify\Crypto\KeyRotation\KeyStatusEnum;
use Maatify\Crypto\KeyRotation\Providers\InMemoryKeyProvider;
use Maatify\ReturnTarget\Adapter\HmacReturnTargetTokenCodec;
use Maatify\ReturnTarget\Config\ReturnTargetConfig;
use Maatify\ReturnTarget\Exception\ReturnTargetCryptoConfigurationException;
use Maatify\ReturnTarget\Service\HmacReturnTargetService;
use Maatify\SharedCommon\Contracts\ClockInterface;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;
use ReflectionClass;
use SensitiveParameterValue;
use Throwable;
use TypeError;

final class SecretsInTracesSystemTest extends TestCase
{
    /** Shorter than the HKDF minimum, so key derivation fails while the key is on the stack. */
    private const string SECRET = 'SYNTHETIC-KEY';

    private string $ignoreArguments;

    protected function setUp(): void
    {
        $this->ignoreArguments = (string) ini_get('zend.exception_ignore_args');
        ini_set('zend.exception_ignore_args', '0');
    }

    protected function tearDown(): void
    {
        ini_set('zend.exception_ignore_args', $this->ignoreArguments);
    }

    public function testKeyDerivationFailureRedactsTheRootKeyInTheWholeExceptionChain(): void
    {
        $clock = self::createStub(ClockInterface::class);
        $clock->method('now')->willReturn(new DateTimeImmutable('@1790000000'));
        $service = new HmacReturnTargetService(new ReturnTargetConfig('traces', 60), $this->provider(), $clock);

        try {
            $service->issue('/orders/15');
        } catch (ReturnTargetCryptoConfigurationException $exception) {
            self::assertNotNull($exception->getPrevious());
            $this->assertRedacted($exception, 'deriveSigningKey');

            return;
        }

        self::fail('The short key must fail key derivation.');
    }

    /** @param class-string $class */
    #[DataProvider('constructorsReceivingTheKeyProvider')]
    public function testConstructorTypeErrorRedactsTheKeyProvider(string $class): void
    {
        try {
            (new ReflectionClass($class))->newInstance('not a configuration', $this->provider());
        } catch (TypeError $error) {
            $this->assertRedacted($error, '__construct');

            return;
        }

        self::fail('The invalid configuration argument must cause a TypeError.');
    }

    /** @return iterable<string, array{class-string}> */
    public static function constructorsReceivingTheKeyProvider(): iterable
    {
        yield 'service' => [HmacReturnTargetService::class];
        yield 'codec' => [HmacReturnTargetTokenCodec::class];
    }

    private function provider(): InMemoryKeyProvider
    {
        return new InMemoryKeyProvider([
            new CryptoKeyDTO('key-1', self::SECRET, KeyStatusEnum::ACTIVE, new DateTimeImmutable('@0')),
        ]);
    }

    /** Checks package and dependency frames; test frames legitimately hold the provider. */
    private function assertRedacted(Throwable $throwable, string $function): void
    {
        $redacted = false;

        for ($current = $throwable; $current !== null; $current = $current->getPrevious()) {
            self::assertStringNotContainsString(self::SECRET, (string) $current);

            foreach ($current->getTrace() as $frame) {
                $class = $frame['class'] ?? '';
                if (! str_starts_with($class, 'Maatify\\') || str_starts_with($class, 'Maatify\\ReturnTarget\\Tests\\')) {
                    continue;
                }

                $arguments = $frame['args'] ?? [];
                self::assertStringNotContainsString(
                    self::SECRET,
                    print_r($arguments, true),
                    $class . '::' . $frame['function'] . '() exposes the key.',
                );

                foreach ($arguments as $argument) {
                    $redacted = $redacted || ($frame['function'] === $function && $argument instanceof SensitiveParameterValue);
                }
            }
        }

        self::assertTrue($redacted, 'The trace must record the redacted argument of ' . $function . '().');
    }
}
