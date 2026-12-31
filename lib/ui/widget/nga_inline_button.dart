import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/dimen.dart';

/// 正文链接后面的小色块按钮，不参与文字选择。
class NgaInlineButton extends StatelessWidget {
  const NgaInlineButton({
    super.key,
    required this.semanticLabel,
    required this.onTap,
    required this.child,
  });

  final String semanticLabel;
  final VoidCallback onTap;

  /// 文字和图标都用主题色上的前景色。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SelectionContainer.disabled(
      child: Semantics(
        button: true,
        label: semanticLabel,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            // 色块很小，左右多留一些点击范围。
            margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: colorScheme.primary,
              borderRadius: BorderRadius.circular(Dimen.radiusXS),
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: colorScheme.onPrimary,
                fontSize: 13,
                height: 1.4,
              ),
              child: IconTheme.merge(
                data: IconThemeData(color: colorScheme.onPrimary, size: 18),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
