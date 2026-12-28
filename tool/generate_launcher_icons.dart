import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart';

/// 启动图标唯一源文件：108×108 viewBox，对应 Android 自适应图标前景层。
const _svgPath = 'images/launcher/icon_foreground.svg';

/// 图标背景色，需与 `android/app/src/main/res/values/colors.xml` 的
/// `ic_launcher_background`、`flutter_native_splash.yaml` 的
/// `icon_background_color` 保持一致。
final _background = ColorRgba8(0xF5, 0xE8, 0xCB, 0xFF);

/// 暗色启动页图标背景色，需与 `flutter_native_splash.yaml` 的
/// `icon_background_color_dark` 保持一致。
final _darkSplashBackground = ColorRgba8(0x2B, 0x22, 0x1E, 0xFF);

/// 暗色启动页图标前景着色（暖奶油色，保证在暗底上的对比度）。
final _darkSplashForeground = ColorRgba8(0xF5, 0xE8, 0xCB, 0xFF);

/// README 图标在深色主题下的颜色，与 [_darkSplashForeground] 相同。
const _logoDarkFill = '#F5E8CB';

/// Regenerates launcher icons, README logos and the shared splash asset from
/// [_svgPath].
///
/// 需在 macOS 上运行（借助 `tool/render_svg.swift` 用 AppKit 光栅化 SVG）：
/// `mise exec -- dart run tool/generate_launcher_icons.dart`，
/// 然后执行 `mise exec -- dart run flutter_native_splash:create` 刷新原生启动屏，
/// 并按 `tool/generate_feature_graphic.dart` 开头的说明重新生成 Google Play 置顶大图。
///
/// 仅需从现有 `images/launcher/icon_1024.png` 重新生成桌面端图标（macOS / Windows）时，
/// 可附加 `--desktop-only`（无 GUI 上下文或非 macOS 环境均可执行）。
Future<void> main(List<String> args) async {
  const size = 1024;
  if (args.contains('--desktop-only')) {
    final full = _decode('images/launcher/icon_1024.png');
    _writeDesktopIcons(full);
    stdout.writeln(
      'Desktop icons regenerated from images/launcher/icon_1024.png.',
    );
    return;
  }

  final svg = File(_svgPath).readAsStringSync();

  final paths = _parseSvgPaths(svg);
  _writeVectorDrawables(paths);
  _writeReadmeLogos(paths);

  final foreground = await _rasterize(_svgPath, size);
  final full = Image(width: size, height: size, numChannels: 4);
  fill(full, color: _background);
  compositeImage(full, foreground);
  final round = _circularMask(full);

  final darkSplash = Image(width: size, height: size, numChannels: 4);
  fill(darkSplash, color: _darkSplashBackground);
  compositeImage(
    darkSplash,
    _tintForeground(foreground, _darkSplashForeground),
  );

  _writePng('images/launcher/icon_1024.png', full);
  _writePng('images/launcher/splash_icon_1024.png', full);
  _writePng('images/launcher/splash_icon_dark_1024.png', darkSplash);
  // Google Play 商品详情的应用图标。
  _writePng('images/store/icon_512.png', _resize(full, 512));

  // Legacy launcher icons (< API 26). API 26+ uses the adaptive icon whose
  // foreground / monochrome layers are the generated vector drawables.
  const densities = <String, int>{
    'mdpi': 48,
    'hdpi': 72,
    'xhdpi': 96,
    'xxhdpi': 144,
    'xxxhdpi': 192,
  };
  for (final MapEntry(key: density, value: px) in densities.entries) {
    final dir = 'android/app/src/main/res/mipmap-$density';
    _writePng('$dir/ic_launcher.png', _resize(full, px));
    _writePng('$dir/ic_launcher_round.png', _resize(round, px));
  }

  // iOS 18+ 单尺寸通用 AppIcon（1024×1024），提供 Default / Dark / Tinted 三套外观变体；
  // Xcode / actool 会在构建时自动按需生成 iOS 15+ 所需的全部尺寸。
  const iosIconDir = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
  _writePng('$iosIconDir/Icon-App-1024x1024@1x.png', _toOpaqueRgb(full));
  _writePng(
    '$iosIconDir/Icon-App-1024x1024-Dark@1x.png',
    _iosDarkIcon(foreground),
  );
  _writePng(
    '$iosIconDir/Icon-App-1024x1024-Tinted@1x.png',
    _iosTintedIcon(foreground),
  );

  const webIcons = <String, int>{
    'web/favicon.png': 16,
    'web/icons/Icon-192.png': 192,
    'web/icons/Icon-512.png': 512,
    'web/icons/Icon-maskable-192.png': 192,
    'web/icons/Icon-maskable-512.png': 512,
  };
  for (final MapEntry(key: path, value: px) in webIcons.entries) {
    _writePng(path, _resize(full, px));
  }

  _writeDesktopIcons(full);

  stdout.writeln('Launcher icons regenerated from $_svgPath.');
}

