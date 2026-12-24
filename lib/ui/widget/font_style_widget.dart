import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/bbcode_form_dialog.dart';
import 'package:flutter_nga/ui/widget/font_color_dialog.dart';
import 'package:flutter_nga/ui/widget/font_size_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/bbcode_builder.dart';
import 'package:flutter_nga/utils/dimen.dart';

typedef InputCallback = void Function(
  String startTag,
  String endTag,
  bool hasEnd,
);

typedef _FormatAction = ({
  String label,
  IconData icon,
  IconData appleIcon,
  void Function(BuildContext context, _BbcodeEditor editor) onTap,
});

/// 点击格式按钮时的正文快照，以及往正文插入代码的方法。
class _BbcodeEditor {
  _BbcodeEditor(this.insert, TextEditingValue value)
    : _text = value.text,
      _selection = value.selection.isValid
          ? value.selection
          : TextSelection.collapsed(offset: value.text.length);

  final InputCallback insert;
  final String _text;
  final TextSelection _selection;

  String get selected => _selection.textInside(_text).trim();
  String get selectedUrl => isHttpUrl(selected) ? selected : '';

  void wrap(String startTag, String endTag) => insert(startTag, endTag, true);

  /// 在选中文字之后插入，保留选中的内容。
  void insertAfterSelection(String code) {
    if (_selection.isCollapsed) {
      insert(code, '', false);
    } else {
      insert('', code, true);
    }
  }

  /// `======` 须独占一行才会显示成分隔线。
  void insertDivider() {
    final before = _selection.textBefore(_text) + _selection.textInside(_text);
    final after = _selection.textAfter(_text);
    final lead = before.isEmpty || before.endsWith('\n') ? '' : '\n';
    insertAfterSelection('$lead======${after.startsWith('\n') ? '' : '\n'}');
  }

  /// 弹出表单填写参数后插入；选中文字已填进表单时用结果替换它。
  Future<void> insertForm(
    BuildContext context, {
    required String title,
    required List<BbcodeField> fields,
    required BbcodeResult Function(List<String> values) build,
  }) async {
    final code = await BbcodeFormDialog.show(
      context,
      title: title,
      fields: fields,
      build: build,
    );
    if (code == null) return;
    if (selected.isNotEmpty && fields.any((f) => f.initialValue == selected)) {
      insert(code, '', false);
    } else {
      insertAfterSelection(code);
    }
  }

  /// 弹出选项列表，选择后用对应标签包裹选中文字。
  Future<void> wrapWithOption(
    BuildContext context, {
    required String title,
    required List<({String label, String start, String end})> options,
  }) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (sheetContext) => M3ActionListSheet(
        title: title,
        embedded: true,
        itemCount: options.length,
        itemBuilder: (_, index) {
          final option = options[index];
          return M3ActionListTile(
            leading: const SizedBox.shrink(),
            label: option.label,
            onTap: () {
              wrap(option.start, option.end);
              Navigator.of(sheetContext).pop();
            },
          );
        },
      ),
    );
  }
}

/// 格式面板，按钮与网页版编辑器一致（`ubbcode.codeHelpCommon` /
/// `codeHelpSpecial`，外加快捷工具栏的分隔线）。
class FontStyleWidget extends StatelessWidget {
  const FontStyleWidget({this.callback, this.readValue, super.key});

  final InputCallback? callback;

  /// 读取正文与选区，用于把选中文字带进表单。
  final TextEditingValue Function()? readValue;

  /// 网页版 `ubbcode.fonts`。
  static const _fonts = {
    'simsun': '宋体',
    'simhei': '黑体',
    'Arial': 'Arial',
    'Arial Black': 'Arial Black',
    'Book Antiqua': 'Book Antiqua',
    'Century Gothic': 'Century Gothic',
    'Comic Sans MS': 'Comic Sans MS',
    'Courier New': 'Courier New',
    'Georgia': 'Georgia',
    'Impact': 'Impact',
    'Tahoma': 'Tahoma',
    'Times New Roman': 'Times New Roman',
    'Trebuchet MS': 'Trebuchet MS',
    'Script MT Bold': 'Script MT Bold',
    'Stencil': 'Stencil',
    'Verdana': 'Verdana',
    'Lucida Console': 'Lucida Console',
  };

