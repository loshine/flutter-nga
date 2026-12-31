# 内容解析

代码在 `lib/utils/parser/content_parser.dart`。NGA 帖子使用 UBB 标签，`NgaContentParser.parse()` 将其转为 HTML：

`_decodeContent → LesserNuke → (Reply to 展开) → ReplyParser → DiceParser → Crypt → Template → RandomBlock → Game → Album → Table → Headline → Content → Emoticon → Dictionary → UnsupportedTagFallback`

## 通用规则

- 标签规则以网页版 `js_bbscode_core.js`（`img4.nga.cn/common_res/`，GB18030 编码）为准，对照用例在 `test/utils/parser/web_parity_test.dart`；网页版没有的标签（如 `[noimg]`）按未知标签显示原文。
- `_CryptParser`（楼层参数）、`_GameParser`（楼层作者、`noImg`）和 `_DictionaryParser`（取回注释里的代码块）每次新建；其余 Parser 无状态，复用 static 实例（`_ContentParser` 按 `noImg` 分两个）。
- 用户输入的 `<` / `>`（`&lt;` / `&gt;`）由 `_decodeContent` 换成占位符，解码后仍形如 `&lt;` 的原文（接口里是 `&amp;lt;`）其 `&` 也换成占位符，解析完再由 `_restoreMarks` 还原为转义文字；新增按字面处理正文的代码（如拼 URL）要先用 `_unmark` 换回真实字符。
- `[code]` 由 `_CodeBlocks` 在 ReplyParser 之前取出并换成占位符，全部解析完再放回，代码内容不经过任何 Parser。
- 正文不可信，标签正则不能每个开始标签都扫到正文末尾：成对的标签用 `_GameParser._replacePaired()` 扫描一遍；也不要以 `\s*` 开头，长空白会很慢。
- 结果缓存最多 256 条，key 含 dice 参数、`noImg` 和引用缓存摘要；新增影响输出的参数时必须同步加入 cache key。

## 各标签

- `[tid]` 主题链接后面输出 `<nga_topic_button>`（网页版的「T」），点击弹窗显示主楼；网页版在 `[pid]` 后面也有「R」，App 里点回复链接本来就弹窗，不另加。
- `[url]` 指向 B 站投稿时后面输出 `<nga_bilibili_button>`，`[flash]` / `[media]` 指向 B 站投稿时输出 `<nga_bilibili>`，见 [html-rendering.md](html-rendering.md)。
- 有意与网页版不同：`[B 站]`、`[size M]` 这类空格后带内容的写法，没有对应闭标签时按原文显示（网页版会吞掉文字并让样式延续到末尾）。
- `[l]` / `[r]` 输出 `<nga_float>`，解析的最后一步由 `float_groups.dart` 的 `groupNgaFloats()` 把它与环绕的内容包进 `<nga_floats>`（一行一个 `<div>`），遇到标题、分隔线、表格或父元素结束为止；有浮动的正文会重新序列化，属性变成双引号、`<br/>` 变成 `<br>`。
- 文字颜色取网页版样式表的值（`_webTextColors`），底色仍用 CSS 颜色名。
- Dice 需要 `authorId + tid + pid` 生成确定性伪随机结果，只有三者齐全时才执行。
- `quoteBodyByPid`（由 `buildQuoteBodyCache` 从同页楼层构建）用于把「Reply to」展开为带原文的引用。
- 表情映射在首次解析时从 `Data().emoticonRepository` 延迟加载；表情数据（`expression_repository.dart`）取自 NGA 网页版 `js_bbscode_core.js` 的 `ubbcode.smiles`，增删表情以官方表为准。
- `[crypt]` 的密文以十六进制放进 `<nga_crypt data>`，由渲染层输入密码后用 `nga_crypt.dart`（网页版 RC4 + 自定义转义）解密，明文再走一遍 `parse()`。

游戏相关标签见 [game-cards.md](game-cards.md)。
