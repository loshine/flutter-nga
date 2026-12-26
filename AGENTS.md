# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

> Flutter 开发的 NGA (艾泽拉斯国家地理) 论坛客户端。

## 环境准备

通过 [mise](https://mise.jdx.dev) 安装 `.tool-versions` 固定的 Flutter SDK，当前版本为 3.50.0。

```bash
mise install
```

默认分支为 `main`。鸿蒙（OHOS）适配在 `feature/ohos` 分支维护，`main` 不包含 `ohos/` 目录和原生登录插件。

## 构建与测试

```bash
mise exec -- flutter pub get
mise exec -- flutter analyze
mise exec -- flutter test                                    # 全部测试
mise exec -- flutter test test/utils/json_cast_test.dart     # 单个文件
mise exec -- flutter test --name "Substring test"            # 按名称匹配
mise exec -- flutter build apk
mise exec -- flutter build ios --no-codesign
```

Android 构建（详见 README）：
- Gradle 通过 Foojay 自动下载 Java 21 作为构建 JVM，启动 Wrapper 只需 Java 17+；应用字节码目标为 Java 17。
- `android.newDsl=false` 是 Flutter 3.47 所需，不要移除。
- `android.builtInKotlin=true` 下 app 不 apply Kotlin 插件，但 `settings.gradle.kts` 中的 `org.jetbrains.kotlin.android` 声明仍用于锁定 KGP 版本，删除会回落到 AGP 内置版本。
- Release 的 R8 混淆与资源压缩由 Flutter Gradle 插件自动开启，工程不维护 `proguard-rules.pro`，依赖插件与 AndroidX 自带的 consumer rules。新增需要反射 / JNI 按名访问的原生代码时，再创建 `android/app/proguard-rules.pro`（Flutter 插件会自动引用），改完需在设备上实测 release 包。
- `AndroidManifest.xml` 中的 `flutterEmbedding=2` meta-data 是 Flutter 工具识别 v2 embedding 的依据，不要删除。
- 签名读取 `android/key.properties`（参考 `key.example.properties`），缺失时 Release 回退 debug 签名。

iOS 构建（最低 iOS 15.0）：
- 插件依赖由 Swift Package Manager 管理（Flutter 3.50 默认开启，无需配置）。`flutter build ios` / `flutter run` 会生成 `ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage` 并被 Xcode 工程引用；ephemeral 目录不入库。
- 原生单元测试在 `ios/RunnerTests/`（Swift Testing，以 Runner.app 为 `TEST_HOST`），已加入 Runner scheme 的 Test。先 `mise exec -- flutter build ios --simulator --debug` 生成 SPM 包，再运行 `xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,name=<机型>'`。

macOS 构建：
- `macos/Runner/Info.plist` 中临时设置 `FLTEnableImpeller=false` 以规避 Flutter 3.50.0 在 macOS 上拖动/缩放窗口触发的 Impeller Metal 纹理尺寸失同步崩溃（`flutter/flutter#185394`）；项目升级到包含 `#192522` 修复的 Flutter 版本后可移除该开关。

## 核心架构

### Data() 单例（lib/data/data.dart）

全局数据入口，持有 Dio、Sembast Database 和所有 Repository（由 `data/core/data_repositories.dart` 装配）。访问任何属性前必须 `await Data().init()`，否则抛 `StateError`。
`DataConfigService` 管理运行时可切换的 baseUrl / UserAgent，变更通过 listener 自动同步到 Dio。

### 网络层（lib/data/core/nga_dio_configurator.dart）

- 请求拦截器从默认账号注入 Cookie（uid + cid）。
- 服务端返回 GBK，`responseType` 为 bytes，在响应拦截器用 `utils/code_utils.dart` 的 `ngaGbk`（`enough_convert`）统一解码为 Dart 字符串。
- JSON 响应若含 `data` 字段会被自动解包；服务端错误在拦截器里转为 `DioException`。
- 网络请求的 baseUrl 通过 `Data().baseUrl` / `Data().domain` 动态获取，不要写死域名。
- 图床地址统一使用 `data/core/nga_domains.dart` 的 `ngaImageOrigin`（附件、头像）/ `ngaImage4Origin`（表情、勋章、版块图标）/ `ngaAttachmentBase`。旧图床 `img(4).nga.178.com`、`img(4).ngacn.cc` 已失效，正文和接口返回中出现的旧地址经 `normalizeNgaImageUrl()` 改写，新增图片入口时也要调用。
- 帖子收藏统一走 `topic_favor_v2` 并传真实收藏夹 id（`favouriteFolderListProvider` 提供列表，默认夹带 `default` 标记）。不要用旧版 `topic_favor` 或 `favor=1` 读写收藏：账号有多个收藏夹时，它们指向的不一定是默认夹。`del` 在帖子不在该夹时也返回「操作成功」；收藏的是单条回复时 `tidarray` 要传 `tid_pid`，只传 `tid` 同样提示成功但不会移除。新建收藏夹只能在 `add` 时传 `folder=-1`，服务端有时会把新夹设为默认，需核对后用 `modify_folder` 改回；`modify_folder` 的 `opt`（1 公开、2 默认）是整体覆盖的，不能漏传公开位或默认位（漏传默认位、删除默认夹都会让最新建的夹成为默认）；`name` 按 GBK 提交，转义后最多 100 字节，含 Emoji 等 GBK 外字符时返回「操作成功」但不改名。`list_folder` 未登录时返回空列表而不报错。
- 签到（`check_in_repository.dart`、`check_in_provider.dart`）请求 `nuke.php?__lib=check_in&__act=check_in`，`X-User-Agent` 必须是客户端标识，为浏览器标识时返回 `CLIENT ERROR`（`User-Agent` 用浏览器标识不影响）；拦截器会把 `User-Agent` 复制到 `X-User-Agent`，所以固定用 Android 客户端的 UA，不跟随 User-Agent 设置。当天已签过时服务端用 `error` 返回「你今天已经签到了」，按已签到处理，此时没有连续和累计天数。日期按东八区计算，每个账号的记录存在 Sembast 的 `check_in` store；自动签到（默认关闭）由 `HomePage` 在启动、切换账号和回到前台时触发，零点只恢复按钮，不会自动签到。
- 主题列表的 `topic_misc` 由 `utils/topic_misc.dart` 解析（Base64，每段 1 字节类型 + 4 字节数值），类型 1 的标志位以网页版 `js_commonui.js` 的 `topicMiscVar`（标题字体）和 `TMB` 表（主题属性）为准；所有人可见的属性由 `TopicMiscTag` 显示在标题后面，只对版主显示的不显示。含 `67108864`（带图）时接口才返回 `attachs`，第一张图片由 `TopicRowBackground` 显示为列表行右侧的背景；网页版窄屏改为在标题下方显示大图，App 统一用背景。
- `ngaDomainSuffixes` 决定登录 Cookie 的注入范围，仍保留旧域名，与图片加载无关。

### 内容解析管道（lib/utils/parser/content_parser.dart）

NGA 帖子使用 UBB 标签，`NgaContentParser.parse()` 将其转为 HTML：

`_decodeContent → LesserNuke → (Reply to 展开) → ReplyParser → DiceParser → Crypt → Template → RandomBlock → Game → Album → Table → Headline → Content → Emoticon → Dictionary → UnsupportedTagFallback`

- `_CryptParser`（楼层参数）、`_GameParser`（楼层作者、`noImg`）和 `_DictionaryParser`（取回注释里的代码块）每次新建；其余 Parser 无状态，复用 static 实例（`_ContentParser` 按 `noImg` 分两个）。
- 用户输入的 `<` / `>`（`&lt;` / `&gt;`）由 `_decodeContent` 换成占位符，解码后仍形如 `&lt;` 的原文（接口里是 `&amp;lt;`）其 `&` 也换成占位符，解析完再由 `_restoreMarks` 还原为转义文字；新增按字面处理正文的代码（如拼 URL）要先用 `_unmark` 换回真实字符。
- `[code]` 由 `_CodeBlocks` 在 ReplyParser 之前取出并换成占位符，全部解析完再放回，代码内容不经过任何 Parser。
- 标签规则以网页版 `js_bbscode_core.js`（`img4.nga.cn/common_res/`，GB18030 编码）为准，对照用例在 `test/utils/parser/web_parity_test.dart`；网页版没有的标签（如 `[noimg]`）按未知标签显示原文。
- `[tid]` 主题链接后面输出 `<nga_topic_button>`（网页版的「T」），点击弹窗显示主楼；网页版在 `[pid]` 后面也有「R」，App 里点回复链接本来就弹窗，不另加。
- 有意与网页版不同：`[B 站]`、`[size M]` 这类空格后带内容的写法，没有对应闭标签时按原文显示（网页版会吞掉文字并让样式延续到末尾）。
- `_GameParser` 处理游戏相关标签，规则以网页版 `ngabbs/nga_classic/js_bbscode_smiles.js` 和 `js_armory.js` 为准：数据库链接（`[item]`、`[wow,…]`）指向 `db.178.com`，该域名已停止解析，网页版同样打不开；每段最多 5 张角色卡片（所有游戏合计，按出现顺序），多出的只显示名称，深空之眼保留原文；卡组每套最多 60 种牌、每段合计 600 种，超出的保留原文。`noImg` 时角色只显示名称、不请求数据，牌表只有文字。
- 正文不可信，标签正则不能每个开始标签都扫到正文末尾：成对的标签用 `_GameParser._replacePaired()` 扫描一遍；也不要以 `\s*` 开头，长空白会很慢。
- `[l]` / `[r]` 输出 `<nga_float>`，解析的最后一步由 `float_groups.dart` 的 `groupNgaFloats()` 把它与环绕的内容包进 `<nga_floats>`（一行一个 `<div>`），遇到标题、分隔线、表格或父元素结束为止；有浮动的正文会重新序列化，属性变成双引号、`<br/>` 变成 `<br>`。
- 文字颜色取网页版样式表的值（`_webTextColors`），底色仍用 CSS 颜色名。
- Dice 需要 `authorId + tid + pid` 生成确定性伪随机结果，只有三者齐全时才执行。
- `quoteBodyByPid`（由 `buildQuoteBodyCache` 从同页楼层构建）用于把「Reply to」展开为带原文的引用。
- 表情映射在首次解析时从 `Data().emoticonRepository` 延迟加载；表情数据（`expression_repository.dart`）取自 NGA 网页版 `js_bbscode_core.js` 的 `ubbcode.smiles`，增删表情以官方表为准。
- `[crypt]` 的密文以十六进制放进 `<nga_crypt data>`，由渲染层输入密码后用 `nga_crypt.dart`（网页版 RC4 + 自定义转义）解密，明文再走一遍 `parse()`。
- 结果缓存最多 256 条，key 含 dice 参数、`noImg` 和引用缓存摘要；新增影响输出的参数时必须同步加入 cache key。

### 发帖编辑器（lib/ui/page/publish/, lib/ui/widget/font_style_widget.dart）

- 格式面板的按钮与网页版编辑器一致，来源是 `js_bbscode_core.js` 的 `ubbcode.codeHelpCommon` 和 `ngabbs/nga_classic/js_bbscode_smiles.js` 的 `ubbcode.codeHelpSpecial`，在 `FontStyleWidget._actions` 中增删。上标、下标不在这两张表里，来自可视化编辑器（`common_res/ubbeditor/config.js` 的 `toolbar`）。
- 列表表单按行首缩进生成嵌套列表，最多 6 层，更深的层级网页版解析不了、会残留标签。
- 提交时 `mention` 字段带上正文里 `[@用户]` 的用户名（Tab 分隔，去重后最多 5 个），与网页版 `js_postfunc_v2.js` 一致。
- 发帖选项（`publish_options_dialog.dart`）与网页版 `js_postfunc_v2.js` 的 `genForm` 一致，字段见 `PostOptions`：`hidden` 传 1 隐藏、2 取消隐藏，未改动时不传；「每个用户只能回复一次」走 `tpic_misc_bit1`（拼写与网页版一致）。「回复自动匿名」只对版主显示（接口的 `if_moderator`）；发新主题和普通回帖没有预取数据，打开选项时才查询。
- 主题的问答模板在 `__T.post_misc_var[18]`，回答由 `buildAnswerTemplate` 附在正文末尾，引用回复不提供（与网页版一致）。
- 网页版的合集主题（`stid=-1`）和「发送动态给关注我的人」（`post_opt`）未实现：权限只在网页内联的 `__GP` 里，接口没有返回。
- 需要填参数的标签用 `BbcodeFormDialog`，代码生成与校验写在 `utils/bbcode_builder.dart`（纯函数，返回 `code` 或 `error`）。
- 选中文字填进表单时，结果替换选区；没有用到时插在选区之后，不能覆盖用户选中的内容。
- 暗黑 3 人物信息生成的是 `[url]…#armory[/url]`，App 内与 `[cnd3armory]` 一样显示为人物卡片。
- Markdown 模式在提交和预览时由 `utils/markdown_to_bbcode.dart` 把正文转换为 BBCode（网页版不渲染 Markdown）；编辑框始终保存原文，长度校验按转换后的内容计算。编辑旧帖时默认关闭，且不改动记住的选择（`PrefsKeys.publishMarkdownEnabled`）。
- 转换前先用 `_protectRegex` 把 BBCode 换成占位符：`_verbatimTags` 连同内容保留，`_blockTags` / `_inlineTags` 只保留标签。解析器新增支持的标签要同步加入，否则标签附近的 `*`、`_`、`(` 会被当成 Markdown。
- 与标准 Markdown 有意不同：单个换行与连续空行保留；引用后没有 `>` 的行不并入引用；`**注意：**这里` 生效；单个 `~`、不从 1 开始的编号、`[狗头](手动)`、下划线式标题、缩进代码块和任务列表的 `[ ]` / `[x]` 不转换；NGA 没有行内代码标签，同一行内成对的反引号连同内容原样保留（里面的 BBCode 仍生效）。转义的标签（`\[b\]`）在 `[` 后插入零宽空格显示原文；代码块里的 `[/code]` 插入普通空格，因为网页版会把代码块里的零宽空格显示成 `&#8203;`。
- 预览（`publish_preview_page.dart`）与帖子详情共用 `NgaHtmlContentWidget`；宽屏用对话框，窄屏用独立页面。

### HTML 渲染（lib/ui/widget/）

- `NgaHtmlContentWidget` / `NgaHtmlCommentWidget` 通过 `NgaHtml`（`nga_html_extensions.dart`）用 flutter_widget_from_html_core 渲染解析结果；显式使用 `MaterialThemeMode.materialUi`，样式写在 `customStylesBuilder`，颜色取 material_ui 主题，链接经 `onTapUrl` 交给 `Routes.onLinkTap()`。
- 自定义标签在 `NgaHtmlWidgetFactory.parse()` 注册：`nga_quote`、`nga_dice`、`album`、`collapse`、`nga_headline`、`nga_crypt`、`nga_audio`、`nga_video`、`nga_achieve`、`nga_armory`、`nga_hs_deck`、`nga_lor_deck` 用 `BuildOp.onRenderBlock`，`nga_dict` 用 `BuildOp.inline`，`nga_emoticon`、`nga_topic_button` 走 `customWidgetBuilder` + `InlineCustomWidget`；分割线直接输出 `<hr/>`。解析器新增输出标签时需在此处添加渲染，块级标签还要加入 `float_groups.dart` 的 `ngaBlockTags`（复制与摘要也用它）。
- `nga_floats` 由 `nga_float_layout.dart` 排版：Flutter 文字不能绕排，每行整体排在浮动旁边，放不下或反而更高时移到浮动下方；浮动与旁边内容之间留 8 的间距，浮动之间不留；避让按内容的整个高度判断，不能只看起始位置，否则会压到放不进同一行、排在下面的另一个浮动。浮动旁边的引用框和折叠框由 `NgaFloatBackdrop` 把底色、边线画满整行，浮动画在最上层，只有文字避让（网页版同样如此）；引用框里有分隔线或表格时整块排到浮动下方。跨过浮动底边的内容每次布局要量多次，所以最多嵌套 4 层浮动，里面的折叠块也不用 `AnimatedSize`。
- `nga_armory` 由 `nga_armory_card.dart` 渲染，数据来自 NGA 的静态缓存，深空之眼除外（`armory_provider.dart`，读过的在本次运行中保留，失败的下次显示时重试），读不到时只显示服务器和名称。缓存最晚停在 2018 年（守望先锋和坦克世界为 2016 年），App 照常显示并标明日期（网页版只对魔兽世界照常显示，其他游戏的数据过期后提示读取失败）。
- 人物卡片的布局和颜色取自网页版 `js_armory.js`，颜色固定，不随主题变化，公共外观在 `nga_armory_frame.dart`；有固定尺寸部件的卡片和卡组外层包 `ShrinkToWidth`，宽度不够（多层引用、浮动旁边）时整体缩小；网页版的图片地址多已失效，换成官方仍在提供的同一批图片。
  - 魔兽世界（`nga_wow_armory_card.dart`）：缓存有 `profile` 分组（旧，网页版 `proc_v2`）和平铺（`proc_v3`）两种格式，都由 `WowCharacter.fromJson` 解析；图标和头像用 `render.worldofwarcraft.com`。国服新格式没有性别，角色头像也已删除，显示职业图标。标题链接改到现在的官网：国服 `wow.blizzard.cn/worldsoul/armory/#/{服务器英文名}/{角色名}`，外服 `worldofwarcraft.blizzard.com`；暗黑 3 国服官网没有人物页，不加链接。
  - 暗黑 3（`nga_d3_armory_card.dart`，网页版 `d3armory.proc`）：图标用 `assets.diablo3.blizzard.com`，网页版用的 `media.blizzard.com` 不支持 https。
  - 守望先锋（`nga_ow_armory_card.dart`，网页版 `owarmory.proc`）：图片地址仍有效；与网页版一样从时长前三的英雄里随机显示一个，选中的记在当前页面的 `PageStorage`，滚动时不变；链接保留网页版的 `ow.766.com`，该网站已停止服务。
  - 坦克世界（`nga_wot_armory_card.dart`，网页版 `wotArmory.proc`）：坦克图标的编号对照表在 `wot_tank_icons.dart`；查不到的玩家在缓存里是各项为空的记录，按没有数据处理。标题链接到国服官网 `wotgame.cn` 的昵称搜索，缓存里的账号编号已失效。
  - 战舰少女（`nga_jn_armory_card.dart`，网页版 `jnArmory.proc`）：标签参数是服务器编号和玩家编号；游戏旧服 2016 年停运，没有找到实际使用过标签的帖子，数据格式由网页版代码推出，未用真实玩家数据验证。舰娘图片在 `cache_jn_res`，部分编号没有缓存。网页版自己的图片地址拼接有错，即使数据没过期也显示不出来。
  - 深空之眼 `[skzy-armory-密钥]`（`nga_skzy_armory_card.dart`，网页版 `js_bbscode_smiles.js` 的 `ubbcode.skzyArmory`）：实时请求 `nuke.php?__lib=auth_ys4fun`，不需要登录，但参数必须用 POST 提交并带 Referer。数据由楼层作者的用户编号决定（密钥服务端不校验），解析时要传 `authorId`，否则保留原文。背景图在 `ngabbs/nga_classic/skzy_w_bg*`，网页版误写成 `127.0.0.1` 而显示不出来。网页版在宽度不足 500 时只显示标签原文，App 改为上下两段。
- `[hsdeck]` 由 `nga_hs_deck_card.dart` 渲染（`<nga_hs_deck cards>`，数据全在标签里，见 `hs_deck.dart`），布局和颜色取自网页版 `js_bbscode_smiles.js` 与 `css_default.css`，颜色固定。网页版因新版解析核心把换行换成 `\x07`，现在只显示第一张牌，App 显示整套卡组；费用写成 `NaN` 的是 0 费牌，网页版会漏掉。网页版固定三列，App 按宽度分一到三列。卡牌图片原地址 `img.db.178.com` 已失效，换成 `art.hearthstonejson.com` 的插画（第三方站点），按卡面上的位置裁剪；卡牌和卡组模拟的链接保留 `db.178.com`。
- `[lordeck]` 由 `nga_lor_deck_card.dart` 渲染（`<nga_lor_deck code>`，解码见 `lor_deck.dart`），规则取自网页版 `ngabbs/nga_classic/js_lor_deck.js`：英雄、随从、法术各一列，宽度不够时排成一列；卡牌图片在 NGA 的 `proxy/cache_attach/lordeck`。卡牌表 `lor_cards.dart` 与网页版一样只到第 3 个系列，代码有误或有不认识的牌时网页版什么都不显示，App 保留标签原文。
- 两种卡组共用 `nga_deck_frame.dart` 的外观、行和牌表排版（`NgaFlowDeckGrid` 连续分列，`NgaGroupedDeckGrid` 按组分列）。
- `nga_achieve` 使用网页版的成就框图片，颜色固定，不随主题变化。
- `[code]` 由 `nga_code_block.dart` 渲染（解析器把语言名放进 `<pre data-lang>`），自带标题栏、复制和横向滚动，不走 fwfh 的 `<pre>`；在表格里要求的宽度有上限，长代码不会挤窄旁边的列；标题栏不参与正文选择。
- `[album]` 由 `nga_album.dart` 渲染：两张及以上的图片在 `_prepareAlbum` 中从正文移到网格，其余内容留在网格上方；格子用 `resolveNgaThumbUrl()` 的缩略图（与网页版封面一致，失败退回原图），点开后经 `Routes.openAlbumPreview` 在大图页内连续翻看。
- 表格单元格会用无限宽度测量内容：要占满整行的块级标签用 `_fullWidthBlock()` 注册（自动包一层 `FiniteWidth`），也不要在里面用 `LayoutBuilder` / `GridView`（不支持自然尺寸查询）和 `AnimatedSize`（单元格每次按两种宽度排版，动画会不断重启）。
- 用户签名由 `reply_signature.dart` 显示在楼层附件之后，受「显示用户签名」控制（默认关闭，网页版默认开启）。显示条件与网页版 `js_read.js` 的 `postDisp` 一致：`yz < 0` 的账号不显示，自己的楼层总是显示，其他人要求发帖数和正文最外层文字（不计引用、加粗等标签里的）都超过 20；匿名、贴条和被屏蔽的楼层也不显示。高度超过 300 时折叠，用按钮展开（网页版是双击）。解析时传 `isSignature: true`，`.gif` 换成点击后加载的按钮。
- 为与旧版 flutter_html 外观一致：块元素后紧跟的第一个 `<br>` 不占行，`buildAsync` 关闭。
- 表格宽度对齐网页电脑版：默认占满一行，`[table 60]` / `[td20]` 按百分比（解析器输出 `data-width` / `width`），由 `stretched_table.dart` 按内容比例分配列宽；内容放不下时忽略列宽并横向滚动，嵌套表格按内容收缩。
- `HtmlTable` 对每个单元格排版两次，耗时随表格嵌套层数翻倍，所以 `_TableParser` 最多保留 5 层嵌套，更深的表格展开成文字（每行一行，单元格以空格隔开）；网页版没有这个限制。

### 本地设置（lib/data/core/app_preferences.dart）

- 统一通过 `AppPreferences.instance()` 获取 `SharedPreferencesWithCache`，不要再用已弃用的 `SharedPreferences.getInstance()`。
- 所有 key 定义在 `PrefsKeys`，新增 key 必须加入 `PrefsKeys.all`（cache 的 allowList，未列出的 key 读写会抛 `ArgumentError`）。
- 旧 API 数据（`flutter.` 前缀，Android 为 `FlutterSharedPreferences.xml`）在 `main()` 里由 `AppPreferences.ensureMigrated()` 用官方 `migrateLegacySharedPreferencesToSharedPreferencesAsyncIfNecessary` 一次性迁移到新存储（Android 为 DataStore），完成标记 `flutter_nga_legacy_prefs_migrated` 不能改名。`adaptive_theme` 的亮/暗模式 key 只在新存储缺失时才迁移。
- 账号数据在 Sembast（`users` store），不在 prefs 中。
- 测试用 `test/test_utils/preferences.dart` 的 `setUpTestPreferences(legacy:, current:)` 准备内存存储。

### Material UI 迁移

应用代码统一从 `package:material_ui/material_ui.dart` / `package:cupertino_ui/cupertino_ui.dart` 导入，lib 与 test 下均不再使用 `package:flutter/material.dart` 或 `MaterialUiCompatibilityBridge`。

### 路由（lib/utils/route.dart, lib/utils/linkroute/）

- 基于 go_router，`Routes` 定义路由常量（SCREAMING_SNAKE_CASE），提供 `navigateTo()` / `navigateToWithParams()` / `pop()`。
- 帖子内链接点击走 `Routes.onLinkTap()`，由 `LinkRoute` 子类（Topic/User/Reply）按正则匹配站内链接，未匹配的用 url_launcher 打开。

### 状态管理

Riverpod 3.x + flutter_hooks。Provider 全部基于 `Notifier` / `NotifierProvider`（含 `.family` / `.autoDispose`），少量 `FutureProvider`，不使用 legacy 的 `StateProvider`。
页面优先 `HookConsumerWidget` / `ConsumerWidget`，`ref.watch` 监听、`ref.read` 一次性读取。按用户区分的数据（用户主页、主题/回复列表）用以 uid 为参数的 family provider 分桶，避免切换 uid 时串用旧缓存；切换登录账号后需调用相关 Notifier 的 `onAccountChanged()`（如 `favouriteForumListProvider`）刷新。

## 代码风格

- Lint：`package:flutter_lints/flutter.yaml`；analyzer 排除各平台原生目录。关闭了 `constant_identifier_names`，因为路由常量、通知类型、主题掩码、设置枚举值等沿用 SCREAMING_SNAKE_CASE。`mise exec -- flutter analyze` 须保持 0 条问题，不用 `// ignore` 压制（`State` 子类私有时，`createState()` 返回类型写 `State<Xxx>`）。
- 格式：提交前运行 `mise exec -- dart format lib test tool`。
- 导入顺序：`dart:` → 第三方包（含 `material_ui`）→ `package:flutter_nga/`。
- Provider 命名：小驼峰 + `Provider` 后缀。
- Repository：抽象类定义接口，实现类 `XxxDataRepository`，通过 `Data()` 访问。
- Entity：`factory fromJson()` + `toJson()`，字段 `final`；服务端字段类型不稳定时用 `utils/json_cast.dart` 的工具转换。

## CI

- PR 触发 `.github/workflows/check.yml`：
  - `lint` job（仅 ubuntu）：`dart format --output=none --set-exit-if-changed lib test tool` 检查格式，`flutter analyze --no-pub` 要求 0 条问题（info 也会让 job 失败）。新增存放 Dart 源码的目录时，要同步加入格式检查的路径。
  - `check` job：在 ubuntu / windows / macos 上运行 `flutter test --no-pub test/`。
- `build.yml` 在发版相关 PR 中验证 Android（Universal APK、分 ABI APK、AAB）、iOS、macOS（DMG + ZIP）、Windows、Linux 和 Web 构建。iOS 只做无签名编译检查，Web 只在 PR 中提供预览产物。推送版本 tag 时校验 `pubspec.yaml` 版本名，Android job 用 Environment「Android Build」的 `JKS`（base64）/ `STORE_PASSWORD` / `KEY_ALIAS` / `KEY_PASSWORD` 还原签名配置，同时运行 macOS job 打包 DMG 与 ZIP。Release job 上传 Android 签名分 ABI APK（`arm64-v8a` / `armeabi-v7a` / `x86_64`）、Universal APK、AAB 以及 macOS DMG / ZIP。缺少 Android 签名 Secrets 时构建失败。各平台产物和发版步骤见 README「发布新版本」。