void _writeDesktopIcons(Image full) {
  // macOS AppIcon：遵循 Apple HIG 网格，在 1024×1024 画布内居中放置 824×824 超椭圆图标并带柔和投影。
  final macIcon = _macOsIcon(full);
  const macIcons = <String, int>{
    'app_icon_16.png': 16,
    'app_icon_32.png': 32,
    'app_icon_64.png': 64,
    'app_icon_128.png': 128,
    'app_icon_256.png': 256,
    'app_icon_512.png': 512,
    'app_icon_1024.png': 1024,
  };
  for (final MapEntry(key: name, value: px) in macIcons.entries) {
    _writePng(
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/$name',
      _resize(macIcon, px),
    );
  }

  // Windows 多分辨率 ICO（16–256px），轻微圆角更贴合任务栏与标题栏外观。
  final winBase = _squircleMask(full, exponent: 5.0);
  const winSizes = [16, 24, 32, 48, 64, 128, 256];
  final winImages = [for (final px in winSizes) _resize(winBase, px)];
  File('windows/runner/resources/app_icon.ico')
      .writeAsBytesSync(IcoEncoder().encodeImages(winImages));
}

typedef _SvgPath = ({String fill, String d});

List<_SvgPath> _parseSvgPaths(String svg) {
  final attr = RegExp(r'(\w+)="([^"]*)"');
  final paths = [
    for (final tag in RegExp(r'<path\b([^>]*)/>').allMatches(svg))
      {
        for (final a in attr.allMatches(tag.group(1)!))
          a.group(1)!: a.group(2)!,
      },
  ];
  if (paths.isEmpty || paths.any((p) => p['fill'] == null || p['d'] == null)) {
    stderr.writeln('$_svgPath must only contain <path fill="..." d="..."/>');
    exit(1);
  }
  return [for (final p in paths) (fill: p['fill']!, d: p['d']!)];
}

void _writeVectorDrawables(List<_SvgPath> paths) {
  const dir = 'android/app/src/main/res/drawable';
  File('$dir/ic_launcher_foreground.xml')
      .writeAsStringSync(_vectorDrawable(paths, (p) => p.fill));
  // Monochrome layer only uses alpha; the launcher tints it.
  File('$dir/ic_launcher_monochrome.xml')
      .writeAsStringSync(_vectorDrawable(paths, (_) => '#FFFFFFFF'));
  // 状态栏图标同样只使用 alpha，裁掉安全区留白，否则显示得很小。
  File(
    '$dir/ic_notification.xml',
  ).writeAsStringSync(_vectorDrawable(paths, (_) => '#FFFFFFFF', icon: true));
}

