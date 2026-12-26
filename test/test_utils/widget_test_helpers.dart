import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';
import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

/// 固定返回初始状态的 [InterfaceSettingsNotifier] 测试替身，避免依赖本地偏好存储。
class FixedInterfaceSettingsNotifier extends InterfaceSettingsNotifier {
  FixedInterfaceSettingsNotifier(this._initial);

  final InterfaceSettingsState _initial;

  @override
  InterfaceSettingsState build() => _initial;
}

/// 固定返回同一用户的 [HomeDrawerHeaderNotifier] 测试替身，刷新后仍是该用户。
class FixedHomeDrawerHeaderNotifier extends HomeDrawerHeaderNotifier {
  FixedHomeDrawerHeaderNotifier(this._user);

  final UserInfo? _user;

  @override
  UserInfo? build() => _user;

  @override
  Future<void> refresh() async => state = _user;
}

/// 固定只有一个默认收藏夹（id 为 11）的 [FavouriteFolderListNotifier] 测试替身。
class FixedFavouriteFolderListNotifier extends FavouriteFolderListNotifier {
  static const _folders = [
    FavouriteFolder(id: 11, name: '默认夹', isDefault: true),
  ];

  @override
  FavouriteFolderListState build() =>
      const FavouriteFolderListState(folders: _folders);

  @override
  Future<List<FavouriteFolder>> refresh() async => _folders;
}

/// 步进推进若干帧，用于存在持续动画（如 EasyRefresh）而无法使用 `pumpAndSettle` 的页面测试。
Future<void> settleFrames(
  WidgetTester tester, {
  int frames = 15,
  Duration step = const Duration(milliseconds: 100),
}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(step);
  }
}

/// 正文图片与相册缩略图中可点开大图的部分。
final imagePreviewTargets = find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.hint == '查看大图',
);

/// 正文中可点开注释的词条。
final dictionaryTermTargets = find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.hint == '查看词条注释',
);

/// 在可滚动页面中渲染正文组件 [child]；给出 [width] 时与楼层正文一致，强制为该宽度。
Future<void> pumpContent(
  WidgetTester tester,
  Widget child, {
  ThemeData? theme,
  double? width,
}) => tester.pumpWidget(
  ProviderScope(
    child: MaterialApp(
      theme: theme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  ),
);

/// 渲染 [html]，返回最近一次打开图片预览页时的路由状态（未打开则为 null）。
Future<GoRouterState? Function()> pumpHtmlWithPreviewRoute(
  WidgetTester tester,
  String html, {
  ThemeData? theme,
  double textScale = 1,
}) async {
  GoRouterState? preview;
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) =>
            Scaffold(body: SingleChildScrollView(child: NgaHtml(html))),
      ),
      GoRoute(
        path: Routes.PHOTO_PREVIEW,
        builder: (context, state) {
          preview = state;
          return const SizedBox.shrink();
        },
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        key: UniqueKey(),
        theme: theme,
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child!,
        ),
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
  return () => preview;
}

/// 将多段 5 字节 `(type, value)` 编码为 NGA `topic_misc` Base64 字符串。
String encodeTopicMiscRecords(
  List<({int type, int value})> records, {
  bool pad = true,
}) {
  final bytes = BytesBuilder();
  for (final record in records) {
    bytes.addByte(record.type & 0xFF);
    bytes.addByte((record.value >> 24) & 0xFF);
    bytes.addByte((record.value >> 16) & 0xFF);
    bytes.addByte((record.value >> 8) & 0xFF);
    bytes.addByte(record.value & 0xFF);
  }
  final encoded = base64.encode(bytes.toBytes());
  return pad ? encoded : encoded.replaceAll('=', '');
}

/// 多段 `topic_misc` 测试夹具：先 `type=2` (stid=100)，后 `type=1` (橙金色 + 加粗)。
final multiSegmentGoldMisc = encodeTopicMiscRecords([
  (type: 2, value: 100),
  (type: 1, value: TopicSubjectColor.orange.mask | TopicMiscStyle.boldMask),
]);

/// 从 `Text.rich` 渲染的 [RichText] 中提取包含 [titleText] 的首段标题样式。
TextStyle? findRichTitleStyle(WidgetTester tester, String titleText) {
  final rich = tester.widget<RichText>(
    find.textContaining(titleText, findRichText: true).first,
  );
  // Text.rich 外层是 DefaultTextStyle 的根 span，标题 span 在 children 里
  final root = rich.text as TextSpan;
  return root.children?.first.style ?? root.style;
}

/// 清理测试中残留的 toastification 动画与定时器，避免 postTest 断言 pending timers。
Future<void> cleanUpToasts(WidgetTester tester) async {
  toastification.dismissAll(delayForAnimation: false);
  await tester.pump(const Duration(milliseconds: 700));
  toastification.managers.clear();
  await tester.pumpWidget(const SizedBox.shrink());
}

/// 构建包裹在 [PageStorage] 与 `scrollCacheExtent: 0` 的可回收 [ListView.builder]，
/// 并在 `addTearDown` 中自动释放 [ScrollController]，用于验证列表项回收后再滚回时的状态保持。
Future<ScrollController> pumpRecyclableTestList(
  WidgetTester tester, {
  required List<Widget Function(BuildContext context)> leadingItems,
  double? width,
  double height = 400,
  ThemeData? theme,
  Widget Function(Widget child)? wrapApp,
  int totalCount = 30,
}) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  final bucket = PageStorageBucket();
  Widget app = MaterialApp(
    theme: theme,
    home: Scaffold(
      body: PageStorage(
        bucket: bucket,
        child: SizedBox(
          width: width,
          height: height,
          child: ListView.builder(
            controller: controller,
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            itemCount: totalCount,
            itemBuilder: (context, index) {
              if (index < leadingItems.length) {
                return leadingItems[index](context);
              }
              return SizedBox(height: 200, child: Text('占位楼层 $index'));
            },
          ),
        ),
      ),
    ),
  );
  if (wrapApp != null) {
    app = wrapApp(app);
  }
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  return controller;
}

/// 将 [controller] 滚到底部触发顶部项彻底回收，可选执行 [whileRecycled] 断言后再滚回顶部。
/// 存在持续加载动画时可将 [settle] 设为 `false`。
Future<void> recycleTestListToBottomAndBack(
  WidgetTester tester,
  ScrollController controller, {
  bool settle = true,
  void Function()? whileRecycled,
}) async {
  Future<void> advance() => settle ? tester.pumpAndSettle() : tester.pump();
  controller.jumpTo(controller.position.maxScrollExtent);
  await advance();
  whileRecycled?.call();
  controller.jumpTo(0);
  await advance();
}
