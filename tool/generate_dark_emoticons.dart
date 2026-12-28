import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:flutter_nga/data/repository/expression_repository.dart';

/// 低眩光柔和暖灰贴纸底色（#C6C2BC），在 M3 深色与 Apple 深色/OLED 界面下
/// 均能保证纯黑线稿高对比度且不刺眼。
const _fillR = 0xC6;
const _fillG = 0xC2;
const _fillB = 0xBC;
const _alphaThreshold = 30;
const _pad = 2;
const _closeRadius = 1;
const _maxConcurrency = 8;

/// 为深色模式下的透明底纯黑线稿表情（AC 娘、新 AC 娘、外域三人组）离线生成
/// 带贴纸轮廓浅底的 PNG 资源到 `images/emoticons_dark/`。
///
/// 用法：
/// `mise exec -- dart run tool/generate_dark_emoticons.dart`
/// 已有本地原图缓存目录时可传 `--input-dir <目录>` 跳过重复下载。
Future<void> main(List<String> args) async {
  String? inputDir;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--input-dir' && i + 1 < args.length) {
      inputDir = args[++i];
    }
  }

  final outDir = Directory(emoticonDarkAssetBase);
  outDir.createSync(recursive: true);

  final targets = [
    for (final group in EmoticonDataRepository().getEmoticonGroups())
      for (final emoticon in group.expressionList)
        if (emoticon.darkAsset != null) emoticon,
  ];

  final httpClient = HttpClient()
    ..userAgent = 'Mozilla/5.0'
    ..maxConnectionsPerHost = _maxConcurrency
    ..connectionTimeout = const Duration(seconds: 15);
  var totalBytes = 0;
  var nextIndex = 0;

  Future<void> worker() async {
    while (true) {
      final index = nextIndex++;
      if (index >= targets.length) return;
      final emoticon = targets[index];
      final outPath = emoticon.darkAsset!;
      final fileName = outPath.split('/').last;
      final sourceBytes = await _loadSourceBytes(
        emoticon.url,
        fileName: fileName,
        inputDir: inputDir,
        httpClient: httpClient,
      );

      final decoded = img.decodePng(sourceBytes);
      if (decoded == null) {
        throw StateError('无法解码表情原图: $fileName');
      }

      final darkSticker = _buildDarkSticker(decoded);
      final encoded = img.encodePng(
        darkSticker,
        filter: img.PngFilter.paeth,
        level: 9,
      );
      await File(outPath).writeAsBytes(encoded);
      totalBytes += encoded.length;
    }
  }

  try {
    final workerCount = math.min(_maxConcurrency, targets.length);
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
  } finally {
    httpClient.close(force: true);
  }

  stdout.writeln(
    'Generated ${targets.length} dark emoticon assets in '
    '$emoticonDarkAssetBase (${(totalBytes / 1024).toStringAsFixed(1)} KB).',
  );
}

Future<Uint8List> _loadSourceBytes(
  String url, {
  required String fileName,
  required String? inputDir,
  required HttpClient httpClient,
}) async {
  if (inputDir != null) {
    final cached = File('$inputDir/$fileName');
    if (cached.existsSync()) {
      return cached.readAsBytes();
    }
  }

  final request = await httpClient.getUrl(Uri.parse(url));
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException(
      '下载表情失败 (${response.statusCode}): $url',
      uri: Uri.parse(url),
    );
  }
  final chunks = BytesBuilder(copy: false);
  await for (final chunk in response) {
    chunks.add(chunk);
  }
  return chunks.takeBytes();
}

