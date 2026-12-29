import 'dart:async';
import 'dart:convert';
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
import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/data/entity/jn_armory.dart';
import 'package:flutter_nga/data/entity/ow_armory.dart';
import 'package:flutter_nga/data/entity/skzy_armory.dart';
import 'package:flutter_nga/data/entity/wot_armory.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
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

/// 尝试将已完整缓存的音频直接导出到 [destPath]；命中并成功写出返回 true。
typedef CachedAudioFileExporter = Future<bool> Function(
  String url,
  String destPath,
);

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
  /// 把 [url] 对应的图片原样保存到系统相册；macOS 由用户在保存对话框中选择位置。
  ///
  /// 返回保存结果提示；用户取消时返回 null。失败时抛出 [SaveImageException]。
  Future<String?> saveImageToGallery(String url);

  /// 下载 [url] 对应的附件（音频 / 普通文件）并保存到本地或触发浏览器下载。
  ///
  /// 返回保存结果提示（如文件名）；用户在保存对话框中取消则返回 null。
  /// 失败时抛出 [DownloadAttachmentException]。
  Future<String?> downloadAttachment(String url, {String? fileName});

  /// 从 NGA 缓存的英雄榜数据读取魔兽世界角色，没有缓存时返回 null。
  Future<WowCharacter?> getWowCharacter({
    required String region,
    required String realm,
    required String name,
  });

  /// 从 NGA 缓存的英雄榜数据读取暗黑 3 人物，没有缓存时返回 null。
  ///
  /// [hero] 是角色编号或角色名；为空或找不到时返回账号下的角色列表。
  Future<D3Armory?> getD3Armory({
    required String region,
    required String battleTag,
    required String hero,
  });

  /// 读取 NGA 缓存的守望先锋生涯数据，没有时返回 null。
  Future<OwArmory?> getOwArmory({
    required String region,
    required String battleTag,
  });

  /// 读取 NGA 缓存的坦克世界玩家数据，没有时返回 null。
  Future<WotArmory?> getWotArmory({
    required String realm,
    required String name,
  });

  /// 读取 NGA 缓存的战舰少女提督数据，没有时返回 null。
  Future<JnArmory?> getJnArmory({required String realm, required String uid});

  /// 读取用户 [userId] 绑定的深空之眼账号数据，没有时返回 null；[key] 是标签里
  /// 的参数。
  Future<SkzyArmory?> getSkzyArmory({required int userId, required String key});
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
    CachedAudioFileExporter? exportCachedAudioFile,
  }) : _customDownloadBytes = downloadBytes,
       _customSaveAttachmentBytes = saveAttachmentBytes,
       _audioCacheExporter = exportCachedAudioFile {
    _loadCachedBytes = loadCachedBytes ?? _loadFromImageCache;
    _downloadBytes = downloadBytes ?? _downloadWithDio;
  }

  final Dio _dio;
  final ImageBytesDownloader? _customDownloadBytes;
  final AttachmentBytesSaver? _customSaveAttachmentBytes;
  final CachedAudioFileExporter? _audioCacheExporter;
  late final CachedImageBytesLoader _loadCachedBytes;
  late final ImageBytesDownloader _downloadBytes;

  @override
  Future<String?> saveImageToGallery(String url) async {
    final useDialog = defaultTargetPlatform == TargetPlatform.macOS;
    try {
      if (useDialog) return await _saveImageWithDialog(url);
      await _ensurePermission();
      final bytes = await _loadBytes(url);
      // 直接保存原始字节，避免 GIF 等格式被重新编码；扩展名由 gal 按字节识别。
      await Gal.putImageBytes(bytes, name: imageNameFromUrl(url));
      return '保存到相册成功';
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
      throw SaveImageException(useDialog ? '图片保存失败' : '保存到相册失败');
    }
  }

  @override
  Future<WowCharacter?> getWowCharacter({
    required String region,
    required String realm,
    required String name,
  }) => _loadArmory(
    WowCharacter.cacheUrl(region: region, realm: realm, name: name),
    (script) => WowCharacter.fromScript(script, region: region),
  );

  @override
  Future<D3Armory?> getD3Armory({
    required String region,
    required String battleTag,
    required String hero,
  }) async {
    Future<D3Armory?> loadHero(String id) => _loadArmory(
      D3Armory.cacheUrl(region: region, battleTag: battleTag, heroId: id),
      D3Armory.fromHeroScript,
    );

    if (D3Armory.isHeroId(hero)) return loadHero(hero);
    final profile = await _loadArmory(
      D3Armory.cacheUrl(region: region, battleTag: battleTag),
      D3Armory.fromProfileScript,
    );
    final match = profile?.heroes.where((h) => h.name == hero).firstOrNull;
    return (match == null ? null : await loadHero('${match.id}')) ?? profile;
  }

  @override
  Future<OwArmory?> getOwArmory({
    required String region,
    required String battleTag,
  }) => _loadArmory(
    OwArmory.cacheUrl(region: region, battleTag: battleTag),
    OwArmory.fromScript,
  );

  @override
  Future<WotArmory?> getWotArmory({
    required String realm,
    required String name,
  }) => _loadArmory(
    WotArmory.cacheUrl(realm: realm, name: name),
    WotArmory.fromScript,
  );

  @override
  Future<JnArmory?> getJnArmory({required String realm, required String uid}) =>
      _loadArmory(
        JnArmory.cacheUrl(realm: realm, uid: uid),
        JnArmory.fromScript,
      );

  @override
  Future<SkzyArmory?> getSkzyArmory({
    required int userId,
    required String key,
  }) async {
    // 参数放在地址里时接口返回「请求错误」。
    final response = await _dio.post<Object?>(
      'nuke.php?__lib=auth_ys4fun&__act=get_game_info&__output=8',
      data: {'uid': userId, 'key': key, 'game_id': SkzyArmory.gameId},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    return SkzyArmory.fromData(response.data);
  }

  /// 读取英雄榜缓存文件并用 [parse] 解析，文件不存在时返回 null。
  Future<T?> _loadArmory<T>(
    String url,
    T? Function(String script) parse,
  ) async {
    try {
      final bytes = await _downloadBytes(url);
      return parse(utf8.decode(bytes, allowMalformed: true));
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  /// macOS 请求相册权限需要额外的用途说明，缺少时系统会直接终止应用，
  /// 因此与附件下载一致，由用户选择保存位置。
  Future<String?> _saveImageWithDialog(String url) async {
    final extension = p.extension(Uri.tryParse(url)?.path ?? '');
    return _saveWithDialog('${imageNameFromUrl(url)}$extension', (file) async {
      await file.writeAsBytes(await _loadBytes(url), flush: true);
    });
  }

  /// 弹出保存对话框，由 [write] 写入用户选择的文件；取消时返回 null。
  Future<String?> _saveWithDialog(
    String suggestedName,
    Future<void> Function(File file) write,
  ) async {
    final location = await getSaveLocation(suggestedName: suggestedName);
    if (location == null || location.path.isEmpty) return null;
    await write(File(location.path));
    return '已保存：${p.basename(location.path)}';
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
      final customSaver = _customSaveAttachmentBytes;
      if (customSaver != null) {
        return await customSaver(
          fileName: resolvedName,
          mimeType: mimeType,
          loadBytes: () => _loadAttachmentBytes(trimmedUrl),
        );
      }
      if (kIsWeb) {
        final bytes = await _loadAttachmentBytes(trimmedUrl);
        await XFile.fromData(
          bytes,
          name: resolvedName,
          mimeType: mimeType,
        ).saveTo('');
        return '已开始下载：$resolvedName';
      }
      return await _downloadNativeAttachment(
        url: trimmedUrl,
        fileName: resolvedName,
        mimeType: mimeType,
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

  Future<Uint8List> _loadAttachmentBytes(String url) async {
    final bytes = await _downloadBytes(url);
    if (bytes.isEmpty) {
      throw const DownloadAttachmentException('附件下载失败');
    }
    return bytes;
  }

  /// 原生平台流式落盘下载，避免大文件常驻内存或经 MethodChannel 整块拷贝。
  Future<String?> _downloadNativeAttachment({
    required String url,
    required String fileName,
    required String mimeType,
  }) async {
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      return _saveWithDialog(fileName, (file) => _downloadToFile(url, file));
    }

    if (Platform.isAndroid) {
      final tempDir = await getTemporaryDirectory();
      final tempFile = File(
        p.join(
          tempDir.path,
          'fnga_dl_${DateTime.now().microsecondsSinceEpoch}_$fileName',
        ),
      );
      try {
        await _downloadToFile(url, tempFile);
        final savedName = await _downloadChannel.invokeMethod<String>(
          'saveToDownloads',
          <String, dynamic>{
            'fileName': fileName,
            'mimeType': mimeType,
            'sourcePath': tempFile.path,
          },
        );
        if (savedName != null && savedName.isNotEmpty) {
          return '已保存到下载目录：$savedName';
        }
        final dirs = await getExternalStorageDirectories(
          type: StorageDirectory.downloads,
        );
        final fallbackDir = (dirs != null && dirs.isNotEmpty)
            ? dirs.first
            : Directory(
                p.join(
                  (await getApplicationDocumentsDirectory()).path,
                  'Downloads',
                ),
              );
        final destination = await _reserveUniqueFile(fallbackDir, fileName);
        await tempFile.copy(destination.path);
        return '已保存：${p.basename(destination.path)}';
      } finally {
        if (await tempFile.exists()) {
          try {
            await tempFile.delete();
          } catch (_) {
            // 忽略临时文件清理失败
          }
        }
      }
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final destination = await _reserveUniqueFile(
      Directory(p.join(docsDir.path, 'Downloads')),
      fileName,
    );
    await _downloadToFile(url, destination);
    return '已保存：${p.basename(destination.path)}';
  }

  Future<void> _downloadToFile(String url, File targetFile) async {
    if (_customDownloadBytes != null) {
      final bytes = await _loadAttachmentBytes(url);
      await targetFile.writeAsBytes(bytes, flush: true);
      return;
    }
    final exporter = _audioCacheExporter;
    if (exporter != null &&
        resolveNgaAttachmentKind(pathOrUrl: url) == NgaAttachmentKind.audio) {
      try {
        final exported = await exporter(url, targetFile.path);
        if (exported &&
            await targetFile.exists() &&
            await targetFile.length() > 0) {
          return;
        }
      } catch (e) {
        debugPrint('导出音频缓存失败，回退网络下载: $e');
      }
    }
    await _dio.download(
      url,
      targetFile.path,
      options: Options(
        receiveTimeout: const Duration(seconds: 120),
        responseType: ResponseType.stream,
        extra: const {NgaDioConfigurator.rawResponseKey: true},
      ),
    );
    if (!await targetFile.exists() || await targetFile.length() <= 0) {
      throw const DownloadAttachmentException('附件下载失败');
    }
  }

  static Future<File> _reserveUniqueFile(Directory dir, String fileName) async {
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
    return candidate;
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
  final preferred = preferredName?.trim() ?? '';
  final candidate = preferred.isNotEmpty
      ? preferred
      : extractAttachmentFileNameFromUrl(url);
  var name = candidate.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), '_').trim();
  while (name.startsWith('.')) {
    name = name.substring(1).trim();
  }
  return name.isEmpty ? fallback : name;
}

/// 根据扩展名推断常见附件 MIME 类型，供系统保存与音频播放识别。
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
