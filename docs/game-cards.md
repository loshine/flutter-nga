# 游戏卡片

## 解析

- `_GameParser` 处理游戏相关标签，规则以网页版 `ngabbs/nga_classic/js_bbscode_smiles.js` 和 `js_armory.js` 为准：数据库链接（`[item]`、`[wow,…]`）指向 `db.178.com`，该域名已停止解析，网页版同样打不开；每段最多 5 张角色卡片（所有游戏合计，按出现顺序），多出的只显示名称，深空之眼保留原文；卡组每套最多 60 种牌、每段合计 600 种，超出的保留原文。`noImg` 时角色只显示名称、不请求数据，牌表只有文字。

## 人物卡片

- `nga_armory` 由 `nga_armory_card.dart` 渲染，数据来自 NGA 的静态缓存，深空之眼除外（`armory_provider.dart`，读过的在本次运行中保留，失败的下次显示时重试），读不到时只显示服务器和名称。缓存最晚停在 2018 年（守望先锋和坦克世界为 2016 年），App 照常显示并标明日期（网页版只对魔兽世界照常显示，其他游戏的数据过期后提示读取失败）。
- 人物卡片的布局和颜色取自网页版 `js_armory.js`，颜色固定，不随主题变化，公共外观在 `nga_armory_frame.dart`；有固定尺寸部件的卡片和卡组外层包 `ShrinkToWidth`，宽度不够（多层引用、浮动旁边）时整体缩小；网页版的图片地址多已失效，换成官方仍在提供的同一批图片。
  - 魔兽世界（`nga_wow_armory_card.dart`）：缓存有 `profile` 分组（旧，网页版 `proc_v2`）和平铺（`proc_v3`）两种格式，都由 `WowCharacter.fromJson` 解析；图标和头像用 `render.worldofwarcraft.com`。国服新格式没有性别，角色头像也已删除，显示职业图标。标题链接改到现在的官网：国服 `wow.blizzard.cn/worldsoul/armory/#/{服务器英文名}/{角色名}`，外服 `worldofwarcraft.blizzard.com`；暗黑 3 国服官网没有人物页，不加链接。
  - 暗黑 3（`nga_d3_armory_card.dart`，网页版 `d3armory.proc`）：图标用 `assets.diablo3.blizzard.com`，网页版用的 `media.blizzard.com` 不支持 https。
  - 守望先锋（`nga_ow_armory_card.dart`，网页版 `owarmory.proc`）：图片地址仍有效；与网页版一样从时长前三的英雄里随机显示一个，选中的记在当前页面的 `PageStorage`，滚动时不变；链接保留网页版的 `ow.766.com`，该网站已停止服务。
  - 坦克世界（`nga_wot_armory_card.dart`，网页版 `wotArmory.proc`）：坦克图标的编号对照表在 `wot_tank_icons.dart`；查不到的玩家在缓存里是各项为空的记录，按没有数据处理。标题链接到国服官网 `wotgame.cn` 的昵称搜索，缓存里的账号编号已失效。
  - 战舰少女（`nga_jn_armory_card.dart`，网页版 `jnArmory.proc`）：标签参数是服务器编号和玩家编号；游戏旧服 2016 年停运，没有找到实际使用过标签的帖子，数据格式由网页版代码推出，未用真实玩家数据验证。舰娘图片在 `cache_jn_res`，部分编号没有缓存。网页版自己的图片地址拼接有错，即使数据没过期也显示不出来。
  - 深空之眼 `[skzy-armory-密钥]`（`nga_skzy_armory_card.dart`，网页版 `js_bbscode_smiles.js` 的 `ubbcode.skzyArmory`）：实时请求 `nuke.php?__lib=auth_ys4fun`，不需要登录，但参数必须用 POST 提交并带 Referer。数据由楼层作者的用户编号决定（密钥服务端不校验），解析时要传 `authorId`，否则保留原文。背景图在 `ngabbs/nga_classic/skzy_w_bg*`，网页版误写成 `127.0.0.1` 而显示不出来。网页版在宽度不足 500 时只显示标签原文，App 改为上下两段。

## 卡组与成就

- `[hsdeck]` 由 `nga_hs_deck_card.dart` 渲染（`<nga_hs_deck cards>`，数据全在标签里，见 `hs_deck.dart`），布局和颜色取自网页版 `js_bbscode_smiles.js` 与 `css_default.css`，颜色固定。网页版因新版解析核心把换行换成 `\x07`，现在只显示第一张牌，App 显示整套卡组；费用写成 `NaN` 的是 0 费牌，网页版会漏掉。网页版固定三列，App 按宽度分一到三列。卡牌图片原地址 `img.db.178.com` 已失效，换成 `art.hearthstonejson.com` 的插画（第三方站点），按卡面上的位置裁剪；卡牌和卡组模拟的链接保留 `db.178.com`。
- `[lordeck]` 由 `nga_lor_deck_card.dart` 渲染（`<nga_lor_deck code>`，解码见 `lor_deck.dart`），规则取自网页版 `ngabbs/nga_classic/js_lor_deck.js`：英雄、随从、法术各一列，宽度不够时排成一列；卡牌图片在 NGA 的 `proxy/cache_attach/lordeck`。卡牌表 `lor_cards.dart` 与网页版一样只到第 3 个系列，代码有误或有不认识的牌时网页版什么都不显示，App 保留标签原文。
- 两种卡组共用 `nga_deck_frame.dart` 的外观、行和牌表排版（`NgaFlowDeckGrid` 连续分列，`NgaGroupedDeckGrid` 按组分列）。
- `nga_achieve` 使用网页版的成就框图片，颜色固定，不随主题变化。
