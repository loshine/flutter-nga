import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal.dart';
import 'package:gal/gal_platform_interface.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/data/repository/resource_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart'
    show TAG_CID, TAG_UID;

const _url = 'https://img.nga.178.com/attachments/mon_202105/23/abc-def.gif';

// GIF 文件头 + 若干字节；也包含非法 GBK/UTF-8 序列，用来确认拦截器未改动内容。
final _gifBytes = Uint8List.fromList([
  0x47,
  0x49,
  0x46,
  0x38,
  0x39,
  0x61,
  0x01,
  0x00,
  0xFF,
  0xFE,
  0x81,
  0x00,
]);

final class _FakeGalPlatform extends GalPlatform {
  bool hasPermissionResult = true;
  bool requestPermissionResult = true;
  int requestPermissionCalls = 0;
  GalException? putError;
  final List<({Uint8List bytes, String name, String? album})> saved = [];

  @override
  Future<bool> hasPermission({bool toAlbum = false}) async =>
      hasPermissionResult;

  @override
  Future<bool> requestPermission({bool toAlbum = false}) async {
    requestPermissionCalls++;
    return requestPermissionResult;
  }

  @override
  Future<void> putImageBytes(
    Uint8List bytes, {
    String? album,
    required String name,
  }) async {
    final error = putError;
    if (error != null) throw error;
    saved.add((bytes: bytes, name: name, album: album));
  }
}

final class _FakeFileSelector extends FileSelectorPlatform {
  _FakeFileSelector(this.path);

  /// 用户选择的保存位置，取消时为 null。
  final String? path;
  final List<String?> suggestedNames = [];

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    suggestedNames.add(options.suggestedName);
    final path = this.path;
    return path == null ? null : FileSaveLocation(path);
  }
}

class _BytesAdapter implements HttpClientAdapter {
  _BytesAdapter(this.bytes);

