import 'dart:typed_data';

import 'package:dio/dio.dart';

/// 记录请求并按回调返回响应的测试用 [HttpClientAdapter]。
class RecordingHttpClientAdapter implements HttpClientAdapter {
  RecordingHttpClientAdapter([this.responder]);

  final List<RequestOptions> requests = [];
  final ResponseBody Function(RequestOptions options)? responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return responder?.call(options) ??
        ResponseBody.fromString('{"data":{}}', 200);
  }

  @override
  void close({bool force = false}) {}
}
