import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/plugins/gallery_saver.dart';

const _galleryChannel = MethodChannel(
  'io.github.loshine.flutternga.gallery_saver/plugin',
);
const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tempDirectory;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('gallery_saver_test');
    messenger.setMockMethodCallHandler(
      _pathChannel,
      (_) async => tempDirectory.path,
    );
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(_pathChannel, null);
    messenger.setMockMethodCallHandler(_galleryChannel, null);
    await tempDirectory.delete(recursive: true);
  });

  test('imageExtensionFromBytes 按文件头识别格式', () {
    Uint8List bytes(String value) => latin1.encode(value);

    expect(imageExtensionFromBytes(bytes('\x89PNG\r\n')), 'png');
    expect(imageExtensionFromBytes(bytes('GIF89a')), 'gif');
    expect(imageExtensionFromBytes(bytes('RIFF\x00\x00\x00\x00WEBP')), 'webp');
    expect(imageExtensionFromBytes(bytes('BM\x00')), 'bmp');
    expect(imageExtensionFromBytes(bytes('\xFF\xD8\xFF')), 'jpg');
    expect(imageExtensionFromBytes(Uint8List(0)), 'jpg');
  });

  test('把原始字节写入临时文件交给原生端，结束后清理', () async {
    final bytes = latin1.encode('GIF89a-data');
    for (final saved in [true, false]) {
      late Map<Object?, Object?> arguments;
      late List<int> written;
      messenger.setMockMethodCallHandler(_galleryChannel, (call) async {
        expect(call.method, 'save');
        arguments = call.arguments as Map<Object?, Object?>;
        written = File(arguments['path']! as String).readAsBytesSync();
        return saved;
      });

      expect(await GallerySaver.save(bytes, name: 'abc'), saved);
      expect(arguments['title'], 'abc');
      expect(arguments['extension'], 'gif');
      expect(arguments['path'], endsWith('abc.gif'));
      expect(written, bytes);
      expect(tempDirectory.listSync(), isEmpty);
    }
  });

  test('原生端报错时抛出异常并清理临时文件', () async {
    messenger.setMockMethodCallHandler(
      _galleryChannel,
      (_) async => throw PlatformException(code: '14000011'),
    );

    await expectLater(
      GallerySaver.save(Uint8List(1), name: 'abc'),
      throwsA(isA<PlatformException>()),
    );
    expect(tempDirectory.listSync(), isEmpty);
  });
}
