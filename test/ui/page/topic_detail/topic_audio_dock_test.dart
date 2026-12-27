import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_detail_page.dart';
import 'package:flutter_nga/ui/widget/inline_audio_dock.dart';
import 'package:flutter_nga/ui/widget/nga_audio_card.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

class _FakeBackend implements InlineAudioBackend {
  final position = StreamController<Duration>.broadcast(sync: true);
  final duration = StreamController<Duration>.broadcast(sync: true);
  final complete = StreamController<void>.broadcast(sync: true);
  Object? playError;

  @override
  Stream<Duration> get onPositionChanged => position.stream;
  @override
  Stream<Duration> get onDurationChanged => duration.stream;
  @override
  Stream<void> get onPlayerComplete => complete.stream;
  @override
  Stream<InlineAudioBackendState> get onStateChanged => const Stream.empty();
  @override
  Future<void> playUrl(String url) async {
    if (playError != null) throw playError!;
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class _FixedPageNotifier extends TopicSinglePageNotifier {
  _FixedPageNotifier(super.key);

  @override
  TopicSinglePageState build() => TopicSinglePageState(
    maxPage: 2,
    maxFloor: 39,
    topic: const Topic(tid: 2, subject: '音频帖'),
    replyList: [
      for (var i = 0; i < 20; i++)
        _reply((key.page - 1) * 20 + i, audio: key.page == 1 && i == 1),
    ],
  );

  @override
  Future<TopicSinglePageState> refresh() async => state;
}

class _FixedReplyNotifier extends TopicReplyNotifier {
  _FixedReplyNotifier(super.pid);

  @override
  TopicReplyState build() => _state;

  @override
  Future<TopicReplyState> load() async => _state;

  static final _state = TopicReplyState(
    hasLoaded: true,
    topic: const Topic(tid: 2, subject: '音频帖'),
    replyList: [_reply(1, audio: true, trailingLines: 60)],
  );
}

Reply _reply(int lou, {bool audio = false, int trailingLines = 6}) =>
    Reply.fromJson({
      'tid': 2,
      'pid': 100 + lou,
      'lou': lou,
      'content': [
        if (audio) '[flash=audio]./mon_202611/17/bgm.mp3[/flash]',
        for (var i = 0; i < trailingLines; i++) '$lou 楼第 $i 行',
      ].join('<br/>'),
      'postdate': '12:00',
    });

void main() {
  late _FakeBackend backend;
  late ProviderContainer container;

  Future<void> pumpTopic(
    WidgetTester tester, {
    AppDesignStyle style = AppDesignStyle.material,
    TargetPlatform platform = TargetPlatform.android,
    Size size = const Size(400, 800),
    bool onlyPost = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    backend = _FakeBackend();
    container = ProviderContainer(
      overrides: [
        inlineAudioBackendFactoryProvider.overrideWithValue(() => backend),
        topicSinglePageProvider.overrideWith2(_FixedPageNotifier.new),
        topicReplyProvider.overrideWith2(_FixedReplyNotifier.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: style == AppDesignStyle.apple,
            ).copyWith(platform: platform),
            home: TopicDetailPage(
              2,
              10,
              initialPid: onlyPost ? 101 : null,
              onlyPost: onlyPost,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final card = find.byType(NgaAudioCard);
  final dock = find.byType(NgaAudioDockBar);
  final toggle = find.byTooltip('音频控制');

  Future<void> play(WidgetTester tester) async {
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: card, matching: find.byTooltip('播放音频')),
    );
    await tester.pump();
    backend.duration.add(const Duration(minutes: 2));
    await tester.pumpAndSettle();
  }

  Future<void> scroll(WidgetTester tester, double dy) async {
    await tester.drag(find.byType(InlineAudioDockScope), Offset(0, dy));
    await tester.pumpAndSettle();
  }

  InlineAudioPlaybackStatus status() =>
      container.read(inlineAudioPlayerProvider).status;

  for (final style in AppDesignStyle.values) {
    group(style.name, () {
      final platform = style == AppDesignStyle.apple
          ? TargetPlatform.iOS
          : TargetPlatform.android;

      testWidgets('播放中的卡片移出屏幕后换成控制条，移回后恢复', (tester) async {
        await pumpTopic(tester, style: style, platform: platform);
        await play(tester);
        expect(dock, findsNothing);
        expect(toggle, findsNothing);
        final viewport = tester.getSize(find.byType(TabBarView));

        await scroll(tester, -700);
        expect(dock, findsOneWidget);
        expect(find.byTooltip('回复'), findsNothing);
        expect(tester.getSize(find.byType(TabBarView)), viewport);
        expect(tester.takeException(), isNull);

        await scroll(tester, 700);
        expect(dock, findsNothing);
        expect(find.byTooltip('回复'), findsOneWidget);
        expect(status(), InlineAudioPlaybackStatus.playing);
      });

      testWidgets('手动切回后本次播放不再自动展开，可用音频按钮再次展开', (tester) async {
        await pumpTopic(tester, style: style, platform: platform);
        await play(tester);
        await scroll(tester, -700);

        await tester.tap(find.byTooltip('切换回操作栏'));
        await tester.pumpAndSettle();
        expect(dock, findsNothing);
        expect(toggle, findsOneWidget);

        await scroll(tester, 700);
        expect(toggle, findsNothing);
        await scroll(tester, -700);
        expect(dock, findsNothing);

        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(dock, findsOneWidget);
      });

      testWidgets('单条回复页沿用同一规则，点标题滚回卡片', (tester) async {
        await pumpTopic(
          tester,
          style: style,
          platform: platform,
          onlyPost: true,
        );
        await play(tester);
        await scroll(tester, -600);
        expect(dock, findsOneWidget);
        expect(find.text('进入主题'), findsNothing);

        await tester.tap(find.byTooltip('切换回操作栏'));
        await tester.pumpAndSettle();
        expect(find.text('进入主题'), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('nga_audio_dock_title')));
        await tester.pumpAndSettle();
        expect(dock, findsNothing);
        expect(card.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('已暂停的音频移出屏幕只显示音频按钮', (tester) async {
    await pumpTopic(tester);
    await play(tester);
    await tester.tap(find.byTooltip('暂停音频'));
    await tester.pumpAndSettle();
    await scroll(tester, -700);
    expect(dock, findsNothing);
    expect(toggle, findsOneWidget);
  });

  testWidgets('在控制条里暂停后保持展开，播放结束后恢复操作栏', (tester) async {
    await pumpTopic(tester);
    await play(tester);
    await scroll(tester, -700);
    await tester.tap(find.byTooltip('暂停音频'));
    await tester.pumpAndSettle();
    expect(status(), InlineAudioPlaybackStatus.paused);
    expect(dock, findsOneWidget);

    await tester.tap(find.byTooltip('继续播放'));
    await tester.pumpAndSettle();
    backend.complete.add(null);
    await tester.pumpAndSettle();
    expect(dock, findsNothing);
    expect(toggle, findsNothing);
  });

  testWidgets('翻页后仍可控制，点标题跳回原页楼层', (tester) async {
    await pumpTopic(tester);
    await play(tester);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(dock, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('nga_audio_dock_title')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(card.hitTestable(), findsOneWidget);
    expect(dock, findsNothing);
  });

  testWidgets('播放失败时操作栏不保留音频按钮', (tester) async {
    await pumpTopic(tester);
    backend.playError = Exception('403');
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('播放音频'));
    await tester.pumpAndSettle();
    expect(status(), InlineAudioPlaybackStatus.error);
    await scroll(tester, -700);
    expect(dock, findsNothing);
    expect(toggle, findsNothing);
  });

  testWidgets('360 宽的屏幕上音频按钮和回复按钮都能点到', (tester) async {
    await pumpTopic(tester, size: const Size(360, 720));
    await play(tester);
    await scroll(tester, -700);
    await tester.tap(find.byTooltip('切换回操作栏'));
    await tester.pumpAndSettle();
    expect(toggle.hitTestable(), findsOneWidget);
    final pill = tester.getRect(
      find.byKey(const ValueKey('topic_material_floating_toolbar')),
    );
    final reply = tester.getRect(find.byTooltip('回复'));
    expect(reply.right, lessThanOrEqualTo(pill.right));
  });

  testWidgets('macOS 从底部展开控制条，关闭即停止播放', (tester) async {
    await pumpTopic(
      tester,
      style: AppDesignStyle.apple,
      platform: TargetPlatform.macOS,
      size: const Size(900, 700),
    );
    await play(tester);
    expect(dock, findsNothing);
    await scroll(tester, -1200);
    expect(dock, findsOneWidget);
    expect(find.byTooltip('回复'), findsOneWidget);
    expect(find.byTooltip('切换回操作栏'), findsNothing);

    await tester.tap(find.byTooltip('停止播放'));
    await tester.pumpAndSettle();
    expect(status(), InlineAudioPlaybackStatus.idle);
    expect(dock, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
