import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/settings/persisted_toggle_notifier.dart';

/// 发帖、回帖时是否按 Markdown 书写，默认关闭并记住上次的选择。
class MarkdownEditorNotifier extends PersistedToggleNotifier {
  MarkdownEditorNotifier() : super(PrefsKeys.publishMarkdownEnabled);
}

final markdownEditorProvider = NotifierProvider<MarkdownEditorNotifier, bool>(
  MarkdownEditorNotifier.new,
);
