import 'dart:math';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/ow_armory.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/shrink_to_width.dart';
import 'package:flutter_nga/utils/route.dart';

/// 守望先锋生涯卡片，布局和颜色取自网页版 `owarmory.proc`：左侧英雄头像，中间
/// 是合计与常用英雄的数据，右侧等级；点击展开英雄专属数据。
class NgaOwArmoryCard extends HookWidget {
  const NgaOwArmoryCard({
    super.key,
    required this.region,
    required this.battleTag,
    required this.armory,
  });

  final String region;
  final String battleTag;
  final OwArmory armory;

  /// 再窄时整体缩小，否则头像和等级之间放不下数据。
  static const _minWidth = 260.0;
  static const _sideSize = 62.0;
  static const _levelIconSize = 84.0;

  static const _backgroundColor = Color(0xFF1F2536);
  static const _abilitiesColor = Color(0xFF3C4860);
  static const _portraitBorder = Color(0xFFF7931E);
  static const _platformColor = Color(0xFF8D3939);
  static const _textColor = Color(0xFFB6B9C7);
  static const _brightColor = Color(0xFFF0EDF2);
  static const _tagColor = Color(0xFFFFD280);
  static const _valueColor = Color(0xFF3CB5E2);

  static const _totalStyle = TextStyle(
    color: _textColor,
    fontSize: 12,
    height: 1.4,
  );
  static const _heroStyle = TextStyle(
    color: _brightColor,
    fontSize: 13,
    height: 1.4,
  );

  static const _valueStyle = TextStyle(color: _valueColor, fontSize: 16);

  static const _platforms = {'xb': 'XBOX', 'ps': 'PSN'};

  @override
  Widget build(BuildContext context) {
    final isExpanded = useState(false);
    final hero = useMemoized(() => _pickHero(context), [
      region,
      battleTag,
      armory,
    ]);
    final abilities = hero?.abilities ?? const [];
    final card = ShrinkToWidth(
      minWidth: _minWidth,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _backgroundColor,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  _buildPortrait(hero),
                  Expanded(
                    child: Column(
                      spacing: 4,
                      children: [
                        _buildTotal(context),
                        if (hero != null) _buildHero(hero),
                      ],
                    ),
                  ),
                  _buildLevel(),
                ],
              ),
            ),
            if (isExpanded.value)
              Container(
                color: _abilitiesColor,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Wrap(
                  spacing: 12,
                  children: [
                    for (final (:label, :value) in abilities)
                      _stat(label, value, style: _totalStyle),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (abilities.isEmpty) return card;
    return Semantics(
      button: true,
      expanded: isExpanded.value,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => isExpanded.value = !isExpanded.value,
          child: card,
        ),
      ),
    );
  }

  /// 与网页版一样从常用英雄中随机选一个；结果记在当前页面，列表滚动回来时不变，
  /// 重新打开页面后再选。
  OwHero? _pickHero(BuildContext context) {
    final heroes = armory.heroes;
    if (heroes.isEmpty) return null;
    final bucket = PageStorage.maybeOf(context);
    final id = (NgaOwArmoryCard, region, battleTag);
    final saved = bucket?.readState(context, identifier: id);
    if (saved is int && saved < heroes.length) return heroes[saved];
    final index = Random().nextInt(heroes.length);
    bucket?.writeState(context, index, identifier: id);
    return heroes[index];
  }

  static Widget _buildPortrait(OwHero? hero) => Container(
    width: _sideSize,
    height: _sideSize,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      border: Border.all(color: _portraitBorder, width: 2),
      borderRadius: BorderRadius.circular(5),
    ),
    child: switch (hero?.iconUrl) {
      final url? => NgaArmoryImage(url, fit: BoxFit.cover),
      _ => null,
    },
  );

  /// 等级边框四周留白很多，放大后裁掉。
  Widget _buildLevel() => SizedBox.square(
    dimension: _sideSize,
    child: Stack(
      alignment: Alignment.center,
      children: [
        if (armory.levelIconUrl case final url?)
          Positioned(
            left: (_sideSize - _levelIconSize) / 2,
            top: (_sideSize - _levelIconSize) / 2,
            width: _levelIconSize,
            height: _levelIconSize,
            child: NgaArmoryImage(url),
          ),
        if (armory.level case final level?)
          Text(
            '$level',
            semanticsLabel: '等级 $level',
            style: const TextStyle(color: _brightColor, fontSize: 16),
          ),
      ],
    ),
  );

  Widget _buildTotal(BuildContext context) {
    final total = armory.total;
    const bright = TextStyle(color: _brightColor);
    final player = _wrap([
      Text(
        battleTag,
        style: _totalStyle.copyWith(
          color: _tagColor,
          fontWeight: FontWeight.bold,
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: _platformColor,
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          _platforms[region] ?? 'PC ${region.toUpperCase()}',
          style: _totalStyle.copyWith(color: _brightColor, fontSize: 10),
        ),
      ),
      Text('[ow.766.com]', style: _totalStyle.copyWith(fontSize: 10)),
    ]);
    return _wrap([
      MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => Routes.onLinkTap(
            context,
            OwArmory.profileUrl(region: region, battleTag: battleTag),
          ),
          child: player,
        ),
      ),
      Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: '总计对战'),
            TextSpan(text: '${total.games}', style: bright),
            const TextSpan(text: '场'),
            if (total.playTime.isNotEmpty) ...[
              const TextSpan(text: ' 共'),
              TextSpan(text: total.playTime, style: bright),
            ],
          ],
        ),
        style: _totalStyle,
      ),
      Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: '胜率'),
            TextSpan(text: '${total.winRate}%', style: bright),
            const TextSpan(text: ' 火力全开'),
            TextSpan(text: '${total.onFireRate}%', style: bright),
          ],
        ),
        style: _totalStyle,
      ),
      if (armory.updatedAt case final date?)
        Text(
          NgaArmoryFrame.dateLabel(date),
          style: _totalStyle.copyWith(fontSize: 10),
        ),
    ]);
  }

  static Widget _buildHero(OwHero hero) {
    final record = hero.record;
    return _wrap([
      Text(hero.name, style: _heroStyle.copyWith(fontSize: 18)),
      _stat('对战', '${record.games}', unit: '场'),
      if (_playTimeRegex.firstMatch(record.playTime) case final time?)
        _stat('共', time.group(1)!, unit: time.group(2)!),
      _stat('胜率', '${record.winRate}%'),
      _stat('火力全开', '${record.onFireRate}%'),
      _stat('场均', hero.average),
      _stat('击杀', hero.finalBlows),
      _stat('金牌', _trimZeros(hero.goldMedals.toStringAsFixed(2))),
    ]);
  }

  /// 时长的数字和单位。
  static final _playTimeRegex = RegExp(r'^([\d,.:]+)(.*)$');
  static final _trailingZerosRegex = RegExp(r'\.?0+$');

  static String _trimZeros(String decimal) =>
      decimal.replaceFirst(_trailingZerosRegex, '');

  static Widget _wrap(List<Widget> children) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    runSpacing: 2,
    children: children,
  );

  static Widget _stat(
    String label,
    String value, {
    String unit = '',
    TextStyle style = _heroStyle,
  }) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: label),
        TextSpan(text: value, style: _valueStyle),
        if (unit.isNotEmpty) TextSpan(text: unit),
      ],
    ),
    style: style,
  );
}
