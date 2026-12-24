/// 发帖选项，默认值表示不提交对应参数。
class PostOptions {
  const PostOptions({
    this.hidden,
    this.selfReply = false,
    this.replyOnce = false,
    this.replyAnonymous = false,
  });

  /// 隐藏内容，仅版主可见；`null` 表示保持原状。
  final bool? hidden;

  /// 只有作者和版主可回复，仅发新主题时有效。
  final bool selfReply;

  /// 2000 个回复之内，除主题发布人之外的用户只能回复一次，仅发新主题时有效。
  final bool replyOnce;

  /// 主题的所有回复自动匿名，仅版主发新主题时有效。
  final bool replyAnonymous;

  bool get isDefault =>
      hidden == null && !selfReply && !replyOnce && !replyAnonymous;
}
