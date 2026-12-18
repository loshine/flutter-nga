import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  Widget wrapStyle(AppDesignStyle style, Widget child) {
    final base = ThemeBuilder.buildLightTheme(Colors.brown);
    return AppDesignStyleScope(
      style: style,
      nativeLiquidGlassSupported: false,
      macTitlebarInset: 0,
      child: MaterialApp(
        theme: ThemeBuilder.applyDesignStyle(
          base,
          isAppleStyle: style == AppDesignStyle.apple,
        ),
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  testWidgets(
    'AppActivityIndicator uses LoadingIndicator on Material standard size and CircularProgressIndicator on compact size',
    (tester) async {
      await tester.pumpWidget(
        wrapStyle(AppDesignStyle.material, const AppActivityIndicator()),
      );
      expect(find.byType(LoadingIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(CupertinoActivityIndicator), findsNothing);

      await tester.pumpWidget(
        wrapStyle(
          AppDesignStyle.material,
          const AppActivityIndicator(radius: 8, strokeWidth: 2),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final compactIndicator = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(compactIndicator.backgroundColor, Colors.transparent);
      expect(find.byType(LoadingIndicator), findsNothing);
    },
  );

  testWidgets(
    'AppActivityIndicator keeps CupertinoActivityIndicator on Apple style',
    (tester) async {
      await tester.pumpWidget(
        wrapStyle(AppDesignStyle.apple, const AppActivityIndicator()),
      );
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.byType(LoadingIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}
