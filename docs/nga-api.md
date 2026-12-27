# NGA 接口约定

网络层在 `lib/data/core/nga_dio_configurator.dart`。以下是服务端行为中不容易从代码看出来的部分。

## 图床与域名

- 图床地址统一使用 `data/core/nga_domains.dart` 的 `ngaImageOrigin`（附件、头像）/ `ngaImage4Origin`（表情、勋章、版块图标）/ `ngaAttachmentBase`。旧图床 `img(4).nga.178.com`、`img(4).ngacn.cc` 已失效，正文和接口返回中出现的旧地址经 `normalizeNgaImageUrl()` 改写，新增图片入口时也要调用。
- `ngaDomainSuffixes` 决定登录 Cookie 的注入范围，仍保留旧域名，与图片加载无关。

## 帖子收藏

- 统一走 `topic_favor_v2` 并传真实收藏夹 id（`favouriteFolderListProvider` 提供列表，默认夹带 `default` 标记）。不要用旧版 `topic_favor` 或 `favor=1` 读写收藏：账号有多个收藏夹时，它们指向的不一定是默认夹。
- `del`：帖子不在该夹时也返回「操作成功」；收藏的是单条回复时 `tidarray` 要传 `tid_pid`，只传 `tid` 同样提示成功但不会移除。
- 新建收藏夹只能在 `add` 时传 `folder=-1`，服务端有时会把新夹设为默认，需核对后用 `modify_folder` 改回。`add` 不能指定名称，自定义名称要在建好后用 `modify_folder` 改；先改回默认夹再改名，并按非默认提交，否则新夹又会成为默认。
- `modify_folder` 的 `opt`（1 公开、2 默认）是整体覆盖的，不能漏传公开位或默认位；漏传默认位、删除默认夹都会让最新建的夹成为默认。
- `modify_folder` 的 `name` 按 GBK 提交，转义后最多 100 字节，含 Emoji 等 GBK 外字符时返回「操作成功」但不改名。
- `list_folder` 未登录时返回空列表而不报错。

## 签到

代码在 `check_in_repository.dart`、`check_in_provider.dart`。

- 请求 `nuke.php?__lib=check_in&__act=check_in`，`X-User-Agent` 必须是客户端标识，为浏览器标识时返回 `CLIENT ERROR`（`User-Agent` 用浏览器标识不影响）。拦截器会把 `User-Agent` 复制到 `X-User-Agent`，所以固定用 Android 客户端的 UA，不跟随 User-Agent 设置。
- 当天已签过时服务端用 `error` 返回「你今天已经签到了」，按已签到处理，此时没有连续和累计天数。
- 日期按东八区计算，每个账号的记录存在 Sembast 的 `check_in` store。
- 自动签到（默认关闭）由 `HomePage` 在启动、切换账号和回到前台时触发，零点只恢复按钮，不会自动签到。

## 未读消息与后台通知

- 未读数用 `nuke.php?__lib=noti&__act=if` 查询，只返回计数。`__act=get_all` 会让服务端清零未读数，只能在用户打开提醒列表时请求，后台检查和角标都不能用。
- Android 的后台通知（默认关闭）由原生的 `UnreadCheckWorker.kt` 用 WorkManager 定时查询，不启动 Flutter 引擎，也不依赖插件。App 界面可见时不查询。
- 后台不能打开 `main.db`：Sembast 只支持单实例写入。`BackgroundNotificationNotifier.sync()` 把当前账号的 Cookie、域名和 User-Agent 另存到原生的 `unread_notifications`，登录、切换账号、退出和修改设置后都要调用；关闭或未登录时会删除。
- 只有未读数超过基线才通知。基线由 App 内刷新未读数和后台检查共同更新，某个账号还没有基线时只记录不通知。
- 点击通知复用深链通道，传 `fnga://notifications` / `fnga://messages`，冷启动时由 `DeepLinkController` 等初始化完成后再跳转。
- 检查间隔最短 15 分钟，息屏、低电量和部分厂商系统会继续推迟，属于系统限制。

## 主题列表的 `topic_misc`

- 由 `utils/topic_misc.dart` 解析（Base64，每段 1 字节类型 + 4 字节数值），类型 1 的标志位以网页版 `js_commonui.js` 的 `topicMiscVar`（标题字体）和 `TMB` 表（主题属性）为准。
- 所有人可见的属性由 `TopicMiscTag` 显示在标题后面，只对版主显示的不显示。
- 含 `67108864`（带图）时接口才返回 `attachs`，第一张图片由 `TopicRowBackground` 显示为列表行右侧的背景；网页版窄屏改为在标题下方显示大图，App 统一用背景。

## 头像与帖子道具

规则取自网页版 `js_commonui.js`（`selectUserPortrait`、`__AVATAR_LIST`、`__AVATAR_EFFECT_LIST`）和 `js_read.js`（`atItems`），所有图片都在线加载。头像框和道具图标的地址有规律，未收录的新道具能直接显示；变头像的文件名没有规律，只写在脚本的对照表里，NGA 新增时要同步补充。

- 头像由 `utils/avatar_look.dart` 计算：`avatar` 始终是原头像，变头像（131）、头像框（120）、不显示头像（111）都来自 `buffs`。接口会返回已过期的记录，要先按结束时间过滤，同类型再取 id 最大的一条。
- `buffs` 有三种格式：帖子接口按类型分组，组内通常是多条记录；103 这类组内直接是一条记录，且字段顺序不同；用户信息接口是不分组的记录列表。`UserBuff.listFromJson()` 统一处理，类型只取自记录本身。
- 头像框的 `v1` 最低位为 1 时只有 VIP（129 且 `v0` 为 2048）才显示。`v0` 为 2～6 的特效是给方形大头像设计的，网页版在圆形小头像上也不显示，App 同样不显示。
- 帖子道具在楼层的 `14` 字段（`{道具 id: 数量}`），网页 HTML 则是 `postArg.proc` 的第 23 个参数（`id,数量,id,数量…`）。18、19、27 没有图标，网页版也不展示。
- 变头像期间，部分头像会在楼层正文末尾加「……咩~」之类的文字（`morphContentSuffix()`），贴条和热评不加。
- 发帖特效由 `utils/post_effect.dart` 处理：18、19、23、24、25、27 号道具改变标题与正文颜色，并给用户信息加背景。网页版窄屏隐藏用户信息栏，看不到背景；App 由 `PostEffectBackground` 画在楼层头部。变头像时网页版电脑端还有星形背景（`avatarbg.png`），它是纯白素材，浅色下看不见、深色下盖住文字，App 不显示。
- 热评和原楼层一样带 `14`，贴条目前没有见过。真实返回的脱敏样本在 [test/fixtures/nga_items](../test/fixtures/nga_items/README.md)，测试时要固定当前时间。
