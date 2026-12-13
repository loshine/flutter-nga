import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/dice_roller.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

void main() {
  setUp(NgaContentParser.clearCache);

  group('DiceRoller', () {
    DiceContext makeContext({int seedOffset = 0}) => DiceContext(
      authorId: 123456,
      topicId: 40000000,
      postId: 700000000,
      seedOffset: seedOffset,
    );

    test('rolls single and multiple dice deterministically', () {
      final ctx1 = makeContext();
      final r1 = DiceRoller.roll('4d6', ctx1);
      final ctx2 = makeContext();
      final r2 = DiceRoller.roll('4d6', ctx2);

      expect(r1, equals(r2));
      expect(r1.original, '4d6');
      expect(r1.isError, isFalse);
      expect(
        RegExp(r'^d6\(\d\)\+d6\(\d\)\+d6\(\d\)\+d6\(\d\)$')
            .hasMatch(r1.expanded),
        isTrue,
      );
      final parts = RegExp(r'\((\d+)\)')
          .allMatches(r1.expanded)
          .map((m) => int.parse(m.group(1)!))
          .toList();
      expect(parts, hasLength(4));
      expect(r1.total, '${parts.reduce((a, b) => a + b)}');
    });

    test('supports omitted count, uppercase D, leading zeros, and bonuses', () {
      final result = DiceRoller.roll('D06+10+2d4+5', makeContext());

      expect(result.isError, isFalse);
      expect(result.original, 'D06+10+2d4+5');
      expect(
        RegExp(r'^d6\(\d\)\+10\+d4\(\d\)\+d4\(\d\)\+5$')
            .hasMatch(result.expanded),
        isTrue,
      );
    });

    test('handles pure constants and zero dice count', () {
      final pureConst = DiceRoller.roll('10+20', makeContext());
      expect(pureConst.expanded, '10+20');
      expect(pureConst.total, '30');
      expect(pureConst.isError, isFalse);

      final zeroDice = DiceRoller.roll('0d6', makeContext());
      expect(zeroDice.expanded, '');
      expect(zeroDice.total, '0');
      expect(zeroDice.isError, isFalse);

      final oneFace = DiceRoller.roll('3d1', makeContext());
      expect(oneFace.expanded, 'd1(1)+d1(1)+d1(1)');
      expect(oneFace.total, '3');
      expect(oneFace.isError, isFalse);
    });

    test('flags out-of-limit and invalid expressions as error', () {
      final tooMany = DiceRoller.roll('11d6', makeContext());
      expect(tooMany.expanded, 'OUT OF LIMIT');
      expect(tooMany.total, 'ERROR');
      expect(tooMany.isError, isTrue);

      final tooBig = DiceRoller.roll('1d100001', makeContext());
      expect(tooBig.expanded, 'OUT OF LIMIT');
      expect(tooBig.total, 'ERROR');
      expect(tooBig.isError, isTrue);

      final mixed = DiceRoller.roll('2d6+11d10', makeContext());
      expect(mixed.expanded, endsWith('+OUT OF LIMIT'));
      expect(mixed.total, 'ERROR');
      expect(mixed.isError, isTrue);

      final zeroFaces = DiceRoller.roll('d0', makeContext());
      expect(zeroFaces.expanded, 'INVALID');
      expect(zeroFaces.total, 'ERROR');
      expect(zeroFaces.isError, isTrue);

      final blank = DiceRoller.roll('   ', makeContext());
      expect(blank.expanded, '');
      expect(blank.total, 'ERROR');
      expect(blank.isError, isTrue);
    });
  });

  group('NgaContentParser [dice]', () {
    const authorId = 123456;
    const tid = 40000000;
    const pid = 700000000;

    test('emits <nga_dice> tag with official expanded details', () {
      final html = NgaContentParser.parse(
        '[dice]4d6[/dice]',
        authorId: authorId,
        tid: tid,
        pid: pid,
      );

      final expected = DiceRoller.roll(
        '4d6',
        DiceContext(authorId: authorId, topicId: tid, postId: pid),
      );
      expect(
        html,
        "<nga_dice original='4d6' expanded='${expected.expanded}' "
        "total='${expected.total}'></nga_dice>",
      );
    });

    test('leaves invalid non-dice content untouched like official parser', () {
      final html = NgaContentParser.parse(
        '[dice]hello[/dice] [dice]2d6-1[/dice] [dice][/dice]',
        authorId: authorId,
        tid: tid,
        pid: pid,
      );

      expect(html, isNot(contains('<nga_dice')));
      expect(html, contains('[dice]hello[/dice]'));
      expect(html, contains('[dice]2d6-1[/dice]'));
      expect(html, contains('[dice][/dice]'));
    });

    test('does not roll [dice] inside [code] blocks or consume seed', () {
      final html = NgaContentParser.parse(
        '[code][dice]4d6[/dice][/code]真实：[dice]d100[/dice]',
        authorId: authorId,
        tid: tid,
        pid: pid,
      );

      final expected = DiceRoller.roll(
        'd100',
        DiceContext(authorId: authorId, topicId: tid, postId: pid),
      );
      expect(html, contains('<pre><code>[dice]4d6[/dice]</code></pre>'));
      expect(
        html,
        contains(
          "真实：<nga_dice original='d100' expanded='${expected.expanded}' "
          "total='${expected.total}'></nga_dice>",
        ),
      );
    });

    test('uses independent seedOffset when dice only appear in collapse blocks', () {
      final html = NgaContentParser.parse(
        '[collapse=折叠1][dice]d100[/dice][/collapse]'
        '[collapse=折叠2][dice]d100[/dice][/collapse]',
        authorId: authorId,
        tid: tid,
        pid: pid,
      );

      final collapse1 = DiceRoller.roll(
        'd100',
        DiceContext(
          authorId: authorId,
          topicId: tid,
          postId: pid,
          seedOffset: 1,
        ),
      );
      final collapse2 = DiceRoller.roll(
        'd100',
        DiceContext(
          authorId: authorId,
          topicId: tid,
          postId: pid,
          seedOffset: 2,
        ),
      );

      expect(
        html,
        contains(
          "<collapse title='折叠1'><nga_dice original='d100' "
          "expanded='${collapse1.expanded}' total='${collapse1.total}'></nga_dice></collapse>",
        ),
      );
      expect(
        html,
        contains(
          "<collapse title='折叠2'><nga_dice original='d100' "
          "expanded='${collapse2.expanded}' total='${collapse2.total}'></nga_dice></collapse>",
        ),
      );
    });

    test('collapse inherits outer rndseed when outer dice already rolled', () {
      final html = NgaContentParser.parse(
        '外1[dice]d100[/dice]'
        '[collapse=折叠1][dice]d100[/dice][/collapse]'
        '外2[dice]d100[/dice]'
        '[collapse=折叠2][dice]d100[/dice][/collapse]',
        authorId: authorId,
        tid: tid,
        pid: pid,
      );

      final outerCtx = DiceContext(
        authorId: authorId,
        topicId: tid,
        postId: pid,
        seedOffset: 0,
      );
      final outer1 = DiceRoller.roll('d100', outerCtx);
      final outer2 = DiceRoller.roll('d100', outerCtx);
      final collapse1 = DiceRoller.roll('d100', outerCtx.forkForCollapse(1));
      final collapse2 = DiceRoller.roll('d100', outerCtx.forkForCollapse(2));

      expect(collapse1, equals(collapse2));
      expect(
        html,
        contains(
          "外1<nga_dice original='d100' expanded='${outer1.expanded}' "
          "total='${outer1.total}'></nga_dice>",
        ),
      );
      expect(
        html,
        contains(
          "外2<nga_dice original='d100' expanded='${outer2.expanded}' "
          "total='${outer2.total}'></nga_dice>",
        ),
      );
      expect(
        html,
        contains(
          "<collapse title='折叠1'><nga_dice original='d100' "
          "expanded='${collapse1.expanded}' total='${collapse1.total}'></nga_dice></collapse>",
        ),
      );
      expect(
        html,
        contains(
          "<collapse title='折叠2'><nga_dice original='d100' "
          "expanded='${collapse2.expanded}' total='${collapse2.total}'></nga_dice></collapse>",
        ),
      );
    });
  });
}
