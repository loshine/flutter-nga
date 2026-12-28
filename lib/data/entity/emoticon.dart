/// 表情实体类
class Emoticon {
  const Emoticon({
    required this.content,
    required this.url,
    required this.height,
    required this.descent,
    this.darkAsset,
  });

  final String content;
  final String url;

  /// 图片原始高度（逻辑像素）。网页版不限制表情尺寸，按原图显示，这里与之对齐。
  final double height;

  /// 图片底边低于文字基线的距离，对应网页的 CSS `vertical-align: -descent`。
  final double descent;

  /// 深色模式专用贴纸资源的本地路径（仅透明底纯黑线稿分组：AC 娘、新 AC 娘、外域三人组）。
  final String? darkAsset;
}

/// 表情包实体类
class EmoticonGroup {
  const EmoticonGroup(this.name, this.expressionList);

  final String name;
  final List<Emoticon> expressionList;
}
