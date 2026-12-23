import 'package:flutter/foundation.dart';

import 'package:flutter_nga/data/repository/topic_repository.dart';

/// 只实现附件上传的 [TopicRepository]，上传结果由 [onUpload] 决定。
class FakeUploadRepository implements TopicRepository {
  FakeUploadRepository(this.onUpload);

  final Future<Map<String, dynamic>> Function() onUpload;

  @override
  Future<String?> getAuthCode(
    int? fid,
    int? tid,
    String action, {
    int? pid,
  }) async => 'auth';

  @override
  Future<Map<String, dynamic>> uploadAttachment(
    int? fid,
    String? authCode,
    String filePath, {
    String? fileName,
    Uint8List? bytes,
    bool? isImage,
  }) => onUpload();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
