import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/message.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;

class MessageItemWidget extends StatelessWidget {
  final Message message;

  const MessageItemWidget({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    if (isApple) {
      final children = <Widget>[];
      children.add(
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AvatarWidget(
                message.user.avatar,
                buffs: message.user.buffs,
                size: 24,
                username: message.user.username,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name_utils.getShowName(message.user.username ?? ''),
                        style: textTheme.titleSmall?.copyWith(
                          color: colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (message.isHidden || message.ip != null)
                        Text(
                          [
                            if (message.isHidden) '[隐藏]',
                            if (message.ip != null) message.ip!,
                          ].join(' '),
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: Dimen.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Text(
                code_utils.formatPostDate((message.time ?? 0) * 1000),
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: Dimen.bodySmall,
                ),
              ),
            ],
          ),
        ),
      );
      if (!code_utils.isStringEmpty(message.subject)) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              code_utils.unescapeHtml(message.subject),
              style: TextStyle(
                fontSize: Dimen.titleLarge,
                fontWeight: FontWeight.bold,
                color: textTheme.bodyLarge?.color,
              ),
            ),
          ),
        );
      }
      children.add(
        SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: NgaHtmlContentWidget(
              content: message.content,
              horizontalPadding: 16,
            ),
          ),
        ),
      );
      children.add(const Divider(height: 1));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    final hasSubject = !code_utils.isStringEmpty(message.subject);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Material(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Dimen.radiusL),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AvatarWidget(
                      message.user.avatar,
                      buffs: message.user.buffs,
                      size: 36,
                      username: message.user.username,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name_utils.getShowName(message.user.username ?? ''),
                            style: textTheme.titleSmallEmphasizedOrSemiBold
                                ?.copyWith(color: colorScheme.onSurface),
                          ),
                          if (message.isHidden || message.ip != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                [
                                  if (message.isHidden) '[隐藏]',
                                  if (message.ip != null) message.ip!,
                                ].join(' '),
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      code_utils.formatPostDate((message.time ?? 0) * 1000),
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasSubject) ...[
                const SizedBox(height: Dimen.spacingM),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    code_utils.unescapeHtml(message.subject),
                    style: textTheme.titleMediumEmphasizedOrBold?.copyWith(
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: Dimen.spacingM),
              SizedBox(
                width: double.infinity,
                child: NgaHtmlContentWidget(
                  content: message.content,
                  horizontalPadding: 16,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
