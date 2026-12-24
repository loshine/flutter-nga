import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/bbcode_builder.dart';

/// [BbcodeFormDialog] 的一个参数：有 [options] 时为单选，否则为文本输入。
class BbcodeField {
  const BbcodeField(
    this.label, {
    this.hint,
    this.helper,
    this.initialValue = '',
    this.multiline = false,
    this.keyboardType,
  }) : options = const [];

  BbcodeField.options(this.options)
    : label = '',
      hint = null,
      helper = null,
      initialValue = options.first.value,
      multiline = false,
      keyboardType = null;

  final String label;
  final String? hint;
  final String? helper;
  final String initialValue;
  final bool multiline;
  final TextInputType? keyboardType;
  final List<AppSegment<String>> options;
}

/// 填写 BBCode 参数的表单，确定后返回 [build] 生成的代码，取消返回 null。
class BbcodeFormDialog extends StatefulWidget {
  const BbcodeFormDialog({
    super.key,
    required this.title,
    required this.fields,
    required this.build,
  });

  final String title;
  final List<BbcodeField> fields;

  /// 参数与 [fields] 顺序一致。
  final BbcodeResult Function(List<String> values) build;

  static Future<String?> show(
    BuildContext context, {
    required String title,
    required List<BbcodeField> fields,
    required BbcodeResult Function(List<String> values) build,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) =>
          BbcodeFormDialog(title: title, fields: fields, build: build),
    );
  }

  @override
  State<BbcodeFormDialog> createState() => _BbcodeFormDialogState();
}

class _BbcodeFormDialogState extends State<BbcodeFormDialog> {
  late final List<TextEditingController> _controllers = [
    for (final field in widget.fields)
      TextEditingController(text: field.initialValue),
  ];
  String? _error;

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final result = widget.build([for (final c in _controllers) c.text]);
    if (result.code == null) {
      setState(() => _error = result.error);
      return;
    }
    Navigator.of(context).pop(result.code);
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Widget _buildField(int index, {required bool autofocus}) {
    final field = widget.fields[index];
    final controller = _controllers[index];
    if (field.options.isNotEmpty) {
      return AppSegmentedControl<String>(
        segments: field.options,
        selected: controller.text,
        showSelectedIcon: false,
        onChanged: (value) => setState(() {
          controller.text = value;
          _error = null;
        }),
      );
    }
    final isLast = index == widget.fields.length - 1;
    return TextField(
      controller: controller,
      autofocus: autofocus,
      minLines: field.multiline ? 3 : 1,
      maxLines: field.multiline ? 6 : 1,
      keyboardType: field.multiline
          ? TextInputType.multiline
          : field.keyboardType,
      textInputAction: field.multiline
          ? TextInputAction.newline
          : (isLast ? TextInputAction.done : TextInputAction.next),
      decoration: InputDecoration(
        labelText: field.label,
        hintText: field.hint,
        helperText: field.helper,
        helperMaxLines: 4,
        alignLabelWithHint: field.multiline,
      ),
      onChanged: (_) => _clearError(),
      onSubmitted: isLast && !field.multiline ? (_) => _submit() : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 已用选中文字填好的输入框不抢焦点，直接从第一个空的开始填。
    final emptyIndex = widget.fields.indexWhere(
      (f) => f.options.isEmpty && f.initialValue.isEmpty,
    );
    final focusIndex = emptyIndex >= 0
        ? emptyIndex
        : widget.fields.indexWhere((f) => f.options.isEmpty);

    return M3Dialog(
      title: widget.title,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < widget.fields.length; i++)
            Padding(
              // 顶部留白避免浮动标签被滚动区域裁掉。
              padding: EdgeInsets.only(top: i == 0 ? 6 : 14),
              child: _buildField(i, autofocus: i == focusIndex),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('插入')),
      ],
    );
  }
}
