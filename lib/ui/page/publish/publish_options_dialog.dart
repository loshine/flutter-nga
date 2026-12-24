import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/post_options.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/bbcode_builder.dart';

/// [PostOptions] 与问答模板的回答。
typedef PublishOptions = ({PostOptions options, List<QuestionAnswer> answers});

/// 发帖选项，对应网页版编辑器正文上方的勾选项和下方的问答模板。
class PublishOptionsDialog extends HookWidget {
  const PublishOptionsDialog({
    super.key,
    required this.isNewTopic,
    required this.showQuestions,
    required this.initial,
    this.draft,
    this.loadDraft,
  });

  final bool isNewTopic;
  final bool showQuestions;
  final PublishOptions initial;
  final PostDraft? draft;

  /// [draft] 为空时用来查询版主权限和主题指定的问题；没有需要查询的内容时为空。
  final Future<PostDraft> Function()? loadDraft;

  /// 点击「确定」时返回新的选项，取消返回 `null`。
  static Future<PublishOptions?> show(
    BuildContext context, {
    required bool isNewTopic,
    required bool showQuestions,
    required PublishOptions initial,
    PostDraft? draft,
    Future<PostDraft> Function()? loadDraft,
  }) => showDialog<PublishOptions>(
    context: context,
    builder: (_) => PublishOptionsDialog(
      isNewTopic: isNewTopic,
      showQuestions: showQuestions,
      initial: initial,
      draft: draft,
      loadDraft: loadDraft,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final attempt = useState(0);
    final loading = useFuture(
      useMemoized(() => draft == null ? loadDraft?.call() : null, [
        attempt.value,
      ]),
      preserveState: false,
    );
    final data = draft ?? loading.data;
    final wasHidden = draft?.hidden ?? false;
    final hidden = useState(initial.options.hidden ?? wasHidden);
    final selfReply = useState(initial.options.selfReply);
    final replyOnce = useState(initial.options.replyOnce);
    final replyAnonymous = useState(initial.options.replyAnonymous);
    // 按问题的序号保存。
    final answers = useRef({
      for (final (i, item) in initial.answers.indexed) i: item.answer,
    });
    final questions = [if (showQuestions) ...?data?.questions];

    void submit() => Navigator.of(context).pop((
      options: PostOptions(
        hidden: hidden.value == wasHidden ? null : hidden.value,
        selfReply: selfReply.value,
        replyOnce: replyOnce.value,
        replyAnonymous: replyAnonymous.value,
      ),
      answers: [
        for (final (i, question) in questions.indexed)
          (question: question, answer: answers.value[i] ?? ''),
      ],
    ));

    return M3Dialog(
      title: '发帖选项',
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OptionSwitch(title: '隐藏内容', subtitle: '仅版主可见', value: hidden),
          if (isNewTopic) ...[
            _OptionSwitch(title: '只有作者和版主可回复', value: selfReply),
            _OptionSwitch(
              title: '每个用户只能回复一次',
              subtitle: '2000 个回复之内有效，发帖人不受限制',
              value: replyOnce,
            ),
            if (data?.isModerator ?? false)
              _OptionSwitch(
                title: '回复自动匿名',
                subtitle: '此主题的所有回复自动匿名',
                value: replyAnonymous,
              ),
          ],
          if (questions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('回答主题中指定的问题', style: theme.textTheme.titleSmall),
            for (final (i, question) in questions.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                // 问题可能很长，输入框的 labelText 只显示一行。
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(question, style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 4),
                      TextFormField(
                        initialValue: answers.value[i],
                        onChanged: (value) => answers.value[i] = value,
                      ),
                    ],
                  ),
                ),
              ),
          ],
          if (loading.connectionState == ConnectionState.waiting)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Center(child: AppActivityIndicator()),
            )
          else if (loading.hasError)
            Row(
              children: [
                Expanded(
                  child: Text(
                    isNewTopic ? '版主选项加载失败' : '主题指定的问题加载失败',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => attempt.value++,
                  child: const Text('重试'),
                ),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: submit, child: const Text('确定')),
      ],
    );
  }
}

class _OptionSwitch extends StatelessWidget {
  const _OptionSwitch({
    required this.title,
    this.subtitle,
    required this.value,
  });

  final String title;
  final String? subtitle;
  final ValueNotifier<bool> value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: () => value.value = !value.value,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyLarge),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AppSwitch(value: value.value, onChanged: (v) => value.value = v),
            ],
          ),
        ),
      ),
    );
  }
}