/// 生成贴纸轮廓浅底：
/// 1. 四周留 `_pad` 透明边距并对 Alpha 膨胀 `_closeRadius` 闭合 1px 细缝；
/// 2. 从画布四边做 4 邻域 BFS 泛洪区分外部透明区与人物闭合轮廓内部；
/// 3. 对轮廓掩码做一次可分离 `[1, 2, 1] / 4` 柔化抗锯齿；
/// 4. 以预乘 `srcOver` 将原始前景叠绘在浅色底衬之上（保留 `dt28` 脸红等彩色细节）。
img.Image _buildDarkSticker(img.Image source) {
  final width = source.width;
  final height = source.height;
  final outW = width + _pad * 2;
  final outH = height + _pad * 2;
  final total = outW * outH;

  final srcRgba = source.convert(format: img.Format.uint8, numChannels: 4);
  final srcBytes = srcRgba.toUint8List();

  // 标记膨胀后的轮廓屏障。
  final blocked = Uint8List(total);
  for (var sy = 0; sy < height; sy++) {
    final srcRow = sy * width;
    final py = sy + _pad;
    for (var sx = 0; sx < width; sx++) {
      if (srcBytes[(srcRow + sx) * 4 + 3] <= _alphaThreshold) continue;
      final px = sx + _pad;
      for (var dy = -_closeRadius; dy <= _closeRadius; dy++) {
        final row = (py + dy) * outW;
        for (var dx = -_closeRadius; dx <= _closeRadius; dx++) {
          blocked[row + px + dx] = 1;
        }
      }
    }
  }

  // 从四边 BFS 泛洪标记外部透明区。
  final outside = Uint8List(total);
  final queue = Int32List(total);
  var head = 0;
  var tail = 0;

  void enqueue(int idx) {
    if (outside[idx] == 0 && blocked[idx] == 0) {
      outside[idx] = 1;
      queue[tail++] = idx;
    }
  }

  for (var x = 0; x < outW; x++) {
    enqueue(x);
    enqueue((outH - 1) * outW + x);
  }
  for (var y = 1; y < outH - 1; y++) {
    enqueue(y * outW);
    enqueue(y * outW + outW - 1);
  }

  while (head < tail) {
    final idx = queue[head++];
    final y = idx ~/ outW;
    final x = idx - y * outW;
    if (x > 0) enqueue(idx - 1);
    if (x + 1 < outW) enqueue(idx + 1);
    if (y > 0) enqueue(idx - outW);
    if (y + 1 < outH) enqueue(idx + outW);
  }

  // 轮廓掩码 + 可分离 [1, 2, 1] / 4 柔化。
  int maskAt(int i) => outside[i] == 0 ? 255 : 0;

  final tmp = Uint8List(total);
  for (var y = 0; y < outH; y++) {
    final row = y * outW;
    for (var x = 0; x < outW; x++) {
      final i = row + x;
      final left = x > 0 ? maskAt(i - 1) : 0;
      final right = x + 1 < outW ? maskAt(i + 1) : 0;
      tmp[i] = (left + (maskAt(i) << 1) + right + 2) >> 2;
    }
  }

  final blurred = Uint8List(total);
  for (var y = 0; y < outH; y++) {
    final row = y * outW;
    for (var x = 0; x < outW; x++) {
      final i = row + x;
      final up = y > 0 ? tmp[i - outW] : 0;
      final down = y + 1 < outH ? tmp[i + outW] : 0;
      blurred[i] = (up + (tmp[i] << 1) + down + 2) >> 2;
    }
  }

  // srcOver 合成并转回非预乘 RGBA 写入 PNG。
  final out = img.Image(width: outW, height: outH, numChannels: 4);
  for (var y = 0; y < outH; y++) {
    final sy = y - _pad;
    final inSrcY = sy >= 0 && sy < height;
    final srcRow = sy * width;
    final outRow = y * outW;

    for (var x = 0; x < outW; x++) {
      final bgA = blurred[outRow + x];
      final sx = x - _pad;

      var fgR = 0;
      var fgG = 0;
      var fgB = 0;
      var fgA = 0;
      if (inSrcY && sx >= 0 && sx < width) {
        final offset = (srcRow + sx) * 4;
        fgR = srcBytes[offset];
        fgG = srcBytes[offset + 1];
        fgB = srcBytes[offset + 2];
        fgA = srcBytes[offset + 3];
      }

      if (fgA == 0 && bgA == 0) continue;

      if (fgA == 255) {
        out.setPixelRgba(x, y, fgR, fgG, fgB, 255);
        continue;
      }

      final invFgA = 255 - fgA;
      final outA = math.min(255, fgA + ((bgA * invFgA + 127) ~/ 255));
      final halfA = outA ~/ 2;

      int blendChannel(int fg, int bg) {
        final fgP = (fg * fgA + 127) ~/ 255;
        final bgP = (bg * bgA + 127) ~/ 255;
        final outP = math.min(outA, fgP + ((bgP * invFgA + 127) ~/ 255));
        return math.min(255, (outP * 255 + halfA) ~/ outA);
      }

      out.setPixelRgba(
        x,
        y,
        blendChannel(fgR, _fillR),
        blendChannel(fgG, _fillG),
        blendChannel(fgB, _fillB),
        outA,
      );
    }
  }

  return out;
}
