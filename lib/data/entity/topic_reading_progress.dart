import 'package:flutter_nga/utils/json_cast.dart';

/// 单个主题的本地自动阅读进度（按 `tid` 唯一存储）。
class TopicReadingProgress {
  const TopicReadingProgress({
    required this.tid,
    required this.page,
    this.lou,
    this.pid,
    required this.updatedAt,
  });

  final int tid;

  /// 上次阅读的 1-based 页码。
  final int page;

  /// 上次阅读到的楼层号（可选，刚翻页尚未定位到具体楼层时可为空）。
  final int? lou;

  /// 上次阅读楼层的 pid（可选，优先用于精确定位，抗吞楼/删楼）。
  final int? pid;

  /// 最后更新时间戳（毫秒）。
  final int updatedAt;

  /// 是否有实际续读价值（停在第 1 页 0 楼时不打扰用户）。
  bool get hasResumablePosition => page > 1 || (lou != null && lou! > 0);

  /// 用于历史列表与续读提示条的简洁文案，例如 `第 5 页 · #88 楼`。
  String get summaryLabel {
    if (lou != null && lou! > 0) {
      return '第 $page 页 · #$lou 楼';
    }
    return '第 $page 页';
  }

  TopicReadingProgress copyWith({
    int? page,
    int? lou,
    bool clearLou = false,
    int? pid,
    bool clearPid = false,
    int? updatedAt,
  }) {
    return TopicReadingProgress(
      tid: tid,
      page: page ?? this.page,
      lou: clearLou ? null : (lou ?? this.lou),
      pid: clearPid ? null : (pid ?? this.pid),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'tid': tid,
      'page': page,
      'lou': lou,
      'pid': pid,
      'updatedAt': updatedAt,
    };
  }

  factory TopicReadingProgress.fromJson(int tid, Map map) {
    final parsedPage = asJsonInt(map['page']) ?? 1;
    final parsedLou = asJsonInt(map['lou']);
    final parsedPid = asJsonInt(map['pid']);
    final parsedUpdatedAt = asJsonInt(map['updatedAt']) ?? 0;
    return TopicReadingProgress(
      tid: asJsonInt(map['tid']) ?? tid,
      page: parsedPage < 1 ? 1 : parsedPage,
      lou: parsedLou != null && parsedLou >= 0 ? parsedLou : null,
      pid: parsedPid != null && parsedPid > 0 ? parsedPid : null,
      updatedAt: parsedUpdatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TopicReadingProgress &&
          other.tid == tid &&
          other.page == page &&
          other.lou == lou &&
          other.pid == pid &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(tid, page, lou, pid, updatedAt);
}
