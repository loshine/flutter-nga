import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart' show XFile, getSaveLocation;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';

/// 从图片缓存读取 [url] 对应的原始字节，未命中返回 null。
typedef CachedImageBytesLoader = Future<Uint8List?> Function(String url);

/// 从网络下载 [url] 对应的原始字节。
typedef ImageBytesDownloader = Future<Uint8List> Function(String url);

/// 将下载到的附件字节落盘保存；返回用户可读的保存提示，取消时返回 null。
typedef AttachmentBytesSaver = Future<String?> Function({
  required String fileName,
  required String mimeType,
  required Future<Uint8List> Function() loadBytes,
});

/// 保存图片失败，[message] 可直接展示给用户。
class SaveImageException implements Exception {
  const SaveImageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 下载附件失败，[message] 可直接展示给用户。
class DownloadAttachmentException implements Exception {
  const DownloadAttachmentException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 资源资源库
abstract class ResourceRepository {
  /// 把 [url] 对应的图片原样保存到系统相册。
  ///
  /// 失败时抛出 [SaveImageException]。
  Future<void> saveImageToGallery(String url);

  /// 下载 [url] 对应的附件（音频 / 普通文件）并保存到本地或触发浏览器下载。
  ///
  /// 返回保存结果提示（如文件名）；用户在保存对话框中取消则返回 null。
  /// 失败时抛出 [DownloadAttachmentException]。
  Future<String?> downloadAttachment(String url, {String? fileName});
}

class ResourceDataRepository implements ResourceRepository {
  static const _downloadChannel = MethodChannel(
    'io.github.loshine.flutternga/download',
  );

  ResourceDataRepository(
    this._dio, {
    CachedImageBytesLoader? loadCachedBytes,
    ImageBytesDownloader? downloadBytes,
    AttachmentBytesSaver? saveAttachmentBytes,
  }) {
    _loadCachedBytes = loadCachedBytes ?? _loadFromImageCache;
    _downloadBytes = downloadBytes ?? _downloadWithDio;
    _saveAttachmentBytes = saveAttachmentBytes ?? _defaultSaveAttachmentBytes;
  }

  final Dio _dio;
  late final CachedImageBytesLoader _loadCachedBytes;
  late final ImageBytesDownloader _downloadBytes;
  late final AttachmentBytesSaver _saveAttachmentBytes;

  @override
  Future<void> saveImageToGallery(String url) async {
    try {
      await _ensurePermission();
      final bytes = await _loadBytes(url);
      // 直接保存原始字节，避免 GIF 等格式被重新编码；扩展名由 gal 按字节识别。
      await Gal.putImageBytes(bytes, name: imageNameFromUrl(url));
    } on SaveImageException {
      rethrow;
    } on GalException catch (e) {
      debugPrint(e.toString());
      throw SaveImageException(galErrorMessage(e.type));
    } on DioException catch (e) {
      debugPrint(e.toString());
      final error = e.error;
      throw SaveImageException(
        error is String && error.isNotEmpty ? error : '图片下载失败',
      );
    } catch (e) {
      debugPrint(e.toString());
      throw const SaveImageException('保存到相册失败');
    }
  }

  @override
  Future<String?> downloadAttachment(String url, {String? fileName}) async {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty) {
      throw const DownloadAttachmentException('附件链接无效');
    }
    final resolvedName = attachmentFileNameFromUrl(
      trimmedUrl,
      preferredName: fileName,
    );
    final mimeType = mimeTypeFromFileName(resolvedName);
    try {
      return await _saveAttachmentBytes(
        fileName: resolvedName,
        mimeType: mimeType,
        loadBytes: () async {
          final bytes = await _downloadBytes(trimmedUrl);
          if (bytes.isEmpty) {
            throw const DownloadAttachmentException('附件下载失败');
          }
          return bytes;
        },
      );
    } on DownloadAttachmentException {
      rethrow;
    } on DioException catch (e) {
      debugPrint(e.toString());
      final error = e.error;
      throw DownloadAttachmentException(
        error is String && error.isNotEmpty ? error : '附件下载失败',
      );
    } on PlatformException catch (e) {
      debugPrint(e.toString());
      throw DownloadAttachmentException(
        (e.message?.trim().isNotEmpty ?? false) ? e.message!.trim() : '保存附件失败',
      );
    } catch (e) {
      debugPrint(e.toString());
      throw const DownloadAttachmentException('保存附件失败');
    }
  }

  static Future<String?> _defaultSaveAttachmentBytes({
    required String fileName,
    required String mimeType,
    required Future<Uint8List> Function() loadBytes,
  }) async {
    if (kIsWeb) {
      final bytes = await loadBytes();
      await XFile.fromData(
        bytes,
        name: fileName,
        mimeType: mimeType,
      ).saveTo('');
      return '已开始下载：$fileName';
    }

    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final location = await getSaveLocation(suggestedName: fileName);
      if (location == null || location.path.isEmpty) return null;
      final bytes = await loadBytes();
      await File(location.path).writeAsBytes(bytes, flush: true);
      return '已保存：${p.basename(location.path)}';
    }

    final bytes = await loadBytes();
    if (Platform.isAndroid) {
      final savedName = await _downloadChannel.invokeMethod<String>(
        'saveToDownloads',
        <String, dynamic>{
          'fileName': fileName,
          'mimeType': mimeType,
          'bytes': bytes,
        },
      );
      if (savedName != null && savedName.isNotEmpty) {
        return '已保存到下载目录：$savedName';
      }
      final dirs = await getExternalStorageDirectories(
        type: StorageDirectory.downloads,
      );
      final targetDir = (dirs != null && dirs.isNotEmpty)
          ? dirs.first
          : Directory(
              p.join(
                (await getApplicationDocumentsDirectory()).path,
                'Downloads',
              ),
            );
      final written = await _writeUniqueFile(targetDir, fileName, bytes);
      return '已保存：${p.basename(written.path)}';
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final downloadsDir = Directory(p.join(docsDir.path, 'Downloads'));
    final written = await _writeUniqueFile(downloadsDir, fileName, bytes);
    return '已保存：${p.basename(written.path)}';
  }

