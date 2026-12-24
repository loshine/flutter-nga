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
  void Function(_BbcodeEditor editor) onTap,
});

/// 点击格式按钮时的正文快照，以及往正文插入代码的方法。
class _BbcodeEditor {
  _BbcodeEditor(this.context, this.insert, this._value);

  final BuildContext context;
  final InputCallback insert;
  final TextEditingValue _value;

  String get selected => _value.selection.textInside(_value.text).trim();

  /// 选中的多行文字，保留首行缩进，便于和后面各行比较层级。
  String get selectedLines => _value.selection
      .textInside(_value.text)
      .trimRight()
      .replaceFirst(RegExp(r'^(?:[^\S\n]*\n)+'), '');
  String get selectedUrl => isHttpUrl(selected) ? selected : '';

  /// 地址输入框，选中的是网址时自动填入。
  BbcodeField urlField(
    String label, {
    String hint = 'https://',
    String? helper,
  }) => BbcodeField(
    label,
    hint: hint,
    helper: helper,
    initialValue: selectedUrl,
    keyboardType: TextInputType.url,
  );

  void wrap(String startTag, String endTag) => insert(startTag, endTag, true);

  /// 在选中文字之后插入，保留选中的内容。
  void insertAfterSelection(String code) =>
      insert('${_value.selection.textInside(_value.text)}$code', '', false);

  /// `======` 须独占一行才会显示成分隔线。
  void insertDivider() {
    final before = _value.text.substring(0, _value.selection.end);
    final after = _value.selection.textAfter(_value.text);
    final lead = before.isEmpty || before.endsWith('\n') ? '' : '\n';
    insertAfterSelection('$lead======${after.startsWith('\n') ? '' : '\n'}');
  }