String _vectorDrawable(
  List<_SvgPath> paths,
  String Function(_SvgPath) fill, {
  bool icon = false,
}) {
  final body = paths
      .map(
        (p) =>
            '    <path\n'
            '        android:fillColor="${fill(p)}"\n'
            '        android:pathData="${p.d}" />\n',
      )
      .join();
  final size = icon ? 24 : 108;
  final viewport = icon ? 60 : 108;
  return '<?xml version="1.0" encoding="utf-8"?>\n'
      '<!-- Generated by tool/generate_launcher_icons.dart from $_svgPath. Do not edit. -->\n'
      '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
      '    android:width="${size}dp"\n'
      '    android:height="${size}dp"\n'
      '    android:viewportWidth="$viewport"\n'
      '    android:viewportHeight="$viewport">\n'
      '${icon ? '    <group android:translateX="-24" android:translateY="-24.4">\n$body    </group>\n' : body}'
      '</vector>\n';
}

/// README 用的透明背景图标：裁掉安全区留白；深色版换成浅色，避免在 GitHub 深色
/// 主题下看不清。
void _writeReadmeLogos(List<_SvgPath> paths) {
  File('images/launcher/logo.svg').writeAsStringSync(_logoSvg(paths, null));
  File('images/launcher/logo_dark.svg')
      .writeAsStringSync(_logoSvg(paths, _logoDarkFill));
}

String _logoSvg(List<_SvgPath> paths, String? color) {
  final body = paths
      .map((p) => '  <path fill="${color ?? p.fill}" d="${p.d}"/>\n')
      .join();
  return '<!-- Generated by tool/generate_launcher_icons.dart from $_svgPath. Do not edit. -->\n'
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="26 26.4 56 56">\n'
      '$body'
      '</svg>\n';
}

Future<Image> _rasterize(String svgPath, int size) async {
  if (!Platform.isMacOS) {
    stderr.writeln('SVG rasterization requires macOS (AppKit).');
    exit(1);
  }
  final tmp = await Directory.systemTemp.createTemp('launcher_icon');
  try {
    final png = '${tmp.path}/foreground.png';
    final result = await Process.run('swift', [
      'tool/render_svg.swift',
      svgPath,
      png,
      '$size',
    ]);
    if (result.exitCode != 0) {
      stderr.write(result.stderr);
      exit(1);
    }
    return _decode(png);
  } finally {
    await tmp.delete(recursive: true);
  }
}

Image _resize(Image src, int px) => copyResize(
  src,
  width: px,
  height: px,
  interpolation: Interpolation.average,
);

Image _decode(String path) {
  final image = decodeImage(File(path).readAsBytesSync());
  if (image == null) {
    stderr.writeln('Failed to decode $path');
    exit(1);
  }
  return image;
}

void _writePng(String path, Image image) {
  File(path).writeAsBytesSync(encodePng(image));
}

Image _tintForeground(Image src, ColorRgba8 color) {
  final out = Image.from(src);
  for (final p in out) {
    if (p.a > 0) {
      p.r = color.r;
      p.g = color.g;
      p.b = color.b;
    }
  }
  return out;
}

/// 将不透明 RGBA 图像转为无 Alpha 通道的 RGB 图像（符合 iOS AppIcon 规范）。
Image _toOpaqueRgb(Image src) {
  final out = Image(width: src.width, height: src.height, numChannels: 3);
  for (final p in src) {
    out.setPixelRgb(p.x, p.y, p.r, p.g, p.b);
  }
  return out;
}

/// 生成 iOS 深色外观（luminosity: dark）图标：柔和暖炭深底渐变 + 暖奶油色爪印前景。
Image _iosDarkIcon(Image foreground) {
  final canvas = _verticalGradient(
    foreground.width,
    foreground.height,
    top: ColorRgba8(0x34, 0x29, 0x24, 0xFF),
    bottom: ColorRgba8(0x1C, 0x16, 0x13, 0xFF),
  );
  compositeImage(canvas, _tintForeground(foreground, _darkSplashForeground));
  return _toOpaqueRgb(canvas);
}

