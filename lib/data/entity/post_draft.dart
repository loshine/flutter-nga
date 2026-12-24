/// NGA `post.php` 支持的发帖 / 回帖 / 引用 / 编辑操作类型。
enum PostAction {
  newTopic('new'),
  reply('reply'),
  quote('quote'),
  modify('modify');

  const PostAction(this.value);

  final String value;

  static PostAction? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final action in values) {
      if (action.value == raw) return action;
    }
    return null;
  }

  /// 未显式指定操作类型时，按是否存在 `tid` 推导为回帖或发新帖。
  static PostAction resolve(PostAction? action, {int? tid}) =>
      action ?? (tid != null ? PostAction.reply : PostAction.newTopic);
}

/// `GET post.php?__output=8&action=...` 返回的编辑器初始数据。
class PostDraft {
  const PostDraft({
    this.subject = '',
    this.content = '',
    this.fid,
    this.auth,
    this.modifyAppend = false,
    this.hidden = false,
    this.isModerator = false,
    this.questions = const [],
  });

  final String subject;
  final String content;
  final int? fid;
  final String? auth;

  /// 帖子超过修改时限时为 true，提交的内容会追加至原帖末尾。
  final bool modifyAppend;

  /// 编辑的帖子当前是否隐藏（仅版主可见）。
  final bool hidden;

  /// 当前账号是否为所在版块的版主。
  final bool isModerator;

  /// 主题问答模板（`[template=chartqa]`）指定的问题。
  final List<String> questions;
}