  /// 弹出表单填写参数后插入；选中文字已填进表单时用结果替换它。
  Future<void> insertForm({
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
    final prefilled = fields.any(
      (f) => f.options.isEmpty && f.initialValue.trim() == selected,
    );
    if (selected.isNotEmpty && prefilled) {
      // 表单里去掉了选区首尾的空白，替换时补回，避免前后段落粘连。
      final raw = _value.selection.textInside(_value.text);
      insert(raw.replaceFirst(selected, code), '', false);
    } else {
      insertAfterSelection(code);
    }
  }

  /// 弹出选项列表，选择后用对应标签包裹选中文字。
  Future<void> wrapWithOption({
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
/// `codeHelpSpecial`，外加快捷工具栏的分隔线、可视化编辑器的上标和下标）。
class FontStyleWidget extends StatelessWidget {
  const FontStyleWidget({this.callback, this.readValue, super.key});

  final InputCallback? callback;

  /// 读取正文与选区，用于把选中文字带进表单；须与 [callback] 一起提供。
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
      onTap: (editor) =>
          FontSizeDialog.show(editor.context, callback: editor.insert),
    ),
    (
      label: '颜色',
      icon: Icons.format_color_text,
      appleIcon: CupertinoIcons.paintbrush,
      onTap: (editor) =>
          FontColorDialog.show(editor.context, callback: editor.insert),
    ),
    (
      label: '加粗',
      icon: Icons.format_bold,
      appleIcon: CupertinoIcons.bold,
      onTap: (editor) => editor.wrap('[b]', '[/b]'),
    ),
    (
      label: '斜体',
      icon: Icons.format_italic,
      appleIcon: CupertinoIcons.italic,
      onTap: (editor) => editor.wrap('[i]', '[/i]'),
    ),
    (
      label: '下划线',
      icon: Icons.format_underlined,
      appleIcon: CupertinoIcons.underline,
      onTap: (editor) => editor.wrap('[u]', '[/u]'),
    ),
    (
      label: '删除线',
      icon: Icons.strikethrough_s,
      appleIcon: CupertinoIcons.strikethrough,
      onTap: (editor) => editor.wrap('[del]', '[/del]'),
    ),
    (
      label: '上标',
      icon: Icons.superscript,
      appleIcon: CupertinoIcons.textformat_superscript,
      onTap: (editor) => editor.wrap('[sup]', '[/sup]'),
    ),
    (
      label: '下标',
      icon: Icons.subscript,
      appleIcon: CupertinoIcons.textformat_subscript,
      onTap: (editor) => editor.wrap('[sub]', '[/sub]'),
    ),
    (
      label: '字体',
      icon: Icons.font_download_outlined,
      appleIcon: CupertinoIcons.textformat_alt,
      onTap: (editor) => editor.wrapWithOption(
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
      onTap: (editor) => editor.wrapWithOption(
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
      onTap: (editor) => editor.wrap('[h]', '[/h]'),
    ),
    (
      label: '分隔线',
      icon: Icons.horizontal_rule,
      appleIcon: CupertinoIcons.minus,
      onTap: (editor) => editor.insertDivider(),
    ),
    (
      label: '浮动',
      icon: Icons.vertical_split_outlined,
      appleIcon: CupertinoIcons.square_split_2x1,
      onTap: (editor) => editor.wrapWithOption(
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
      onTap: (editor) => editor.insertForm(
        title: '列表',
        fields: [
          BbcodeField.options(const [
            AppSegment(value: 'ul', label: '无序'),
            AppSegment(value: 'ol', label: '有序'),
          ]),
          BbcodeField(
            '列表内容',
            hint: '每行一条',
            helper: '行首加空格表示下一级',
            initialValue: editor.selectedLines,
            multiline: true,
          ),
        ],
        build: (v) => buildListCode(v[1], ordered: v[0] == 'ol'),
      ),
    ),
    (
      label: '引用',
      icon: Icons.format_quote,
      appleIcon: CupertinoIcons.text_quote,
      onTap: (editor) => editor.wrap('[quote]', '[/quote]'),
    ),
    (
      label: '折叠',
      icon: Icons.unfold_less,
      appleIcon: CupertinoIcons.chevron_up_chevron_down,
      onTap: (editor) async {
        final openTag = await BbcodeFormDialog.show(
          editor.context,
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
      onTap: (editor) => editor.wrapWithOption(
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
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.insertForm(
        title: '链接',
        fields: [
          editor.urlField('链接地址'),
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
      onTap: (editor) => editor.insertForm(
        title: '图片',
        fields: [editor.urlField('图片地址', helper: '本地图片请用「附件」上传')],
        build: (v) => buildImageCode(v[0]),
      ),
    ),
    (
      label: '相册',
      icon: Icons.photo_library_outlined,
      appleIcon: CupertinoIcons.photo_on_rectangle,
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.insertForm(
        title: '视频',
        fields: [editor.urlField('视频地址', helper: '视频网站的分享地址或播放页面地址')],
        build: (v) => buildVideoCode(v[0]),
      ),
    ),
    (
      label: '@用户',
      icon: Icons.alternate_email,
      appleIcon: CupertinoIcons.at,
      onTap: (editor) => editor.wrap('[@', ']'),
    ),
    (
      label: '主题/回复',
      icon: Icons.tag,
      appleIcon: CupertinoIcons.number,
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.wrap('[randomblock]', '[/randomblock]'),
    ),
    (
      label: '嵌入网页',
      icon: Icons.web_asset,
      appleIcon: CupertinoIcons.globe,
      onTap: (editor) => editor.insertForm(
        title: '嵌入网页',
        fields: [
          editor.urlField(
            '网页地址',
            helper: '仅支持 wow.178.com、challonge.com、music.163.com，App 内显示为链接',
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
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.insertForm(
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
      onTap: (editor) => editor.insertForm(
        title: 'Diablo3 人物',
        fields: [
          editor.urlField(
            '人物页面地址',
            hint: 'http://tw.battle.net/d3/zh/profile/…/hero/…',
            helper: '仅网页版显示人物信息，App 内显示为链接',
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
    final value = readValue?.call();
    if (insert == null || value == null) return;
    action.onTap(_BbcodeEditor(context, insert, value));
  }
}
