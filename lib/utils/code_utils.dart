import 'dart:convert';

import 'package:enough_convert/gbk.dart';
import 'package:html_unescape/html_unescape.dart';
import 'package:intl/intl.dart';

import 'package:flutter_nga/utils/time_display.dart';

final _htmlUnescape = HtmlUnescape();
final _dateTimeFormat = DateFormat('yyyy-MM-dd HH:mm:ss');

/// 服务端会把 emoji 等字符二次转义成 `&amp;#55357;&amp;#56832;`（UTF-16 代理对）。
final _charReferenceRegex = RegExp(r'&#(\d{3,7});');

/// 不成对的代理项（如引用摘要截断了半个 emoji），直接交给 Flutter 渲染会抛异常。
final _loneSurrogateRegex = RegExp(
  r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]',
);

/// 解码 html 特殊字符，二次转义的非 ASCII 字符一并还原
String unescapeHtml(String? data) {
  if (isStringEmpty(data)) return "";
  if (!data!.contains('&')) return data;
  var text = _htmlUnescape.convert(data);
  if (text.contains('&#')) {
    text = text.replaceAllMapped(_charReferenceRegex, (m) {
      final code = int.parse(m.group(1)!);
      return code > 127 && code <= 0x10FFFF
          ? String.fromCharCode(code)
          : m.group(0)!;
    });
  }
  return text.replaceAll(_loneSurrogateRegex, '\uFFFD');
}

/// 判断字符串是否为空
bool isStringEmpty(String? content) {
  return content == null || content.isEmpty;
}

/// 返回 [primary] 与 [fallback] 中第一个非空白字符串；均为空白时返回 null。
String? firstNonBlank(String? primary, String? fallback) {
  if (primary != null && primary.trim().isNotEmpty) return primary;
  if (fallback != null && fallback.trim().isNotEmpty) return fallback;
  return null;
}

/// 格式化大小
String formatSize(int size) {
  //如果字节数少于1024，则直接以B为单位，否则先除于1024，后3位因太少无意义
  if (size < 1024) {
    return "${size}B";
  } else {
    size = size ~/ 1024;
  }
  //如果原字节数除于1024之后，少于1024，则可以直接以KB作为单位
  //因为还没有到达要使用另一个单位的时候
  //接下去以此类推
  if (size < 1024) {
    return "${size}KB";
  } else {
    size = size ~/ 1024;
  }
  if (size < 1024) {
    //因为如果以MB为单位的话，要保留最后1位小数，
    //因此，把此数乘以100之后再取余
    size = size * 100;
    return "${size ~/ 100}.${size % 100}MB";
  } else {
    //否则如果要以GB为单位的，先除于1024再作同样的处理
    size = size * 100 ~/ 1024;
    return "${size ~/ 100}.${size % 100}GB";
  }
}

/// 格式化日期
String formatDate(DateTime dateTime) {
  return _dateTimeFormat.format(dateTime);
}

/// 将以铜币计的总数格式化为「X金 X银 X铜」。
String formatMoney(int money) {
  final value = money.abs();
  final sign = money < 0 ? '-' : '';
  return '$sign${value ~/ 10000}金 ${(value % 10000) ~/ 100}银 ${value % 100}铜';
}

/// 格式化贴子时间（毫秒时间戳），按 [config] 统一遵循列表与详情页规则。
String formatPostDate(
  int time, {
  TimeDisplayConfig config = TimeDisplayConfig.defaults,
  DateTime? now,
}) {
  final date = DateTime.fromMillisecondsSinceEpoch(time);
  return config.formatDateTime(date, now: now);
}

/// fluro 传递中文参数前，先转换，fluro 不支持中文传递
String fluroCnParamsEncode(String originalCn) {
  return jsonEncode(Utf8Encoder().convert(originalCn));
}

/// fluro 传递后取出参数，解析
String fluroCnParamsDecode(String encodedCn) {
  var list = <int>[];

  ///字符串解码
  jsonDecode(encodedCn).forEach(list.add);
  String value = Utf8Decoder().convert(list);
  return value;
}

final _stripLowRegex = RegExp(r'[\x00-\x1F\x7F]+');
final _stripLowKeepNewLinesRegex = RegExp(r'[\x00-\x09\x0B\x0C\x0E-\x1F\x7F]+');

