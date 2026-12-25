import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/widget/dash.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';

/// 是否显示 [user] 的签名，规则与网页版 `js_read.js` 的 `postDisp` 一致：
/// 未激活或被锁定的账号（`yz < 0`）不显示；自己的楼层总是显示；其他人的楼层
/// 要求正文最外层文字（见 [ngaTopLevelTextLength]）多于 20 字，且发帖数多于 20。
bool shouldShowSignature(
  User user, {
  required bool isOwn,
  required int Function() contentLength,
}) {
  if ((user.uid ?? 0) <= 0 || (user.signature ?? '').trim().isEmpty) {
    return false;
  }
  if ((user.yz ?? 0) < 0) return false;
  if (isOwn) return true;
  return (user.postNum ?? 0) > 20 && contentLength() > 20;
}

/// 楼层底部的用户签名，由「显示用户签名」设置控制，不满足显示条件时不占位。
class ReplySignature extends ConsumerWidget {
  const ReplySignature({
    super.key,
    required this.reply,
    required this.user,
    this.quoteBodyByPid,
  });

  final Reply reply;
  final User user;

  /// 与正文使用同一份引用缓存，计算正文长度时可命中解析缓存。
  final Map<int, String>? quoteBodyByPid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (enabled, contentSizeMultiple, lineHeight) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.showSignature, s.contentSizeMultiple, s.lineHeight),
      ),
    );
    if (!enabled) return const SizedBox.shrink();

    final visible = shouldShowSignature(
      user,
      // 只订阅比较结果，登录状态加载完成时其他人的楼层不必重建、重新解析正文。
      isOwn: ref.watch(
        currentLoginUidProvider.select((uid) => uid.asData?.value == user.uid),
      ),
      contentLength: () => ngaTopLevelTextLength(
        NgaContentParser.parse(
          reply.content,
          authorId: reply.authorId,
          tid: reply.tid,
          pid: reply.pid,
          quoteBodyByPid: quoteBodyByPid,
        ),
      ),
    );
    if (!visible) return const SizedBox.shrink();

    final storageKey = ('nga_signature', reply.tid, reply.pid, reply.lou);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Dash(dashLength: 3),
          const SizedBox(height: 8),
          _CollapsibleSignature(
            storageKey: storageKey,
            child: NgaHtml(
              NgaContentParser.parse(
                user.signature,
                authorId: user.uid,
                tid: reply.tid,
                pid: reply.pid,
                isSignature: true,
              ),
              storageScope: storageKey,
              textStyle: TextStyle(
                fontSize: Dimen.bodySmall * contentSizeMultiple,
                height: lineHeight.size,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 高度超过 [_maxHeight] 的签名底部渐隐，可展开全文。
class _CollapsibleSignature extends StatefulWidget {
  const _CollapsibleSignature({required this.storageKey, required this.child});

  /// 网页版 `postDispSign` 的最大高度。
  static const _maxHeight = 300.0;
  static const _fadeHeight = 48.0;

  /// 只在内容超高时使用，此时遮罩高度固定为 [_maxHeight]。
  static const _fadeMask = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Colors.black, Colors.transparent],
    stops: [1 - _fadeHeight / _maxHeight, 1],
  );

  final Object storageKey;
  final Widget child;

  @override
  State<_CollapsibleSignature> createState() => _CollapsibleSignatureState();
}

class _CollapsibleSignatureState extends State<_CollapsibleSignature> {
  final _slot = PageStorageSlot<bool>();

  /// 渐隐遮罩出现或消失时保留内容的状态（折叠块、音视频等）。
  final _contentKey = GlobalKey();
  var _expanded = false;
  var _overflows = false;

  @override
  void initState() {
    super.initState();
    _expanded = _slot.init(context, widget.storageKey) == true;
  }

  @override
  void didUpdateWidget(covariant _CollapsibleSignature oldWidget) {
    super.didUpdateWidget(oldWidget);
    _slot.sync(
      context,
      widget.storageKey,
      onChanged: (saved) => _expanded = saved == true,
    );
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    _slot.write(context, _expanded);
  }

  /// 图片加载、折叠块开合都会改变内容高度，由滚动范围的变化得知是否超高。
  bool _onMetricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final overflows = notification.metrics.maxScrollExtent > 0;
    if (!_expanded && overflows != _overflows) {
      setState(() => _overflows = overflows);
    }
    // 不再上传，避免页面把它当成楼层列表的滚动。
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final faded = _overflows && !_expanded;
    // 借用不可滚动的 SingleChildScrollView 裁剪内容并测量完整高度。
    final Widget content = NotificationListener<ScrollMetricsNotification>(
      key: _contentKey,
      onNotification: _onMetricsChanged,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: _expanded
              ? double.infinity
              : _CollapsibleSignature._maxHeight,
        ),
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            child: SizedBox(width: double.infinity, child: widget.child),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (faded)
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: _CollapsibleSignature._fadeMask.createShader,
            child: content,
          )
        else
          content,
        if (_overflows || _expanded)
          TextButton(
            onPressed: _toggle,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
              textStyle: Theme.of(context).textTheme.labelMedium,
            ),
            child: Text(_expanded ? '收起签名' : '展开签名'),
          ),
      ],
    );
  }
}
