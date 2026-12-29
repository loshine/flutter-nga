import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/apple_capsule_progress_slider.dart';
import 'package:flutter_nga/ui/widget/material_expressive_progress_slider.dart';
import 'package:flutter_nga/ui/widget/nga_audio_card.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/fake_inline_audio_backend.dart';
import '../../test_utils/widget_test_helpers.dart';

final _theme = ThemeBuilder.buildLightTheme(Colors.brown);

void main() {
  group('audio card helpers', () {
    test('formatAudioDuration handles seconds, minutes, and hours', () {
      expect(formatAudioDuration(Duration.zero), '00:00');
      expect(formatAudioDuration(const Duration(seconds: 75)), '01:15');
      expect(
        formatAudioDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });

    test('extractAudioDisplayTitle prefers filename query then path name', () {
      expect(
        extractAudioDisplayTitle(
          'https://img.nga.cn/attachments/mon_202611/17/abc.mp3?filename=%E6%88%98%E6%96%97BGM.mp3',
          isExternal: false,
        ),
        '战斗BGM.mp3',
      );
      expect(
        extractAudioDisplayTitle(
          'https://cdn.example.com/music/theme.aac',
          isExternal: true,
        ),
        'theme.aac',
      );
      expect(
        extractAudioDisplayTitle('https://cdn.example.com/', isExternal: true),
        '站外音频',
      );
      expect(extractAudioDisplayTitle('', isExternal: false), '音频');
    });
  });

  group('NgaAudioCard & NgaHtml integration', () {
    late FakeInlineAudioBackend backend;

    setUp(() {
      backend = FakeInlineAudioBackend();
    });

    testWidgets('renders nga_audio from parser even without ProviderScope', (
      tester,
    ) async {
      final html = NgaContentParser.parse(
        '[flash=audio]./mon_202611/17/bgm.mp3[/flash]',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(body: NgaHtml(html)),
        ),
      );
      await tester.pump();

      expect(find.byType(NgaAudioCard), findsOneWidget);
      expect(find.text('bgm.mp3'), findsOneWidget);
      expect(find.text('站内音频'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'plays, updates progress, switches exclusively, and survives widget unmount',
      (tester) async {
        const urlA = 'https://img.nga.cn/attachments/mon_202611/17/track_a.mp3';
        const urlB = 'https://cdn.example.com/track_b.mp3';

        final showList = ValueNotifier<bool>(true);
        addTearDown(showList.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              inlineAudioBackendFactoryProvider.overrideWithValue(
                () => backend,
              ),
            ],
            child: MaterialApp(
              theme: _theme,
              home: Scaffold(
                body: ValueListenableBuilder<bool>(
                  valueListenable: showList,
                  builder: (_, visible, _) {
                    if (!visible) return const Text('other-page');
                    return const Column(
                      children: [
                        NgaAudioCard(url: urlA),
                        NgaAudioCard(url: urlB, isExternal: true),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );

        // 点击第一张卡片播放：按钮外层 ClipRRect 从正圆形 (20) 变形为 M3 Expressive 圆角方形 (12)，
        // 且内层 InkWell 不固化旧 borderRadius，确保点击水波纹随新形状实时裁剪
        final surfaceFinder = find.byKey(
          const Key('nga_audio_material_play_button_surface'),
        );
        BorderRadiusGeometry readSurfaceRadius() =>
            tester.widget<ClipRRect>(surfaceFinder.first).borderRadius;
        expect(readSurfaceRadius(), BorderRadius.circular(20));
        final innerInkWell = tester.widget<InkWell>(
          find.descendant(
            of: surfaceFinder.first,
            matching: find.byType(InkWell),
          ),
        );
        expect(innerInkWell.borderRadius, isNull);
        expect(innerInkWell.customBorder, isNull);

        await tester.tap(find.byTooltip('播放音频').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(backend.playedUrls, [urlA]);
        expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
        expect(readSurfaceRadius(), BorderRadius.circular(12));

        // 推送时长、缓冲和进度，并验证 Material 3 Expressive 竖胶囊进度条显示缓冲轨且可点击跳转
        backend.emitProgress(
          duration: const Duration(seconds: 120),
          bufferedPosition: const Duration(seconds: 90),
          position: const Duration(seconds: 30),
        );
        await tester.pump();
        expect(find.text('00:30 / 02:00'), findsOneWidget);

        final sliderFinder = find.byKey(
          const Key('nga_audio_material_progress_slider'),
        );
        final activeSlider = tester.widget<MaterialExpressiveProgressSlider>(
          sliderFinder.first,
        );
        expect(activeSlider.showThumb, isTrue);
        expect(activeSlider.buffered, closeTo(0.75, 0.01));
        expect(activeSlider.bufferedColor, isNotNull);
        await tester.tapAt(tester.getCenter(sliderFinder.first));
        await tester.pump();
        expect(backend.seekedPositions, isNotEmpty);
        expect(backend.seekedPositions.last.inSeconds, closeTo(60, 2));

        // 模拟翻页/列表滚动回收掉音频卡片：播放不中断
        showList.value = false;
        await tester.pump();
        expect(find.byType(NgaAudioCard), findsNothing);
        expect(backend.stopCount, 0);

        // 切回页面后仍保持播放状态和最新进度
        backend.emitProgress(position: const Duration(seconds: 45));
        showList.value = true;
        await tester.pump();
        expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
        expect(find.text('00:45 / 02:00'), findsOneWidget);

        // 点击第二张卡片：互斥原子切换，原地切到第二首且不再先发冗余 stop
        await tester.tap(find.byTooltip('播放音频'));
        await tester.pump();
        expect(backend.stopCount, 0);
        expect(backend.playedUrls, [urlA, urlB]);
        expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      },
    );

    testWidgets(
      'shows error state and triggers download & external open from more menu',
      (tester) async {
        const url = 'https://cdn.example.com/protected.mp3';
        backend.playError = Exception('HTTP 403 Forbidden');
        final openedUris = <Uri>[];
        final downloaded = <({String url, String? fileName})>[];

        await tester.pumpWidget(
          ToastificationWrapper(
            child: ProviderScope(
              overrides: [
                inlineAudioBackendFactoryProvider.overrideWithValue(
                  () => backend,
                ),
              ],
              child: MaterialApp(
                theme: _theme,
                home: Scaffold(
                  body: NgaAudioCard(
                    url: url,
                    isExternal: true,
                    onDownload: (targetUrl, {fileName}) async {
                      downloaded.add((url: targetUrl, fileName: fileName));
                      return '已保存到下载目录：protected.mp3';
                    },
                    onOpenExternal: (uri) async {
                      openedUris.add(uri);
                      return true;
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byTooltip('播放音频'));
        await tester.pump();
        expect(find.text('播放被拦截，可尝试外部打开'), findsOneWidget);
        expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);

        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        expect(find.text('下载'), findsOneWidget);
        expect(find.text('使用外部浏览器打开'), findsOneWidget);

        await tester.tap(find.text('使用外部浏览器打开'));
        await tester.pumpAndSettle();
        expect(openedUris, [Uri.parse(url)]);

        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('下载'));
        await tester.pumpAndSettle();
        expect(downloaded, [(url: url, fileName: 'protected.mp3')]);
        await cleanUpToasts(tester);
      },
    );

    testWidgets('renders Apple (iOS) style controls and supports play/seek', (
      tester,
    ) async {
      const url = 'https://img.nga.cn/attachments/mon_202612/18/ios_bgm.mp3';

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inlineAudioBackendFactoryProvider.overrideWithValue(() => backend),
          ],
          child: MaterialApp(
            theme: _theme,
            home: const AppDesignStyleScope(
              style: AppDesignStyle.apple,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: Scaffold(body: NgaAudioCard(url: url)),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('nga_audio_apple_surface')), findsOneWidget);
      expect(
        find.byKey(const Key('nga_audio_apple_control_row')),
        findsOneWidget,
      );
      expect(find.byIcon(CupertinoIcons.play_fill), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.ellipsis), findsOneWidget);

      await tester.tap(find.byTooltip('播放音频'));
      await tester.pump();
      expect(find.byIcon(CupertinoIcons.pause_fill), findsOneWidget);

      backend.emitProgress(
        duration: const Duration(seconds: 100),
        bufferedPosition: const Duration(seconds: 60),
        position: const Duration(seconds: 25),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('00:25'), findsOneWidget);
      expect(find.text('01:40'), findsOneWidget);
      final appleSlider = tester.widget<AppleCapsuleProgressSlider>(
        find.byKey(const Key('nga_audio_apple_progress_slider')),
      );
      expect(appleSlider.buffered, closeTo(0.60, 0.01));
      expect(appleSlider.bufferedColor, isNotNull);
    });

    testWidgets('renders loading state in Apple style while audio prepares', (
      tester,
    ) async {
      const url = 'https://img.nga.cn/attachments/mon_202612/18/loading.mp3';
      final completer = Completer<void>();
      backend.onPlayUrl = (_) => completer.future;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inlineAudioBackendFactoryProvider.overrideWithValue(() => backend),
          ],
          child: MaterialApp(
            theme: _theme,
            home: const AppDesignStyleScope(
              style: AppDesignStyle.apple,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: Scaffold(body: NgaAudioCard(url: url)),
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('播放音频'));
      await tester.pump();

      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.text('加载中…'), findsOneWidget);

      completer.complete();
      await tester.pump();
      expect(find.byIcon(CupertinoIcons.pause_fill), findsOneWidget);
    });

    testWidgets(
      'offers direct external-open action on unsupported desktop platforms',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        const url = 'https://img.nga.cn/attachments/mon_202612/18/desktop.mp3';
        final openedUris = <Uri>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              inlineAudioBackendFactoryProvider.overrideWithValue(
                () => backend,
              ),
            ],
            child: MaterialApp(
              theme: _theme,
              home: Scaffold(
                body: NgaAudioCard(
                  url: url,
                  onOpenExternal: (uri) async {
                    openedUris.add(uri);
                    return true;
                  },
                ),
              ),
            ),
          ),
        );

        expect(find.byTooltip('外部打开音频'), findsOneWidget);
        expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
        expect(
          find.byKey(const Key('nga_audio_material_progress_slider')),
          findsNothing,
        );

        await tester.tap(find.byTooltip('外部打开音频'));
        await tester.pump();
        expect(openedUris, [Uri.parse(url)]);
        expect(backend.playedUrls, isEmpty);
      },
    );
  });
}
