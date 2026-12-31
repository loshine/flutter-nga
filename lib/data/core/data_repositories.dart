import 'package:dio/dio.dart';
import 'package:sembast/sembast.dart';

import 'package:flutter_nga/data/repository/bilibili_repository.dart';
import 'package:flutter_nga/data/repository/check_in_repository.dart';
import 'package:flutter_nga/data/repository/expression_repository.dart';
import 'package:flutter_nga/data/repository/forum_repository.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/data/repository/resource_repository.dart';
import 'package:flutter_nga/data/repository/topic_detail_fetcher.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/utils/native_player_service.dart';

class DataRepositories {
  DataRepositories({
    required Database database,
    required Dio dio,
    bool Function()? isCustomUserAgent,
  }) {
    userRepository = UserDataRepository(database, dio);
    bilibiliRepository = BilibiliDataRepository(dio);
    checkInRepository = CheckInDataRepository(database, dio);
    emoticonRepository = EmoticonDataRepository();
    forumRepository = ForumDataRepository(
      database,
      dio,
      userRepository.getDefaultUser,
    );
    messageRepository = MessageDataRepository(dio);
    readingProgressRepository = ReadingProgressDataRepository(database);
    resourceRepository = ResourceDataRepository(
      dio,
      exportCachedMediaFile: (url, destPath) => NativePlayerCacheManager
          .instance
          .exportCachedFile(url: url, destPath: destPath),
    );
    topicRepository = TopicDataRepository(
      database,
      dio,
      detailFetcher: TopicDetailFetcher(
        dio,
        isCustomUserAgent: isCustomUserAgent,
      ),
    );
  }

  late final BilibiliRepository bilibiliRepository;
  late final CheckInRepository checkInRepository;
  late final EmoticonRepository emoticonRepository;
  late final ForumRepository forumRepository;
  late final MessageRepository messageRepository;
  late final ReadingProgressRepository readingProgressRepository;
  late final ResourceRepository resourceRepository;
  late final TopicRepository topicRepository;
  late final UserRepository userRepository;
}
