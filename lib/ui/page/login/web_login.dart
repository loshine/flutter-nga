import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class ExternalLogin extends StatelessWidget {
  const ExternalLogin({
    super.key,
    required this.url,
    required ValueChanged<String> onLogin,
  });

  final Uri url;

  @override
  Widget build(BuildContext context) {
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
}
