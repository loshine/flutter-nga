import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';

class ExternalLogin extends StatelessWidget {
  const ExternalLogin({
    super.key,
    required this.url,
    required ValueChanged<String> onLogin,
  });

  final Uri url;

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('请在浏览器登录后，点击右上角导入 Cookies'),
            TextButton(
              onPressed: () => launchUrl(url, webOnlyWindowName: '_blank'),
              child: const Text('打开 NGA 登录页'),
            ),
          ],
        ),
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Dimen.spacingXL),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '请在浏览器登录后，点击右上角导入 Cookies',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: Dimen.spacingL),
            FilledButton(
              onPressed: () => launchUrl(url, webOnlyWindowName: '_blank'),
              child: const Text('打开 NGA 登录页'),
            ),
          ],
        ),
      ),
    );
  }
}
