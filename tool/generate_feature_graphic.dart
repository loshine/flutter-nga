import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// 生成 Google Play 置顶大图 [_outputPath]（1024×500，不带透明通道）。
///
/// 需要 Flutter 的绘图引擎，所以通过 `flutter test` 运行，三个字体文件用
/// `--dart-define` 传入：
///
/// ```bash
/// mise exec -- flutter test tool/generate_feature_graphic.dart \
///   --dart-define=TITLE_FONT=<Fredoka> \
///   --dart-define=SLOGAN_FONT=<思源黑体 Bold> \
///   --dart-define=SUBTITLE_FONT=<思源黑体 Medium>
/// ```
///
/// 字体都是 OFL 授权，不入库：
/// - Fredoka 可变字体：https://github.com/google/fonts/tree/main/ofl/fredoka
/// - 思源黑体 SC：https://github.com/adobe-fonts/source-han-sans
///
/// 爪印取自 [_iconPath]，改图标后要重新生成。
void main() {
  test('生成置顶大图', () async {
    await _loadFont('title', const String.fromEnvironment('TITLE_FONT'));
    await _loadFont('slogan', const String.fromEnvironment('SLOGAN_FONT'));
    await _loadFont('subtitle', const String.fromEnvironment('SUBTITLE_FONT'));

    final image = await _draw();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final png = img.encodePng(
      img.copyResize(
        img.Image.fromBytes(
          width: image.width,
          height: image.height,
          bytes: data!.buffer,
          numChannels: 4,
        ).convert(numChannels: 3),
        width: _width,
        height: _height,
        interpolation: img.Interpolation.average,
      ),
    );
    File(_outputPath)
      ..createSync(recursive: true)
      ..writeAsBytesSync(png);
  });
}

const _title = 'FNGA';
const _slogan = '另一个艾泽拉斯国家地理社区';
const _subtitle = '开源的 NGA 论坛第三方客户端';

const _iconPath = 'images/launcher/icon_foreground.svg';
const _outputPath = 'images/store/feature_graphic.png';
const _width = 1024;
const _height = 500;

/// 先放大画再缩小：直接画小字时，macOS 的字体平滑会让笔画变粗。
const _supersample = 8;

const _cream = ui.Color(0xFFF5E8CB);
const _tan = ui.Color(0xFFC9A67C);

/// 排版用的字号，画的时候再缩放。
const _fontSize = 100.0;

/// 文字左边缘的位置。
const _left = 75.0;

Future<void> _loadFont(String family, String path) async {
  final file = File(path);
  if (path.isEmpty || !file.existsSync()) {
    fail('找不到 $family 的字体文件「$path」，用法见文件开头的说明');
  }
  await ui.loadFontFromList(file.readAsBytesSync(), fontFamily: family);
}

Future<ui.Image> _draw() async {
  final title = await _Text.layout(_title, 'title', _cream, weight: 700);
  final slogan = await _Text.layout(_slogan, 'slogan', _cream);
  final subtitle = await _Text.layout(_subtitle, 'subtitle', _tan);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(_supersample.toDouble());
  final size = ui.Size(_width.toDouble(), _height.toDouble());
  canvas.drawRect(
    ui.Offset.zero & size,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset.zero,
        const ui.Offset(1, 1),
        const [ui.Color(0xFF6B2614), ui.Color(0xFF3E130A)],
        null,
        ui.TileMode.clamp,
        Matrix4.diagonal3Values(size.width, size.height, 1).storage,
      ),
  );

  final icon = File(_iconPath).readAsStringSync();
  final paw = await vg.loadPicture(
    SvgStringLoader(icon, colorMapper: const _SingleColor(_cream)),
    null,
  );
  canvas
    ..save()
    ..translate(772, 250)
    ..rotate(12 * math.pi / 180)
    ..scale(7)
    ..translate(-54, -54.4)
    ..drawPicture(paw.picture)
    ..restore();

  // 标题与标语等宽，三行文字整体垂直居中。
  const sloganScale = 0.315;
  final titleScale = slogan.ink.width * sloganScale / title.ink.width;
  final titleHeight = title.ink.height * titleScale;
  final top = (_height - titleHeight - 102) / 2;
  final sloganBaseline = top + titleHeight + 58;
  title.paint(canvas, top - title.ink.top * titleScale, titleScale);
  slogan.paint(canvas, sloganBaseline, sloganScale);
  subtitle.paint(canvas, sloganBaseline + 45, 0.22);

  return recorder.endRecording().toImage(
    _width * _supersample,
    _height * _supersample,
  );
}

class _SingleColor extends ColorMapper {
  const _SingleColor(this.color);

  final ui.Color color;

  @override
  ui.Color substitute(
    String? id,
    String elementName,
    String attributeName,
    ui.Color color,
  ) => this.color;
}

/// 一行文字。[ink] 是笔画的实际范围，以基线起点为原点；段落自带的宽高含字形
/// 两侧的留白，不能用来对齐。
class _Text {
  const _Text(this._paragraph, this.ink);

  final ui.Paragraph _paragraph;
  final ui.Rect ink;

  static Future<_Text> layout(
    String text,
    String family,
    ui.Color color, {
    double? weight,
  }) async {
    final builder =
        ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: family, maxLines: 1))
          ..pushStyle(
            ui.TextStyle(
              color: color,
              fontFamily: family,
              fontSize: _fontSize,
              // 不用字体自带的字偶间距，否则标题的 G 和 A 会挨得太紧。
              fontFeatures: const [ui.FontFeature.disable('kern')],
              fontVariations: [
                if (weight != null) ui.FontVariation.weight(weight),
              ],
            ),
          )
          ..addText(text);
    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    return _Text(paragraph, await _measureInk(paragraph));
  }

  /// 画出来再找有颜色的像素。
  static Future<ui.Rect> _measureInk(ui.Paragraph paragraph) async {
    const scale = 4.0;
    const margin = 20.0;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..scale(scale)
      ..drawParagraph(paragraph, const ui.Offset(margin, margin));
    final width = ((paragraph.longestLine + margin * 2) * scale).ceil();
    final height = ((paragraph.height + margin * 2) * scale).ceil();
    final image = await recorder.endRecording().toImage(width, height);
    final data = (await image.toByteData())!;
    var (left, top, right, bottom) = (width, height, 0, 0);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (data.getUint8((y * width + x) * 4 + 3) < 128) continue;
        if (x < left) left = x;
        if (x >= right) right = x + 1;
        if (y < top) top = y;
        if (y >= bottom) bottom = y + 1;
      }
    }
    final origin = ui.Offset(margin, margin + paragraph.alphabeticBaseline);
    return ui.Rect.fromLTRB(
      left / scale,
      top / scale,
      right / scale,
      bottom / scale,
    ).shift(-origin);
  }

  void paint(ui.Canvas canvas, double baseline, double scale) {
    canvas
      ..save()
      ..translate(_left - ink.left * scale, baseline)
      ..scale(scale)
      ..drawParagraph(_paragraph, ui.Offset(0, -_paragraph.alphabeticBaseline))
      ..restore();
  }
}
