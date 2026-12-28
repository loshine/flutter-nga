import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

typedef PageSelectedCallback = Function(bool, int);

class TopicPageSelectDialog extends StatefulWidget {
  final int currentPage;
  final int maxPage;
  final int? maxFloor;
  final PageSelectedCallback? pageSelectedCallback;
  final bool embedded;

  const TopicPageSelectDialog({
    super.key,
    required this.maxPage,
    this.maxFloor,
    required this.currentPage,
    this.pageSelectedCallback,
    this.embedded = false,
  });

  static Future<void> show(
    BuildContext context, {
    required int currentPage,
    required int maxPage,
    int? maxFloor,
    PageSelectedCallback? pageSelectedCallback,
  }) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => TopicPageSelectDialog(
        currentPage: currentPage,
        maxPage: maxPage,
        maxFloor: maxFloor,
        pageSelectedCallback: pageSelectedCallback,
        embedded: true,
      ),
    );
  }

  @override
  State<TopicPageSelectDialog> createState() => _TopicPageSelectState();
}

class _TopicPageSelectState extends State<TopicPageSelectDialog> {
  late int _currentVal;
  late TextEditingController _inputController;
  bool _isPage = true;

  bool get _canJumpFloor => widget.maxFloor != null;

  int get _maxVal {
    final raw = _isPage ? widget.maxPage : (widget.maxFloor ?? 1);
    return raw < 1 ? 1 : raw;
  }

  @override
  void initState() {
    super.initState();
    _currentVal = widget.currentPage.clamp(1, _maxVal);
    _inputController = TextEditingController(text: '$_currentVal');
  }

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  void _setValue(int next, {bool updateText = true}) {
    final clamped = next.clamp(1, _maxVal);
    setState(() {
      _currentVal = clamped;
      if (updateText) {
        final text = '$clamped';
        _inputController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
    });
  }

  void _submit() {
    final parsed = int.tryParse(_inputController.text.trim());
    final target = (parsed ?? _currentVal).clamp(1, _maxVal);
    widget.pageSelectedCallback?.call(_isPage, target);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final isMac = context.isMacDesktopAppleStyle;
    final maxVal = _maxVal;
    final unit = _isPage ? '页' : '楼';
    final sliderDivisions = maxVal > 1
        ? (!isApple && maxVal > 20 ? null : maxVal - 1)
        : 1;

    final body = SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isApple ? 16 : 24,
          widget.embedded ? 4 : (isApple ? 12 : 24),
          isApple ? 16 : 24,
          20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isApple)
              Row(
                children: [
                  CupertinoButton(
                    key: const ValueKey('apple_sheet_cancel'),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size(isMac ? 36 : 44, isMac ? 32 : 44),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      '取消',
                      style: TextStyle(
                        fontSize: isMac ? 13 : 16,
                        color: colorScheme.primary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '跳转',
                      textAlign: TextAlign.center,
                      style: M3Dialog.titleStyle(context),
                    ),
                  ),
                  CupertinoButton(
                    key: const ValueKey('apple_sheet_confirm'),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size(isMac ? 36 : 44, isMac ? 32 : 44),
                    onPressed: _submit,
                    child: Text(
                      '确认',
                      style: TextStyle(
                        fontSize: isMac ? 13 : 16,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              )
            else
              Text("跳转", style: M3Dialog.titleStyle(context)),
            const SizedBox(height: 16),
            // 精确步进与数字直输，高楼帖无需反复微调滑块
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.filledTonal(
                  tooltip: '减少',
                  icon: const Icon(Icons.remove),
                  onPressed: _currentVal > 1
                      ? () => _setValue(_currentVal - 1)
                      : null,
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 112,
                  child: TextField(
                    key: const ValueKey('page_jump_input'),
                    controller: _inputController,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.go,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: textTheme.titleLarge?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      prefixText: '第 ',
                      suffixText: ' $unit',
                      isDense: isApple,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                    ),
                    onChanged: (text) {
                      final parsed = int.tryParse(text);
                      if (parsed != null) {
                        _setValue(parsed, updateText: false);
                      }
                    },
                    onSubmitted: (_) => _submit(),
                  ),
                ),
                const SizedBox(width: 12),
                IconButton.filledTonal(
                  tooltip: '增加',
                  icon: const Icon(Icons.add),
                  onPressed: _currentVal < maxVal
                      ? () => _setValue(_currentVal + 1)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                '共 $maxVal $unit',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 8),
            AppSlider(
              value: _currentVal.clamp(1, maxVal).toDouble(),
              min: 1,
              max: maxVal > 1 ? maxVal.toDouble() : 2.0,
              divisions: sliderDivisions,
              label: '第 $_currentVal $unit',
              onChanged: maxVal > 1
                  ? (double newValue) => _setValue(newValue.round())
                  : null,
            ),
            if (_canJumpFloor) ...[
              const SizedBox(height: 12),
              Center(
                child: AppSegmentedControl<bool>(
                  expand: false,
                  segments: [
                    AppSegment<bool>(
                      value: true,
                      label: '页码',
                      icon: AppIcons.resolve(context, Icons.pages),
                    ),
                    AppSegment<bool>(
                      value: false,
                      label: '楼层',
                      icon: AppIcons.resolve(context, Icons.layers),
                    ),
                  ],
                  selected: _isPage,
                  onChanged: (bool nextIsPage) {
                    _isPage = nextIsPage;
                    _setValue(_isPage ? widget.currentPage : 1);
                  },
                ),
              ),
            ],
            if (!isApple) ...[
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    child: const Text("取消"),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _submit, child: const Text("确认")),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    if (widget.embedded) return body;

    if (context.isAppleStyle) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: LiquidGlassSurface(
            borderRadius: BorderRadius.circular(22),
            child: body,
          ),
        ),
      );
    }

    return M3SelectionDialogFrame(child: body);
  }
}
