import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/repository/check_in_repository.dart';
import 'package:flutter_nga/data/repository/forum_repository.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/data/repository/resource_repository.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

final forumRepositoryProvider = Provider<ForumRepository>((ref) {
  return Data().forumRepository;
});

final topicRepositoryProvider = Provider<TopicRepository>((ref) {
  return Data().topicRepository;
});

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return Data().userRepository;
});

final checkInRepositoryProvider = Provider<CheckInRepository>((ref) {
  return Data().checkInRepository;
});

final messageRepositoryProvider = Provider<MessageRepository>((ref) {
  return Data().messageRepository;
});

final resourceRepositoryProvider = Provider<ResourceRepository>((ref) {
  return Data().resourceRepository;
});

final readingProgressRepositoryProvider = Provider<ReadingProgressRepository>((
  ref,
) {
  return Data().readingProgressRepository;
});

/// 返回当前可用的本地进度/书签仓储。
///
/// 生产环境在 `Data().init()` 后总有值；在未初始化 `Data()` 且未显式覆写
/// [readingProgressRepositoryProvider] 的隔离 Widget 测试中返回 `null`，
/// 避免用通配 catch 吞掉真实的运行期异常。
final readingProgressRepositoryOrNullProvider =
    Provider<ReadingProgressRepository?>((ref) {
      try {
        return ref.watch(readingProgressRepositoryProvider);
      } on ProviderException catch (err) {
        if (err.exception is StateError && !Data().isInitialized) return null;
        rethrow;
      } on StateError {
        if (!Data().isInitialized) return null;
        rethrow;
      }
    });
