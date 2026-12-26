# 发帖编辑器

代码在 `lib/ui/page/publish/`、`lib/ui/widget/font_style_widget.dart`。

## 格式面板与表单

- 格式面板的按钮与网页版编辑器一致，来源是 `js_bbscode_core.js` 的 `ubbcode.codeHelpCommon` 和 `ngabbs/nga_classic/js_bbscode_smiles.js` 的 `ubbcode.codeHelpSpecial`，在 `FontStyleWidget._actions` 中增删。上标、下标不在这两张表里，来自可视化编辑器（`common_res/ubbeditor/config.js` 的 `toolbar`）。
- 列表表单按行首缩进生成嵌套列表，最多 6 层，更深的层级网页版解析不了、会残留标签。
- 需要填参数的标签用 `BbcodeFormDialog`，代码生成与校验写在 `utils/bbcode_builder.dart`（纯函数，返回 `code` 或 `error`）。
- 选中文字填进表单时，结果替换选区；没有用到时插在选区之后，不能覆盖用户选中的内容。
- 暗黑 3 人物信息生成的是 `[url]…#armory[/url]`，App 内与 `[cnd3armory]` 一样显示为人物卡片。

## 提交与发帖选项

- 提交时 `mention` 字段带上正文里 `[@用户]` 的用户名（Tab 分隔，去重后最多 5 个），与网页版 `js_postfunc_v2.js` 一致。
- 发帖选项（`publish_options_dialog.dart`）与网页版 `js_postfunc_v2.js` 的 `genForm` 一致，字段见 `PostOptions`：`hidden` 传 1 隐藏、2 取消隐藏，未改动时不传；「每个用户只能回复一次」走 `tpic_misc_bit1`（拼写与网页版一致）。「回复自动匿名」只对版主显示（接口的 `if_moderator`）；发新主题和普通回帖没有预取数据，打开选项时才查询。
- 主题的问答模板在 `__T.post_misc_var[18]`，回答由 `buildAnswerTemplate` 附在正文末尾，引用回复不提供（与网页版一致）。
- 网页版的合集主题（`stid=-1`）和「发送动态给关注我的人」（`post_opt`）未实现：权限只在网页内联的 `__GP` 里，接口没有返回。

## Markdown 模式与预览

- Markdown 模式在提交和预览时由 `utils/markdown_to_bbcode.dart` 把正文转换为 BBCode（网页版不渲染 Markdown）；编辑框始终保存原文，长度校验按转换后的内容计算。编辑旧帖时默认关闭，且不改动记住的选择（`PrefsKeys.publishMarkdownEnabled`）。
- 转换前先用 `_protectRegex` 把 BBCode 换成占位符：`_verbatimTags` 连同内容保留，`_blockTags` / `_inlineTags` 只保留标签。解析器新增支持的标签要同步加入，否则标签附近的 `*`、`_`、`(` 会被当成 Markdown。
- 与标准 Markdown 有意不同：单个换行与连续空行保留；引用后没有 `>` 的行不并入引用；`**注意：**这里` 生效；单个 `~`、不从 1 开始的编号、`[狗头](手动)`、下划线式标题、缩进代码块和任务列表的 `[ ]` / `[x]` 不转换；NGA 没有行内代码标签，同一行内成对的反引号连同内容原样保留（里面的 BBCode 仍生效）。转义的标签（`\[b\]`）在 `[` 后插入零宽空格显示原文；代码块里的 `[/code]` 插入普通空格，因为网页版会把代码块里的零宽空格显示成 `&#8203;`。
- 预览（`publish_preview_page.dart`）与帖子详情共用 `NgaHtmlContentWidget`；宽屏用对话框，窄屏用独立页面。