  static Future<File> _writeUniqueFile(
    Directory dir,
    String fileName,
    Uint8List bytes,
  ) async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final stem = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var candidate = File(p.join(dir.path, fileName));
    var index = 1;
    while (await candidate.exists()) {
      candidate = File(p.join(dir.path, '$stem ($index)$ext'));
      index++;
    }
    return candidate.writeAsBytes(bytes, flush: true);
  }

  Future<void> _ensurePermission() async {
    if (await Gal.hasPermission()) return;
    if (await Gal.requestPermission()) return;
    throw SaveImageException(
      galErrorMessage(GalExceptionType.permissionDenied),
    );
  }

  Future<Uint8List> _loadBytes(String url) async {
    final cached = await _loadCachedBytes(url);
    if (cached != null && cached.isNotEmpty) return cached;
    final downloaded = await _downloadBytes(url);
    if (downloaded.isEmpty) throw const SaveImageException('图片下载失败');
    return downloaded;
  }

  /// 读取 [CachedNetworkImageProvider] 使用的缓存（key 即 url）。
  static Future<Uint8List?> _loadFromImageCache(String url) async {
    try {
      final fileInfo = await CachedNetworkImageProvider.defaultCacheManager
          .getFileFromCache(url);
      return await fileInfo?.file.readAsBytes();
    } catch (e) {
      debugPrint('读取图片缓存失败: $e');
      return null;
    }
  }

  /// 使用项目 Dio 下载（自动带上 Cookie 与 UA），并跳过 GBK/JSON 拦截处理。
  Future<Uint8List> _downloadWithDio(String url) async {
    final response = await _dio.get<List<int>>(
      url,
      options: Options(
        receiveTimeout: const Duration(seconds: 120),
        responseType: ResponseType.bytes,
        extra: {NgaDioConfigurator.rawResponseKey: true},
      ),
    );
    final data = response.data;
    if (data == null) return Uint8List(0);
    return data is Uint8List ? data : Uint8List.fromList(data);
  }
}

/// 由附件 URL 或指定文件名推导安全下载文件名（保留扩展名，移除路径分隔符与非法字符）。
@visibleForTesting
String attachmentFileNameFromUrl(String url, {String? preferredName}) {
  const fallback = 'nga_attachment';
  String pickCandidate() {
    final preferred = preferredName?.trim() ?? '';
    if (preferred.isNotEmpty) return preferred;
    final uri = Uri.tryParse(url.trim());
    final queryName = decodeNgaAttachmentFileName(
      uri?.queryParameters['filename'],
    );
    if (queryName.isNotEmpty) return queryName;
    final segments = uri?.pathSegments ?? const <String>[];
    for (final segment in segments.reversed) {
      final decoded = decodeNgaAttachmentFileName(segment);
      if (decoded.isNotEmpty) return decoded;
    }
    return '';
  }

  var name = pickCandidate()
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), '_')
      .trim();
  while (name.startsWith('.')) {
    name = name.substring(1).trim();
  }
  return name.isEmpty ? fallback : name;
}

/// 根据扩展名推断常见附件 MIME 类型，供系统保存与下载管理器识别。
@visibleForTesting
String mimeTypeFromFileName(String fileName) {
  return switch (extractAttachmentExtension(fileName)) {
    'mp3' => 'audio/mpeg',
    'aac' => 'audio/aac',
    'ogg' => 'audio/ogg',
    'm4a' => 'audio/mp4',
    'wav' => 'audio/wav',
    'flac' => 'audio/flac',
    'mp4' => 'video/mp4',
    'webm' => 'video/webm',
    'zip' => 'application/zip',
    'rar' => 'application/vnd.rar',
    '7z' => 'application/x-7z-compressed',
    'pdf' => 'application/pdf',
    'txt' => 'text/plain',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    _ => 'application/octet-stream',
  };
}

/// 由图片 URL 推断保存到相册时的文件名（不含扩展名）。
///
/// 取路径最后一段第一个 `.` 之前的部分，非 `[A-Za-z0-9_-]` 字符替换为 `_`，
/// 推断不出时回退为 `nga_image`。同名文件由系统/gal 自动追加序号。
@visibleForTesting
String imageNameFromUrl(String url) {
  const fallback = 'nga_image';
  const maxLength = 64;
  final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
  final last = segments.lastWhere((s) => s.isNotEmpty, orElse: () => '');
  final dot = last.indexOf('.');
  final base = (dot == -1 ? last : last.substring(0, dot)).replaceAll(
    RegExp(r'[^A-Za-z0-9_-]'),
    '_',
  );
  if (base.isEmpty) return fallback;
  return base.length > maxLength ? base.substring(0, maxLength) : base;
}

/// 把 [GalExceptionType] 转成用户可读的提示。
@visibleForTesting
String galErrorMessage(GalExceptionType type) {
  return switch (type) {
    GalExceptionType.permissionDenied => '没有相册访问权限，请在系统设置中允许后重试',
    GalExceptionType.notEnoughSpace => '存储空间不足，无法保存图片',
    GalExceptionType.notSupportedFormat => '不支持的图片格式',
    GalExceptionType.unexpected => '保存到相册失败',
  };
}