/// 生成 iOS 着色外观（luminosity: tinted）图标：纯灰度暗底渐变 + 高对比白色前景，供系统统一着色。
Image _iosTintedIcon(Image foreground) {
  final canvas = _verticalGradient(
    foreground.width,
    foreground.height,
    top: ColorRgba8(0x1A, 0x1A, 0x1A, 0xFF),
    bottom: ColorRgba8(0x00, 0x00, 0x00, 0xFF),
  );
  compositeImage(
    canvas,
    _tintForeground(foreground, ColorRgba8(0xFF, 0xFF, 0xFF, 0xFF)),
  );
  return _toOpaqueRgb(canvas);
}

Image _verticalGradient(
  int width,
  int height, {
  required ColorRgba8 top,
  required ColorRgba8 bottom,
}) {
  final out = Image(width: width, height: height, numChannels: 4);
  final denom = math.max(1, height - 1);
  for (var y = 0; y < height; y++) {
    final t = y / denom;
    final r = (top.r + (bottom.r - top.r) * t).round();
    final g = (top.g + (bottom.g - top.g) * t).round();
    final b = (top.b + (bottom.b - top.b) * t).round();
    for (var x = 0; x < width; x++) {
      out.setPixelRgba(x, y, r, g, b, 255);
    }
  }
  return out;
}

Image _circularMask(Image src) {
  final out = Image.from(src);
  final cx = (out.width - 1) / 2.0;
  final cy = (out.height - 1) / 2.0;
  final radius = math.min(cx, cy);
  final radiusSq = radius * radius;
  for (final p in out) {
    final dx = p.x - cx;
    final dy = p.y - cy;
    if (dx * dx + dy * dy > radiusSq) {
      p.a = 0;
    }
  }
  return out;
}

/// 生成 macOS HIG 风格应用图标：1024×1024 透明画布 + 居中 824×824 超椭圆主体 + 柔和底投影。
Image _macOsIcon(Image full) {
  const canvasSize = 1024;
  const tileSize = 824;
  const inset = (canvasSize - tileSize) ~/ 2;

  final tile = _squircleMask(_resize(full, tileSize), exponent: 5.0);

  // 先生成柔和底投影层
  final shadow = Image(width: canvasSize, height: canvasSize, numChannels: 4);
  for (final p in tile) {
    if (p.a > 0) {
      final sx = p.x + inset;
      final sy = p.y + inset + 12;
      if (sx >= 0 && sx < canvasSize && sy >= 0 && sy < canvasSize) {
        final alpha = ((p.a / 255.0) * 62).round().clamp(0, 255);
        shadow.setPixelRgba(sx, sy, 0, 0, 0, alpha);
      }
    }
  }
  final blurredShadow = gaussianBlur(shadow, radius: 14);

  final canvas = Image(width: canvasSize, height: canvasSize, numChannels: 4);
  compositeImage(canvas, blurredShadow);
  compositeImage(canvas, tile, dstX: inset, dstY: inset);
  return canvas;
}

/// 使用连续超椭圆（Apple Squircle 近似）裁切并做边缘抗锯齿。
Image _squircleMask(Image src, {double exponent = 5.0}) {
  final out = Image.from(src);
  final halfW = (out.width - 1) / 2.0;
  final halfH = (out.height - 1) / 2.0;
  final invHalfW = 1.0 / halfW;
  final invHalfH = 1.0 / halfH;
  // 约 1.5px 抗锯齿过渡带
  final feather = 1.5 / math.min(halfW, halfH);

  for (final p in out) {
    final nx = (p.x - halfW).abs() * invHalfW;
    final ny = (p.y - halfH).abs() * invHalfH;
    final dist = math
        .pow(math.pow(nx, exponent) + math.pow(ny, exponent), 1.0 / exponent)
        .toDouble();
    if (dist >= 1.0) {
      p.a = 0;
    } else if (dist > 1.0 - feather) {
      final coverage = ((1.0 - dist) / feather).clamp(0.0, 1.0);
      p.a = (p.a * coverage).round();
    }
  }
  return out;
}