/// remove characters with a numerical value < 32 and 127.
///
/// If `keep_new_lines` is `true`, newline characters are preserved
/// `(\n and \r, hex 0xA and 0xD)`.
String stripLow(String str, [bool keepNewLines = false]) {
  return str.replaceAll(
    keepNewLines ? _stripLowKeepNewLinesRegex : _stripLowRegex,
    '',
  );
}

/// NGA 响应和表单共用 GBK 编码，遇到无效或截断字节时保留其余文本。
const ngaGbk = GbkCodec(allowInvalid: true);

String urlDecode(String content) {
  return Uri.decodeQueryComponent(content, encoding: ngaGbk);
}

/// GBK 外的字符会变成乱码，提交用户输入的文本请用 [gbkFormEncode]。
String urlEncode(String content) {
  return Uri.encodeQueryComponent(content, encoding: ngaGbk);
}

/// 编码要提交到 GBK 表单的文本，GBK 外的字符（如 Emoji）转为数字实体。
String gbkFormEncode(String text) => urlEncode(encodeForGbkSubmit(text));

bool _isLosslessGbk(String text, [List<int>? encodedBytes]) {
  final bytes = encodedBytes ?? ngaGbk.encode(text);
  return ngaGbk.decode(bytes) == text;
}

/// 将 GBK 无法无损编码的字符（如 Emoji、生僻 Unicode）转为十进制数字实体，
/// 避免 [urlEncode] 将其破坏为乱码。
String encodeForGbkSubmit(String text) {
  if (text.isEmpty) return text;
  final bytes = ngaGbk.encode(text);
  if (_isLosslessGbk(text, bytes)) return text;

  final buffer = StringBuffer();
  final bmpRun = StringBuffer();

  void flushBmpRun() {
    if (bmpRun.isEmpty) return;
    final segment = bmpRun.toString();
    bmpRun.clear();
    if (_isLosslessGbk(segment)) {
      buffer.write(segment);
      return;
    }
    for (final rune in segment.runes) {
      if (rune <= 0x7F) {
        buffer.writeCharCode(rune);
        continue;
      }
      final char = String.fromCharCode(rune);
      if (_isLosslessGbk(char)) {
        buffer.write(char);
      } else {
        buffer.write('&#$rune;');
      }
    }
  }

  for (final rune in text.runes) {
    // 非 BMP 字符（如绝大多数 Emoji）GBK 永远无法编码，直接短路为数字实体。
    if (rune > 0xFFFF) {
      flushBmpRun();
      buffer.write('&#$rune;');
    } else {
      bmpRun.writeCharCode(rune);
    }
  }
  flushBmpRun();
  return buffer.toString();
}

/// 计算经 [encodeForGbkSubmit] 保护后提交到 GBK 表单的实际字节长度。
int gbkSubmitByteLength(String text) {
  if (text.isEmpty) return 0;
  final bytes = ngaGbk.encode(text);
  if (_isLosslessGbk(text, bytes)) return bytes.length;
  return ngaGbk.encode(encodeForGbkSubmit(text)).length;
}

/// 路由查询参数编码（UTF-8）
String encodeParam(String content) {
  return Uri.encodeQueryComponent(content);
}