  final Uint8List bytes;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentTypeHeader: ['image/gif'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

GalException _galException(GalExceptionType type) => GalException(
  type: type,
  platformException: PlatformException(code: type.code),
  stackTrace: StackTrace.empty,
);

void main() {
  group('getD3Armory', () {
    const heroScript = 'x = [{"id":2,"name":"乙"},\'1535667106\']';
    const profileScript =
        'x = [{"甲":[{"id":1,"name":"甲"}],"乙":[{"id":2,"name":"乙"}]},'
        "'1535667106']";

    Future<D3Armory?> load(String hero, Map<String?, String> scripts) {
      final byUrl = {
        for (final MapEntry(key: id, value: script) in scripts.entries)
          D3Armory.cacheUrl(region: 'cn', battleTag: 'Foo#57', heroId: id):
              script,
      };
      return ResourceDataRepository(
        Dio(),
        downloadBytes: (url) async {
          final script = byUrl[url];
          if (script != null) return utf8.encode(script);
          final options = RequestOptions(path: url);
          throw DioException(
            requestOptions: options,
            response: Response(requestOptions: options, statusCode: 404),
          );
        },
      ).getD3Armory(region: 'cn', battleTag: 'Foo#57', hero: hero);
    }

    test('按编号直接读取角色', () async {
      final armory = await load('2', {'2': heroScript});
      expect(armory?.character?.hero.name, '乙');
      expect(await load('3', {'2': heroScript}), isNull);
    });

    test('按名称先从账号查出编号', () async {
      final armory = await load('乙', {null: profileScript, '2': heroScript});
      expect(armory?.character?.hero.id, 2);
    });

    test('没有指定、找不到或没有缓存的角色返回账号的角色列表', () async {
      for (final hero in ['', '丙', '甲']) {
        final armory = await load(hero, {null: profileScript});
        expect(armory?.character, isNull, reason: hero);
        expect(armory?.heroes, hasLength(2), reason: hero);
      }
      expect(await load('', {}), isNull);
    });
  });

  late _FakeGalPlatform gal;

  setUp(() {
    gal = _FakeGalPlatform();
    GalPlatform.instance = gal;
  });

  group('imageNameFromUrl', () {
    test('uses the last path segment without extension', () {
      expect(imageNameFromUrl(_url), 'abc-def');
      expect(
        imageNameFromUrl(
          'https://img.nga.178.com/attachments/mon_202105/23/dbQ2o-obK18T1kSh2-eb.jpg',
        ),
        'dbQ2o-obK18T1kSh2-eb',
      );
    });

    test('drops every suffix after the first dot and ignores query', () {
      expect(
        imageNameFromUrl('https://a.com/x/photo.jpg.medium.jpg?v=1#top'),
        'photo',
      );
    });

    test('replaces unsafe characters', () {
      expect(imageNameFromUrl('https://a.com/%E5%9B%BE%20a.png'), '__a');
    });

    test('falls back when no usable name exists', () {
      expect(imageNameFromUrl('https://a.com/'), 'nga_image');
      expect(imageNameFromUrl('https://a.com/.png'), 'nga_image');
    });

    test('truncates very long names', () {
      final name = imageNameFromUrl('https://a.com/${'a' * 100}.jpg');
      expect(name.length, 64);
    });
  });

  test('galErrorMessage maps every type to readable text', () {
    for (final type in GalExceptionType.values) {
      expect(galErrorMessage(type), isNotEmpty);
    }
    expect(galErrorMessage(GalExceptionType.permissionDenied), contains('权限'));
    expect(galErrorMessage(GalExceptionType.notEnoughSpace), contains('空间'));
  });

  group('ResourceDataRepository.saveImageToGallery', () {
    test('saves cached bytes without downloading', () async {
      var downloads = 0;
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (url) async => url == _url ? _gifBytes : null,
        downloadBytes: (_) async {
          downloads++;
          return Uint8List(0);
        },
      );

      await repository.saveImageToGallery(_url);

      expect(downloads, 0);
      expect(gal.saved.single.bytes, same(_gifBytes));
      expect(gal.saved.single.name, 'abc-def');
      expect(gal.saved.single.album, isNull);
    });

    test('downloads when the cache misses or is empty', () async {
      for (final cached in <Uint8List?>[null, Uint8List(0)]) {
        gal.saved.clear();
        final requested = <String>[];
        final repository = ResourceDataRepository(
          Dio(),
          loadCachedBytes: (_) async => cached,
          downloadBytes: (url) async {
            requested.add(url);
            return _gifBytes;
          },
        );

        await repository.saveImageToGallery(_url);

        expect(requested, [_url]);
        expect(gal.saved.single.bytes, _gifBytes);
      }
    });

    test('downloads raw bytes through the NGA dio with cookie', () async {
      final dio = Dio();
      final adapter = _BytesAdapter(_gifBytes);
      dio.httpClientAdapter = adapter;
      NgaDioConfigurator(() async => CacheUser('42', 'cid', 'nick', true))
          .configure(dio);
      final repository = ResourceDataRepository(
        dio,
        loadCachedBytes: (_) async => null,
      );

      await repository.saveImageToGallery(_url);

      expect(gal.saved.single.bytes, _gifBytes);
      expect(
        adapter.lastRequest!.headers['Cookie'],
        '$TAG_UID=42;$TAG_CID=cid',
      );
    });

    test('does not send the NGA cookie to third-party image hosts', () async {
      final dio = Dio();
      final adapter = _BytesAdapter(_gifBytes);
      dio.httpClientAdapter = adapter;
      NgaDioConfigurator(() async => CacheUser('42', 'cid', 'nick', true))
          .configure(dio);
      dio.options.baseUrl = 'https://bbs.nga.cn/';
      final repository = ResourceDataRepository(
        dio,
        loadCachedBytes: (_) async => null,
      );

      await repository.saveImageToGallery('https://i.example.com/a/pic.gif');

      expect(gal.saved.single.bytes, _gifBytes);
      expect(adapter.lastRequest!.uri.host, 'i.example.com');
      expect(adapter.lastRequest!.headers.containsKey('Cookie'), isFalse);
    });

    test('requests permission when missing', () async {
      gal.hasPermissionResult = false;
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async => _gifBytes,
      );

      await repository.saveImageToGallery(_url);

      expect(gal.requestPermissionCalls, 1);
      expect(gal.saved, hasLength(1));
    });

    test('throws readable error when permission is denied', () async {
      gal
        ..hasPermissionResult = false
        ..requestPermissionResult = false;
      var loads = 0;
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async {
          loads++;
          return _gifBytes;
        },
      );

      await expectLater(
        repository.saveImageToGallery(_url),
        throwsA(
          isA<SaveImageException>().having(
            (e) => e.message,
            'message',
            galErrorMessage(GalExceptionType.permissionDenied),
          ),
        ),
      );
      expect(loads, 0);
      expect(gal.saved, isEmpty);
    });

    test('maps GalException to readable error', () async {
      gal.putError = _galException(GalExceptionType.notSupportedFormat);
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async => _gifBytes,
      );

      await expectLater(
        repository.saveImageToGallery(_url),
        throwsA(
          isA<SaveImageException>().having(
            (e) => e.toString(),
            'toString',
            galErrorMessage(GalExceptionType.notSupportedFormat),
          ),
        ),
      );
    });