  /// 网页版支持高亮的语言。
  static const _codeLanguages = {
    'lua': 'Lua',
    'php': 'PHP',
    'c': 'C',
    'js': 'JavaScript',
    'xml': 'XML / HTML',
    'py': 'Python',
  };

  static final List<_FormatAction> _actions = [
    (
      label: '字号',
      icon: Icons.format_size,
      appleIcon: CupertinoIcons.textformat_size,
      onTap: (context, editor) =>
          FontSizeDialog.show(context, callback: editor.insert),
    ),
    (
      label: '颜色',
      icon: Icons.format_color_text,
      appleIcon: CupertinoIcons.paintbrush,
      onTap: (context, editor) =>
          FontColorDialog.show(context, callback: editor.insert),
    ),
    (
      label: '加粗',
      icon: Icons.format_bold,
      appleIcon: CupertinoIcons.bold,
      onTap: (_, editor) => editor.wrap('[b]', '[/b]'),
    ),
    (
      label: '斜体',
      icon: Icons.format_italic,
      appleIcon: CupertinoIcons.italic,
      onTap: (_, editor) => editor.wrap('[i]', '[/i]'),
    ),
    (
      label: '下划线',
      icon: Icons.format_underlined,
      appleIcon: CupertinoIcons.underline,
      onTap: (_, editor) => editor.wrap('[u]', '[/u]'),
    ),
    (
      label: '删除线',
      icon: Icons.strikethrough_s,
      appleIcon: CupertinoIcons.strikethrough,
      onTap: (_, editor) => editor.wrap('[del]', '[/del]'),
    ),
    (
      label: '字体',
      icon: Icons.font_download_outlined,
      appleIcon: CupertinoIcons.textformat_alt,
      onTap: (context, editor) => editor.wrapWithOption(
        context,
        title: '字体',
        options: [
          for (final MapEntry(:key, :value) in _fonts.entries)
            (label: value, start: '[font=$key]', end: '[/font]'),
        ],
      ),
    ),
    (
      label: '对齐',
      icon: Icons.format_align_center,
      appleIcon: CupertinoIcons.text_aligncenter,
      onTap: (context, editor) => editor.wrapWithOption(
        context,
        title: '对齐',
        options: const [
          (label: '左对齐', start: '[align=left]', end: '[/align]'),
          (label: '居中', start: '[align=center]', end: '[/align]'),
          (label: '右对齐', start: '[align=right]', end: '[/align]'),
        ],
      ),
    ),
    (
      // 用 [h] 而不是 ===：后者须独占一行，选中多行时也不生效。
      label: '标题',
      icon: Icons.title,
      appleIcon: CupertinoIcons.paragraph,
      onTap: (_, editor) => editor.wrap('[h]', '[/h]'),
    ),
    (
      label: '分隔线',
      icon: Icons.horizontal_rule,
      appleIcon: CupertinoIcons.minus,
      onTap: (_, editor) => editor.insertDivider(),
    ),
    (
      label: '浮动',
      icon: Icons.vertical_split_outlined,
      appleIcon: CupertinoIcons.square_split_2x1,
      onTap: (context, editor) => editor.wrapWithOption(
        context,
        title: '浮动',
        options: const [
          (label: '左浮动', start: '[l]', end: '[/l]'),
          (label: '右浮动', start: '[r]', end: '[/r]'),
        ],
      ),
    ),
    (
      label: '列表',
      icon: Icons.format_list_bulleted,
      appleIcon: CupertinoIcons.list_bullet,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '列表',
        fields: [
          BbcodeField(
            '列表内容',
            hint: '每行一条',
            initialValue: editor.selected,
            multiline: true,
          ),
        ],
        build: (v) => buildListCode(v[0]),
      ),
    ),
    (
      label: '引用',
      icon: Icons.format_quote,
      appleIcon: CupertinoIcons.text_quote,
      onTap: (_, editor) => editor.wrap('[quote]', '[/quote]'),
    ),
    (
      label: '折叠',
      icon: Icons.unfold_less,
      appleIcon: CupertinoIcons.chevron_up_chevron_down,
      onTap: (context, editor) async {
        final openTag = await BbcodeFormDialog.show(
          context,
          title: '折叠',
          fields: const [BbcodeField('提要（可不填）', hint: '显示在展开按钮旁')],
          build: (v) => buildCollapseOpenTag(v[0]),
        );
        if (openTag != null) editor.wrap(openTag, '[/collapse]');
      },
    ),
    (
      // 标签内侧不加换行：网页版会把首尾换行显示成空行。
      label: '代码',
      icon: Icons.code,
      appleIcon: CupertinoIcons.chevron_left_slash_chevron_right,
      onTap: (context, editor) => editor.wrapWithOption(
        context,
        title: '代码语言',
        options: [
          (label: '不指定', start: '[code]', end: '[/code]'),
          for (final MapEntry(:key, :value) in _codeLanguages.entries)
            (label: value, start: '[code=$key]', end: '[/code]'),
        ],
      ),
    ),
    (
      label: '表格',
      icon: Icons.table_chart_outlined,
      appleIcon: CupertinoIcons.table,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '表格',
        fields: [
          BbcodeField(
            '表格内容',
            hint: '姓名|职业\n张三|法师',
            helper: '每行一行，单元格用 | 隔开；也可以直接粘贴从表格软件复制的内容',
            initialValue: editor.selected,
            multiline: true,
          ),
        ],
        build: (v) => buildTableCode(v[0]),
      ),
    ),
    (
      label: '链接',
      icon: Icons.link,
      appleIcon: CupertinoIcons.link,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '链接',
        fields: [
          BbcodeField(
            '链接地址',
            hint: 'https://',
            initialValue: editor.selectedUrl,
            keyboardType: TextInputType.url,
          ),
          BbcodeField(
            '链接文字（可不填）',
            initialValue: editor.selectedUrl.isEmpty ? editor.selected : '',
          ),
        ],
        build: (v) => buildLinkCode(v[0], v[1]),
      ),
    ),
    (
      label: '图片',
      icon: Icons.image_outlined,
      appleIcon: CupertinoIcons.photo,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '图片',
        fields: [
          BbcodeField(
            '图片地址',
            hint: 'https://',
            helper: '本地图片请用「附件」上传',
            initialValue: editor.selectedUrl,
            keyboardType: TextInputType.url,
          ),
        ],
        build: (v) => buildImageCode(v[0]),
      ),
    ),
    (
      label: '相册',
      icon: Icons.photo_library_outlined,
      appleIcon: CupertinoIcons.photo_on_rectangle,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '相册',
        fields: [
          const BbcodeField('相册标题（可不填）'),
          BbcodeField(
            '图片地址',
            hint: '每行一个',
            helper: '第一张图片作为封面；可以先选中正文里已上传的图片代码',
            initialValue: editor.selected,
            multiline: true,
          ),
        ],
        build: (v) => buildAlbumCode(v[0], v[1]),
      ),
    ),
    (
      label: '视频',
      icon: Icons.smart_display_outlined,
      appleIcon: CupertinoIcons.play_rectangle,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '视频',
        fields: [
          BbcodeField(
            '视频地址',
            hint: 'https://',
            helper: '视频网站的分享地址或播放页面地址',
            initialValue: editor.selectedUrl,
            keyboardType: TextInputType.url,
          ),
        ],
        build: (v) => buildVideoCode(v[0]),
      ),
    ),
    (
      label: '@用户',
      icon: Icons.alternate_email,
      appleIcon: CupertinoIcons.at,
      onTap: (_, editor) => editor.wrap('[@', ']'),
    ),
    (
      label: '主题/回复',
      icon: Icons.tag,
      appleIcon: CupertinoIcons.number,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '主题/回复链接',
        fields: [
          BbcodeField.options(const [
            AppSegment(value: 'tid', label: '主题'),
            AppSegment(value: 'pid', label: '回复'),
          ]),
          const BbcodeField('ID', keyboardType: TextInputType.number),
          BbcodeField('链接文字（可不填）', initialValue: editor.selected),
        ],
        build: (v) => buildPostLinkCode(v[0], v[1], v[2]),
      ),
    ),
    (
      label: '骰子',
      icon: Icons.casino_outlined,
      appleIcon: CupertinoIcons.cube,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '投骰子',
        fields: const [
          BbcodeField(
            '骰子',
            hint: 'd100、2d6+1d4',
            helper: '2d6 表示两个 6 面骰子。结果可以推算，不要用于摇奖等关键场合',
          ),
        ],
        build: (v) => buildDiceCode(v[0]),
      ),
    ),
    (
      label: '注解',
      icon: Icons.menu_book_outlined,
      appleIcon: CupertinoIcons.book,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '注解',
        fields: [
          BbcodeField('词语', initialValue: editor.selected),
          const BbcodeField(
            '注解内容',
            helper: '同一页内相同的词共用一份注解，再次使用时可不填',
            multiline: true,
          ),
        ],
        build: (v) => buildDictCode(v[0], v[1]),
      ),
    ),
    (
      label: '随机段落',
      icon: Icons.shuffle,
      appleIcon: CupertinoIcons.shuffle,
      onTap: (_, editor) => editor.wrap('[randomblock]', '[/randomblock]'),
    ),
    (
      label: '嵌入网页',
      icon: Icons.web_asset,
      appleIcon: CupertinoIcons.globe,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '嵌入网页',
        fields: [
          BbcodeField(
            '网页地址',
            hint: 'https://',
            helper: '仅支持 wow.178.com、challonge.com、music.163.com，App 内显示为链接',
            initialValue: editor.selectedUrl,
            keyboardType: TextInputType.url,
          ),
          const BbcodeField('高度（像素，可不填）', keyboardType: TextInputType.number),
          const BbcodeField('宽度（像素，可不填）', keyboardType: TextInputType.number),
        ],
        build: (v) => buildIframeCode(v[0], v[1], v[2]),
      ),
    ),
    (
      label: '成就',
      icon: Icons.emoji_events_outlined,
      appleIcon: CupertinoIcons.rosette,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '自定义成就',
        fields: [
          const BbcodeField('成就名字'),
          BbcodeField('成就说明', initialValue: editor.selected),
          const BbcodeField(
            '图标地址（可不填）',
            helper: '仅网页版显示成就样式，App 内显示原始代码',
            keyboardType: TextInputType.url,
          ),
        ],
        build: (v) => buildAchievementCode(v[0], v[1], v[2]),
      ),
    ),
    (
      label: '魔兽人物',
      icon: Icons.shield_outlined,
      appleIcon: CupertinoIcons.shield,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: '魔兽世界人物',
        fields: [
          BbcodeField.options(const [
            AppSegment(value: 'cn', label: '国服'),
            AppSegment(value: 'tw', label: '台服'),
            AppSegment(value: 'us', label: '美服'),
            AppSegment(value: 'eu', label: '欧服'),
          ]),
          const BbcodeField('服务器名'),
          const BbcodeField('玩家名', helper: '仅网页版显示人物信息，App 内显示原始代码'),
        ],
        build: (v) => buildArmoryCode(v[0], v[1], v[2]),
      ),
    ),
    (
      label: 'D3人物',
      icon: Icons.local_fire_department_outlined,
      appleIcon: CupertinoIcons.flame,
      onTap: (context, editor) => editor.insertForm(
        context,
        title: 'Diablo3 人物',
        fields: [
          BbcodeField(
            '人物页面地址',
            hint: 'http://tw.battle.net/d3/zh/profile/…/hero/…',
            helper: '仅网页版显示人物信息，App 内显示为链接',
            initialValue: editor.selectedUrl,
            keyboardType: TextInputType.url,
          ),
        ],
        build: (v) => buildD3ArmoryCode(v[0]),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final grid = GridView(
      padding: EdgeInsets.only(bottom: bottomInset),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 90,
        // 图标、间距与上下留白，加一行随系统字号缩放的文字。
        mainAxisExtent: 52 + MediaQuery.textScalerOf(context).scale(16),
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      children: _actions.map((action) {
        final content = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isApple ? action.appleIcon : action.icon,
              size: isApple ? 20 : 24,
              color: colorScheme.onSurface,
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: isApple
                    ? TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      )
                    : textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
              ),
            ),
          ],
        );

        if (isApple) {
          return Material(
            color: colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: () => _run(context, action), child: content),
          );
        }

        final tileRadius = BorderRadius.circular(Dimen.radiusM);
        return Material(
          color: colorScheme.surfaceContainerLow,
          borderRadius: tileRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: tileRadius,
            onTap: () => _run(context, action),
            child: content,
          ),
        );
      }).toList(),
    );

    if (isApple) return grid;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: grid,
    );
  }

  void _run(BuildContext context, _FormatAction action) {
    final insert = callback;
    if (insert == null) return;
    action.onTap(
      context,
      _BbcodeEditor(insert, readValue?.call() ?? TextEditingValue.empty),
    );
  }
}