/// 修复 JSON 字符串字面量中的未转义控制字符与历史非法 `\x` 转义。
///
/// 仅在字符串字面量内部转义控制字符，避免破坏外层 JSON 结构；对已经合法
/// 转义的 `\\x` 保持不变，防止全局替换将其破坏为 `\\\x`。
/// 干净 JSON 走零分配快路径。
String sanitizeJsonControlChars(String input) {
  StringBuffer? buffer;
  var lastCopyIndex = 0;
  var inString = false;
  var escaped = false;

  void replaceCurrent(int index, String replacement) {
    final out = buffer ??= StringBuffer();
    if (index > lastCopyIndex) {
      out.write(input.substring(lastCopyIndex, index));
    }
    out.write(replacement);
    lastCopyIndex = index + 1;
  }

  for (var i = 0; i < input.length; i++) {
    final code = input.codeUnitAt(i);
    if (!inString) {
      if (code == 0x22) {
        inString = true;
      } else if ((code < 0x20 &&
              code != 0x09 &&
              code != 0x0A &&
              code != 0x0D) ||
          code == 0x7F) {
        replaceCurrent(i, '');
      }
      continue;
    }

    if (escaped) {
      escaped = false;
      if (code == 0x78) {
        // NGA 历史响应偶发非法 `\x`，在 `x` 前补一个反斜杠转为合法 `\\x`。
        replaceCurrent(i, r'\x');
      }
      continue;
    }

    if (code == 0x5C) {
      escaped = true;
    } else if (code == 0x22) {
      inString = false;
    } else if (code == 0x08) {
      replaceCurrent(i, r'\b');
    } else if (code == 0x09) {
      replaceCurrent(i, r'\t');
    } else if (code == 0x0A) {
      replaceCurrent(i, r'\n');
    } else if (code == 0x0C) {
      replaceCurrent(i, r'\f');
    } else if (code == 0x0D) {
      replaceCurrent(i, r'\r');
    } else if (code < 0x20) {
      replaceCurrent(i, '\\u${code.toRadixString(16).padLeft(4, '0')}');
    } else if (code == 0x7F) {
      replaceCurrent(i, '');
    }
  }

  final out = buffer;
  if (out == null) return input;
  if (lastCopyIndex < input.length) {
    out.write(input.substring(lastCopyIndex));
  }
  return out.toString();
}

bool _isJsonWhitespace(int code) =>
    code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isIdentifierStart(int code) =>
    (code >= 0x41 && code <= 0x5A) ||
    (code >= 0x61 && code <= 0x7A) ||
    code == 0x5F;

bool _isIdentifierPart(int code) =>
    _isIdentifierStart(code) || _isAsciiDigit(code);

/// 修复非标准 JSON 对象中无引号的键名（仅处理字符串字面量外部）。
///
/// 同时支持纯数字键（如 `{0:1, 10:2}`）与标识符键（如 `{unread:1}`），
/// 跳过双引号字符串内部，避免误改正文/标题里的 `{a:1}`、`,10:30` 等文本。
/// 无需修改时直接返回原字符串。
String fixUnquotedJsonKeys(String input) {
  StringBuffer? buffer;
  var lastCopyIndex = 0;
  var expectKey = false;

  for (var i = 0; i < input.length; i++) {
    final code = input.codeUnitAt(i);
    if (code == 0x22) {
      expectKey = false;
      i++;
      while (i < input.length) {
        final c = input.codeUnitAt(i);
        if (c == 0x5C) {
          i += 2;
        } else if (c == 0x22) {
          break;
        } else {
          i++;
        }
      }
      continue;
    }
    if (code == 0x7B || code == 0x2C) {
      // '{' 或 ',' 之后可能出现无引号对象键名
      expectKey = true;
      continue;
    }
    if (_isJsonWhitespace(code) || !expectKey) {
      continue;
    }
    expectKey = false;

    final isKeyCont = _isAsciiDigit(code)
        ? _isAsciiDigit
        : _isIdentifierStart(code)
        ? _isIdentifierPart
        : null;
    if (isKeyCont == null) {
      continue;
    }

    var keyEnd = i + 1;
    while (keyEnd < input.length && isKeyCont(input.codeUnitAt(keyEnd))) {
      keyEnd++;
    }

    var colonIndex = keyEnd;
    while (colonIndex < input.length &&
        _isJsonWhitespace(input.codeUnitAt(colonIndex))) {
      colonIndex++;
    }
    if (colonIndex >= input.length || input.codeUnitAt(colonIndex) != 0x3A) {
      i = keyEnd - 1;
      continue;
    }

    final out = buffer ??= StringBuffer();
    if (i > lastCopyIndex) {
      out.write(input.substring(lastCopyIndex, i));
    }
    out
      ..write('"')
      ..write(input.substring(i, keyEnd))
      ..write('"');
    lastCopyIndex = keyEnd;
    i = colonIndex;
  }

  final out = buffer;
  if (out == null) return input;
  if (lastCopyIndex < input.length) {
    out.write(input.substring(lastCopyIndex));
  }
  return out.toString();
}