    test('maps download failures to readable error', () async {
      Future<void> expectMessage(Object error, String message) async {
        final repository = ResourceDataRepository(
          Dio(),
          loadCachedBytes: (_) async => null,
          downloadBytes: (url) async => throw error,
        );
        await expectLater(
          repository.saveImageToGallery(_url),
          throwsA(
            isA<SaveImageException>().having(
              (e) => e.message,
              'message',
              message,
            ),
          ),
        );
      }

      final options = RequestOptions(path: _url);
      await expectMessage(
        DioException(requestOptions: options, error: '网络错误，请稍候重试。'),
        '网络错误，请稍候重试。',
      );
      await expectMessage(
        DioException.badResponse(
          statusCode: 404,
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: 404),
        ),
        '图片下载失败',
      );
      await expectMessage(StateError('boom'), '保存到相册失败');
      expect(gal.saved, isEmpty);
    });

    test('treats an empty download as failure', () async {
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async => null,
        downloadBytes: (_) async => Uint8List(0),
      );

      await expectLater(
        repository.saveImageToGallery(_url),
        throwsA(
          isA<SaveImageException>().having(
            (e) => e.message,
            'message',
            '图片下载失败',
          ),
        ),
      );
    });
  });

  group('macOS 保存图片', () {
    late Directory directory;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      // 未申请过相册权限的状态：一旦请求权限，真实系统会直接终止应用。
      gal.hasPermissionResult = false;
      directory = await Directory.systemTemp.createTemp('fnga_save_image_');
      addTearDown(() => directory.delete(recursive: true));
    });

    test('通过保存对话框写入用户选择的位置，不访问相册', () async {
      final target = File('${directory.path}/我的图片.gif');
      final selector = _FakeFileSelector(target.path);
      FileSelectorPlatform.instance = selector;
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async => _gifBytes,
      );

      final message = await repository.saveImageToGallery(_url);

      expect(selector.suggestedNames, ['abc-def.gif']);
      expect(await target.readAsBytes(), _gifBytes);
      expect(message, '已保存：我的图片.gif');
      expect(gal.requestPermissionCalls, 0);
      expect(gal.saved, isEmpty);
    });

    test('取消保存对话框时不下载图片，也不返回提示', () async {
      FileSelectorPlatform.instance = _FakeFileSelector(null);
      var downloads = 0;
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async => null,
        downloadBytes: (_) async {
          downloads++;
          return _gifBytes;
        },
      );

      expect(await repository.saveImageToGallery(_url), isNull);
      expect(downloads, 0);
    });

    test('写入失败时的提示不提相册', () async {
      FileSelectorPlatform.instance = _FakeFileSelector(
        '${directory.path}/不存在的目录/a.gif',
      );
      final repository = ResourceDataRepository(
        Dio(),
        loadCachedBytes: (_) async => _gifBytes,
      );

      await expectLater(
        repository.saveImageToGallery(_url),
        throwsA(
          isA<SaveImageException>().having(
            (e) => e.message,
            'message',
            '图片保存失败',
          ),
        ),
      );
    });
  });

  group('ResourceDataRepository.downloadAttachment', () {
    test(
      'attachmentFileNameFromUrl and mimeTypeFromFileName derive metadata',
      () {
        expect(
          attachmentFileNameFromUrl(
            'https://img.nga.cn/attachments/mon_202612/18/7nQ64-dom1Zo.mp3',
          ),
          '7nQ64-dom1Zo.mp3',
        );
        expect(
          attachmentFileNameFromUrl(
            'https://img.nga.cn/attachments/mon_202612/18/a.zip',
            preferredName: '../bad:name?.zip',
          ),
          '_bad_name_.zip',
        );
        expect(attachmentFileNameFromUrl('https://a.com/'), 'nga_attachment');
        expect(mimeTypeFromFileName('7nQ64-dom1Zo.mp3'), 'audio/mpeg');
        expect(mimeTypeFromFileName('7nQ64-5hkwK0.zip'), 'application/zip');
        expect(mimeTypeFromFileName('unknown.bin'), 'application/octet-stream');
      },
    );

    test(
      'downloads raw bytes and passes fileName and mimeType to saver',
      () async {
        final sampleBytes = Uint8List.fromList([0x49, 0x44, 0x33, 0x03]);
        String? savedFileName;
        String? savedMimeType;
        Uint8List? savedBytes;

        final repository = ResourceDataRepository(
          Dio(),
          downloadBytes: (_) async => sampleBytes,
          saveAttachmentBytes:
              ({
                required fileName,
                required mimeType,
                required loadBytes,
              }) async {
                savedFileName = fileName;
                savedMimeType = mimeType;
                savedBytes = await loadBytes();
                return '已保存到下载目录：$fileName';
              },
        );

        final result = await repository.downloadAttachment(
          'https://img.nga.cn/attachments/mon_202612/18/7nQ64-dom1Zo.mp3',
        );

        expect(result, '已保存到下载目录：7nQ64-dom1Zo.mp3');
        expect(savedFileName, '7nQ64-dom1Zo.mp3');
        expect(savedMimeType, 'audio/mpeg');
        expect(savedBytes, sampleBytes);
      },
    );

    test(
      'returns null without downloading when user cancels save dialog',
      () async {
        var downloads = 0;
        final repository = ResourceDataRepository(
          Dio(),
          downloadBytes: (_) async {
            downloads++;
            return _gifBytes;
          },
          saveAttachmentBytes: ({
            required fileName,
            required mimeType,
            required loadBytes,
          }) async => null,
        );

        final result = await repository.downloadAttachment(
          'https://img.nga.cn/attachments/mon_202612/18/7nQ64-5hkwK0.zip',
        );

        expect(result, isNull);
        expect(downloads, 0);
      },
    );

    test(
      'throws DownloadAttachmentException on empty download or Dio error',
      () async {
        final emptyRepo = ResourceDataRepository(
          Dio(),
          downloadBytes: (_) async => Uint8List(0),
          saveAttachmentBytes:
              ({
                required fileName,
                required mimeType,
                required loadBytes,
              }) async {
                await loadBytes();
                return 'ok';
              },
        );
        await expectLater(
          emptyRepo.downloadAttachment(
            'https://img.nga.cn/attachments/mon_202612/18/7nQ64-5hkwK0.zip',
          ),
          throwsA(
            isA<DownloadAttachmentException>().having(
              (e) => e.message,
              'message',
              '附件下载失败',
            ),
          ),
        );

        final dioErrorRepo = ResourceDataRepository(
          Dio(),
          downloadBytes: (url) async => throw DioException(
            requestOptions: RequestOptions(path: url),
            error: '网络错误，请稍候重试。',
          ),
          saveAttachmentBytes:
              ({
                required fileName,
                required mimeType,
                required loadBytes,
              }) async {
                await loadBytes();
                return 'ok';
              },
        );
        await expectLater(
          dioErrorRepo.downloadAttachment(
            'https://img.nga.cn/attachments/mon_202612/18/7nQ64-5hkwK0.zip',
          ),
          throwsA(
            isA<DownloadAttachmentException>().having(
              (e) => e.message,
              'message',
              '网络错误，请稍候重试。',
            ),
          ),
        );
      },
    );

    test(
      'reuses cached audio file without network download when cache hits',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'fnga_audio_export_test_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final destPath = '${tempDir.path}/cached_bgm.mp3';

        final originalSelector = FileSelectorPlatform.instance;
        FileSelectorPlatform.instance = _FakeFileSelector(destPath);
        addTearDown(() => FileSelectorPlatform.instance = originalSelector);

        var networkRequests = 0;
        final dio = Dio()
          ..httpClientAdapter = _BytesAdapter(Uint8List.fromList([1, 2, 3]));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              networkRequests++;
              handler.next(options);
            },
          ),
        );

        final cachedBytes = Uint8List.fromList([0x49, 0x44, 0x33, 0x03, 0x00]);
        final repository = ResourceDataRepository(
          dio,
          exportCachedMediaFile: (url, targetPath) async {
            await File(targetPath).writeAsBytes(cachedBytes, flush: true);
            return true;
          },
        );

        final result = await repository.downloadAttachment(
          'https://img.nga.cn/attachments/mon_202612/18/cached_bgm.mp3',
        );
        expect(result, '已保存：cached_bgm.mp3');
        expect(networkRequests, 0);
        expect(await File(destPath).readAsBytes(), cachedBytes);
      },
      skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux),
    );

    test('falls back to Dio download when audio cache export misses', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'fnga_audio_miss_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final destPath = '${tempDir.path}/miss_bgm.mp3';

      final originalSelector = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _FakeFileSelector(destPath);
      addTearDown(() => FileSelectorPlatform.instance = originalSelector);

      final networkBytes = Uint8List.fromList([0xFF, 0xFB, 0x90, 0x64]);
      final dio = Dio()..httpClientAdapter = _BytesAdapter(networkBytes);
      var exportAttempted = false;
      final repository = ResourceDataRepository(
        dio,
        exportCachedMediaFile: (url, targetPath) async {
          exportAttempted = true;
          return false;
        },
      );

      final result = await repository.downloadAttachment(
        'https://img.nga.cn/attachments/mon_202612/18/miss_bgm.mp3',
      );
      expect(exportAttempted, isTrue);
      expect(result, '已保存：miss_bgm.mp3');
      expect(await File(destPath).readAsBytes(), networkBytes);
    }, skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux));

    test(
      'reuses cached video file without network download when cache hits',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'fnga_video_export_test_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final destPath = '${tempDir.path}/cached_clip.mp4';

        final originalSelector = FileSelectorPlatform.instance;
        FileSelectorPlatform.instance = _FakeFileSelector(destPath);
        addTearDown(() => FileSelectorPlatform.instance = originalSelector);

        var networkRequests = 0;
        final dio = Dio()
          ..httpClientAdapter = _BytesAdapter(Uint8List.fromList([1, 2, 3]));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              networkRequests++;
              handler.next(options);
            },
          ),
        );

        final cachedVideoBytes = Uint8List.fromList([
          0x00,
          0x00,
          0x00,
          0x18,
          0x66,
          0x74,
          0x79,
          0x70,
        ]);
        final repository = ResourceDataRepository(
          dio,
          exportCachedMediaFile: (url, targetPath) async {
            await File(targetPath).writeAsBytes(cachedVideoBytes, flush: true);
            return true;
          },
        );

        final result = await repository.downloadAttachment(
          'https://img.nga.cn/attachments/mon_202612/18/cached_clip.mp4',
        );
        expect(result, '已保存：cached_clip.mp4');
        expect(networkRequests, 0);
        expect(await File(destPath).readAsBytes(), cachedVideoBytes);
      },
      skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux),
    );

    test('reuses cached video file matched by preferred fileName when url lacks extension', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'fnga_video_name_export_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final destPath = '${tempDir.path}/clip.webm';

      final originalSelector = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _FakeFileSelector(destPath);
      addTearDown(() => FileSelectorPlatform.instance = originalSelector);

      var networkRequests = 0;
      final dio = Dio()
        ..httpClientAdapter = _BytesAdapter(Uint8List.fromList([1, 2, 3]));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            networkRequests++;
            handler.next(options);
          },
        ),
      );

      final cachedVideoBytes = Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3]);
      final repository = ResourceDataRepository(
        dio,
        exportCachedMediaFile: (url, targetPath) async {
          await File(targetPath).writeAsBytes(cachedVideoBytes, flush: true);
          return true;
        },
      );

      final result = await repository.downloadAttachment(
        'https://img.nga.cn/attach_download?id=42',
        fileName: 'clip.webm',
      );
      expect(result, '已保存：clip.webm');
      expect(networkRequests, 0);
      expect(await File(destPath).readAsBytes(), cachedVideoBytes);
    }, skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux));

    test('falls back to Dio download when video cache export misses', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'fnga_video_miss_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final destPath = '${tempDir.path}/miss_clip.mp4';

      final originalSelector = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _FakeFileSelector(destPath);
      addTearDown(() => FileSelectorPlatform.instance = originalSelector);

      final networkBytes = Uint8List.fromList([0x00, 0x00, 0x00, 0x20]);
      final dio = Dio()..httpClientAdapter = _BytesAdapter(networkBytes);
      var exportAttempted = false;
      final repository = ResourceDataRepository(
        dio,
        exportCachedMediaFile: (url, targetPath) async {
          exportAttempted = true;
          return false;
        },
      );

      final result = await repository.downloadAttachment(
        'https://img.nga.cn/attachments/mon_202612/18/miss_clip.mp4',
      );
      expect(exportAttempted, isTrue);
      expect(result, '已保存：miss_clip.mp4');
      expect(await File(destPath).readAsBytes(), networkBytes);
    }, skip: !(Platform.isMacOS || Platform.isWindows || Platform.isLinux));
  });
}
