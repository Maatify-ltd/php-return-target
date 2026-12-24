<?php

declare(strict_types=1);

namespace Maatify\ReturnTarget\Tests\Unit\Validation;

use Maatify\ReturnTarget\Validation\CanonicalReturnTargetValidator;
use PHPUnit\Framework\TestCase;

final class CanonicalReturnTargetValidatorTest extends TestCase
{
    public function testAcceptedTargetsReturnTheSingleDecodedPath(): void
    {
        $validator = new CanonicalReturnTargetValidator();

        self::assertSame('/', $validator->inspectPath('/'));
        self::assertSame('/orders', $validator->inspectPath('/orders'));
        self::assertSame('/orders/15', $validator->inspectPath('/orders/15?tab=payment'));
        self::assertSame('/orders/15', $validator->inspectPath('/orders%2F15?tab=a%2Fb?c'));
        self::assertSame('/orders?x', $validator->inspectPath('/orders%3Fx?y=1'));
        self::assertSame('/a+b', $validator->inspectPath('/a+b'));
        self::assertSame('/100%', $validator->inspectPath('/100%25?41'));
    }

    public function testRejectsRawAndEncodedUnsafeForms(): void
    {
        $validator = new CanonicalReturnTargetValidator();
        $cases = [
            '',
            'orders',
            '//orders',
            '/' . str_repeat('a', 2048),
            '/a\\b',
            '/a#b',
            "/a\0b",
            "/a\nb",
            "/a\x7Fb",
            '/a b',
            '/a%b',
            '/a%2',
            '/a%GG',
            '/%2F%2Fevil',
            '/a%5Cb',
            '/a%23b',
            '/a%20b',
            '/p%20x?q=1',
            '/p%3F%20x',
            '/p?q=a b',
            '/p?q=a%0Ab',
            '/p?q=a%0Db',
            '/p?q=%00',
            '/p?q=%09',
            '/p?q=%7F',
            '/p?q=a#b',
            '/p?q=a\\b',
            '/p?q=a%1fb',
            '/p?q=a%7fb',
            '/p?q=a|b',
            '/p?q=%2',
            '/a[1]',
            '/a%2541',
            '/a%0Ab',
            '/a%7Fb',
            '/a%25E0%25A4%25A',
            '/safe%3F/%2E%2E/admin',
            '/safe%3F/%2E/admin',
            '/./orders',
            '/../orders',
            '/a/./b',
            '/a/../b',
            '/a/%2E/b',
            '/a/%2e%2e/b',
        ];

        foreach ($cases as $target) {
            self::assertNull($validator->inspectPath($target), bin2hex($target));
        }
    }

    public function testQueryIsDataAndOnlyEscapedControlsAreRejectedInIt(): void
    {
        $validator = new CanonicalReturnTargetValidator();
        $queries = [
            '',
            'next=..',
            'next=%2E%2E',
            'q=two%20words',
            'q=a+b',
            'q=c%23',
            'q=a%5Cb',
            'q=100%25ab',
            'q=%2520',
            'q=%250A',
            'next=%2F%2Fexample.test',
            'filter[status]=open&ids[]=1',
        ];

        foreach ($queries as $query) {
            self::assertSame('/p', $validator->inspectPath('/p?' . $query), $query);
        }
    }
}
