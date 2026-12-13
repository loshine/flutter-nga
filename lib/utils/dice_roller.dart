class DiceContext {
  final int authorId;
  final int topicId;
  final int postId;
  final int seedOffset;
  int? _rndSeed;

  DiceContext({
    required this.authorId,
    required this.topicId,
    required this.postId,
    this.seedOffset = 0,
  });

  int _ensureSeed() {
    if (_rndSeed != null && _rndSeed != 0) return _rndSeed!;
    var seed = authorId + topicId + postId;
    if (topicId > 10246184 || postId > 200188932) seed += seedOffset;
    if (seed == 0) seed = DateTime.now().millisecond % 10000;
    _rndSeed = seed;
    return seed;
  }

  int _nextSeed() {
    final current = _ensureSeed();
    final next = (current * 9301 + 49297) % 233280;
    _rndSeed = next;
    return next;
  }

  int nextRoll(int faces) {
    final seed = _nextSeed();
    return (seed * faces) ~/ 233280 + 1;
  }

  /// 对齐官网 `ubbcode.collapse.load` 的 `__NUKE.inheritClone`：
  /// 若外层已掷过骰子，沿用外层当前的 `_rndSeed` 起点；
  /// 否则使用折叠块对应的 `seedOffset` 延迟初始化种子。
  DiceContext forkForCollapse(int collapseSeedOffset) {
    final child = DiceContext(
      authorId: authorId,
      topicId: topicId,
      postId: postId,
      seedOffset: collapseSeedOffset,
    );
    if (_rndSeed != null && _rndSeed != 0) {
      child._rndSeed = _rndSeed;
    }
    return child;
  }
}

typedef DiceResult = ({
  String original,
  String expanded,
  String total,
  bool isError,
});

class DiceRoller {
  static final _pattern = RegExp(
    r'(\+)(\d{0,10})(?:(d)(\d{1,10}))?',
    caseSensitive: false,
  );

  static DiceResult roll(String expression, DiceContext context) {
    if (expression.trim().isEmpty) {
      return (
        original: expression,
        expanded: '',
        total: 'ERROR',
        isError: true,
      );
    }
    final working = '+$expression';
    final matches = _pattern.allMatches(working).toList();
    final output = StringBuffer();
    var cursor = 0;
    var sum = 0;
    var hasError = false;

    for (final match in matches) {
      output.write(working.substring(cursor, match.start));
      final digitsToken = match.group(2) ?? '';
      final hasDice = match.group(3) != null;
      final facesToken = match.group(4) ?? '';
      final diceCount = int.tryParse(digitsToken) ?? (hasDice ? 1 : 0);

      if (!hasDice) {
        output.write('+$diceCount');
        sum += diceCount;
      } else {
        final faces = int.tryParse(facesToken);
        if (faces == null || faces <= 0) {
          hasError = true;
          output.write('+INVALID');
        } else if (diceCount > 10 || faces > 100000) {
          hasError = true;
          output.write('+OUT OF LIMIT');
        } else {
          for (var i = 0; i < diceCount; i++) {
            final roll = context.nextRoll(faces);
            output.write('+d$faces($roll)');
            sum += roll;
          }
        }
      }
      cursor = match.end;
    }
    output.write(working.substring(cursor));
    var expanded = output.toString();
    if (expanded.isNotEmpty) expanded = expanded.substring(1);

    return (
      original: expression,
      expanded: expanded,
      total: hasError ? 'ERROR' : '$sum',
      isError: hasError,
    );
  }
}
