# NGA 接口约定

网络层在 `lib/data/core/nga_dio_configurator.dart`。以下是服务端行为中不容易从代码看出来的部分。

## 图床与域名

- 图床地址统一使用 `data/core/nga_domains.dart` 的 `ngaImageOrigin`（附件、头像）/ `ngaImage4Origin`（表情、勋章、版块图标）/ `ngaAttachmentBase`。旧图床 `img(4).nga.178.com`、`img(4).ngacn.cc` 已失效，正文和接口返回中出现的旧地址经 `normalizeNgaImageUrl()` 改写，新增图片入口时也要调用。
- `ngaDomainSuffixes` 决定登录 Cookie 的注入范围，仍保留旧域名，与图片加载无关。

## 帖子收藏

- 统一走 `topic_favor_v2` 并传真实收藏夹 id（`favouriteFolderListProvider` 提供列表，默认夹带 `default` 标记）。不要用旧版 `topic_favor` 或 `favor=1` 读写收藏：账号有多个收藏夹时，它们指向的不一定是默认夹。
- `del`：帖子不在该夹时也返回「操作成功」；收藏的是单条回复时 `tidarray` 要传 `tid_pid`，只传 `tid` 同样提示成功但不会移除。
- 新建收藏夹只能在 `add` 时传 `folder=-1`，服务端有时会把新夹设为默认，需核对后用 `modify_folder` 改回。
- `modify_folder` 的 `opt`（1 公开、2 默认）是整体覆盖的，不能漏传公开位或默认位；漏传默认位、删除默认夹都会让最新建的夹成为默认。
- `modify_folder` 的 `name` 按 GBK 提交，转义后最多 100 字节，含 Emoji 等 GBK 外字符时返回「操作成功」但不改名。
- `list_folder` 未登录时返回空列表而不报错。

## 签到

代码在 `check_in_repository.dart`、`check_in_provider.dart`。

- 请求 `nuke.php?__lib=check_in&__act=check_in`，`X-User-Agent` 必须是客户端标识，为浏览器标识时返回 `CLIENT ERROR`（`User-Agent` 用浏览器标识不影响）。拦截器会把 `User-Agent` 复制到 `X-User-Agent`，所以固定用 Android 客户端的 UA，不跟随 User-Agent 设置。
- 当天已签过时服务端用 `error` 返回「你今天已经签到了」，按已签到处理，此时没有连续和累计天数。
- 日期按东八区计算，每个账号的记录存在 Sembast 的 `check_in` store。
- 自动签到（默认关闭）由 `HomePage` 在启动、切换账号和回到前台时触发，零点只恢复按钮，不会自动签到。

## 主题列表的 `topic_misc`

- 由 `utils/topic_misc.dart` 解析（Base64，每段 1 字节类型 + 4 字节数值），类型 1 的标志位以网页版 `js_commonui.js` 的 `topicMiscVar`（标题字体）和 `TMB` 表（主题属性）为准。
- 所有人可见的属性由 `TopicMiscTag` 显示在标题后面，只对版主显示的不显示。
- 含 `67108864`（带图）时接口才返回 `attachs`，第一张图片由 `TopicRowBackground` 显示为列表行右侧的背景；网页版窄屏改为在标题下方显示大图，App 统一用背景。
