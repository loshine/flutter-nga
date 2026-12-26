import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/parser/content_parser.dart';

void main() {
  final parse = NgaContentParser.parse;

  test('mentions accept 2 to 20 UTF-16 code units without spanning tags', () {
    for (final name in ['用户', '名' * 20, '😀' * 10]) {
      expect(parse('[@$name]'), contains('[@$name]</a>'));
    }
    for (final name in ['甲', '名' * 21, '😀' * 11]) {
      expect(parse('[@$name][@用户]'), startsWith('[@$name]<a '));
    }
  });

  test(
    'uid accepts at most 50 digits and never treats invalid IDs as names',
    () {
      for (final id in ['1', '1' * 50]) {
        expect(parse('[uid=$id]用户[/uid]'), contains("uid=$id'>用户</a>"));
      }
      expect(parse('[uid=]123[/uid]'), contains("uid=123'>123</a>"));
      for (final id in ['', '1' * 51, 'abc', '-1', '12a']) {
        final input = '[uid=$id]用户[/uid]';
        expect(parse(input), input);
      }
    },
  );

  for (final tag in ['collapse', 'album']) {
    test('$tag limits the title to 50 characters', () {
      for (final title in ['甲', '甲' * 50]) {
        expect(
          parse('[$tag=$title]正文[/$tag]'),
          contains("<$tag title='$title'>"),
        );
      }
      final invalid = '[$tag=${'甲' * 51}]正文[/$tag]';
      expect(
        parse('$invalid[$tag=正常]内容[/$tag]'),
        startsWith("$invalid<$tag title='正常'>"),
      );
      expect(parse('[$tag]正文[/$tag]'), startsWith('<$tag'));
    });
  }

  test('only albums allow an explicitly empty title', () {
    const empty = '[collapse=]正文[/collapse]';
    expect(parse(empty), empty);
    expect(parse('[album=]正文[/album]'), startsWith("<album title='相册'>"));
  });

  test('overlong collapse titles do not fork the dice sequence', () {
    const dice = '[dice]d100[/dice]';
    final open = '[collapse=${'甲' * 51}]';
    String roll(String text) =>
        NgaContentParser.parse(text, authorId: 3, tid: 40000000, pid: 4);
    expect(
      roll('$open$dice[/collapse]$dice')
          .replaceFirst(open, '')
          .replaceFirst('[/collapse]', ''),
      roll('$dice$dice'),
    );
  });

  for (final tag in ['flash', 'media']) {
    test(
      '$tag accepts only audio/video or no type and 1 to 512 characters',
      () {
        const base = 'https://example.org/';
        final limit = base + 'x' * (512 - base.length);
        for (final value in ['x', limit]) {
          expect(parse('[$tag]$value[/$tag]'), contains("href='$value'"));
        }
        for (final invalid in [
          '[$tag][/$tag]',
          '[$tag]${limit}x[/$tag]',
          '[$tag=other]url[/$tag]',
          '[$tag=]url[/$tag]',
        ]) {
          expect(parse(invalid), invalid);
          expect(
            parse('$invalid[$tag=video]ok[/$tag]'),
            startsWith("$invalid<a href='ok'>"),
          );
        }
      },
    );
  }
}
