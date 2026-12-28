import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/forum_detail/child_forum_item_widget.dart';
import 'package:flutter_nga/ui/widget/forum_icon_widget.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  testWidgets(
    'ChildForumItemWidget sizes icon to 28pt on macOS, 36pt on iOS, and 48pt on Material',
    (tester) async {
      final forum = ChildForum(100, '诡秘之主', 200, selected: true);

      Widget buildApp({
        required AppDesignStyle style,
        required TargetPlatform platform,
      }) => AppDesignStyleScope(
        style: style,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: platform == TargetPlatform.macOS ? 52 : 0,
        child: MaterialApp(
          theme: ThemeBuilder.applyDesignStyle(
            ThemeBuilder.buildLightTheme(Colors.brown),
            isAppleStyle: style == AppDesignStyle.apple,
            isMacDesktop:
                style == AppDesignStyle.apple &&
                platform == TargetPlatform.macOS,
          ).copyWith(platform: platform),
          home: Scaffold(
            body: ChildForumItemWidget(forum, onToggleSubscription: (_, _) {}),
          ),
        ),
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(
        buildApp(style: AppDesignStyle.apple, platform: TargetPlatform.macOS),
      );
      expect(
        tester.widget<ForumIconWidget>(find.byType(ForumIconWidget)).size,
        28,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(
        buildApp(style: AppDesignStyle.apple, platform: TargetPlatform.iOS),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ForumIconWidget>(find.byType(ForumIconWidget)).size,
        36,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        buildApp(
          style: AppDesignStyle.material,
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ForumIconWidget>(find.byType(ForumIconWidget)).size,
        48,
      );
    },
  );
}
