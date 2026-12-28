import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/ui/page/account_management/account_management_page.dart';
import 'package:flutter_nga/ui/page/bookmark/reply_bookmark_list_page.dart';
import 'package:flutter_nga/ui/page/conversation/conversation_detail_page.dart';
import 'package:flutter_nga/ui/page/conversation/conversation_list_page.dart';
import 'package:flutter_nga/ui/page/conversation/message_block_list_page.dart';
import 'package:flutter_nga/ui/page/favourite_topic_list/favourite_topic_list_page.dart';
import 'package:flutter_nga/ui/page/forum_detail/forum_detail_page.dart';
import 'package:flutter_nga/ui/page/history/topic_history_list_page.dart';
import 'package:flutter_nga/ui/page/home/home_page.dart';
import 'package:flutter_nga/ui/page/login/login_page.dart';
import 'package:flutter_nga/ui/page/notification/notification_list_page.dart';
import 'package:flutter_nga/ui/page/photo_preview/photo_preview_page.dart';
import 'package:flutter_nga/ui/page/publish/publish_page.dart';
import 'package:flutter_nga/ui/page/search/search_forum_page.dart';
import 'package:flutter_nga/ui/page/search/search_page.dart';
import 'package:flutter_nga/ui/page/search/search_topic_list_page.dart';
import 'package:flutter_nga/ui/page/send_message/send_message_page.dart';
import 'package:flutter_nga/ui/page/settings/about_page.dart';
import 'package:flutter_nga/ui/page/settings/blocklist_keywords_page.dart';
import 'package:flutter_nga/ui/page/settings/blocklist_settings_page.dart';
import 'package:flutter_nga/ui/page/settings/blocklist_users_page.dart';
import 'package:flutter_nga/ui/page/settings/interface_settings_page.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/ui/page/splash/splash_page.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_detail_page.dart';
import 'package:flutter_nga/ui/page/user_info/user_info_page.dart';
import 'package:flutter_nga/ui/page/user_info/user_replies_page.dart';
import 'package:flutter_nga/ui/page/user_info/user_topics_page.dart';
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/linkroute/link_route.dart';

class Routes {
  static late GoRouter router;

  static const String SPLASH = "/";
  static const String HOME = "/home";
  static const String LOGIN = "/login";
  static const String FORUM_DETAIL = "/forum_detail";
  static const String TOPIC_DETAIL = "/topic_detail";
  static const String TOPIC_PUBLISH = "/topic_publish";
  static const String USER = "/user";
  static const String USER_TOPICS = "/user/posts";
  static const String USER_REPLIES = "/user/replies";
  static const String SETTINGS = "/settings";
  static const String INTERFACE_SETTINGS = "/settings/interface";
  static const String BLOCKLIST_SETTINGS = "/settings/blocklist";
  static const String BLOCKLIST_USERS = "/settings/blocklist/users";
  static const String BLOCKLIST_KEYWORDS = "/settings/blocklist/keywords";
  static const String ACCOUNT_MANAGEMENT = "/settings/account_management";
  static const String ABOUT = "/about";
  static const String SEARCH = "/search";
  static const String SEARCH_FORUM = "/search_forum";
  static const String SEARCH_TOPIC_LIST = "/search_topic_list";
  static const String PHOTO_PREVIEW = "/photo_preview";
  static const String CONVERSATION_DETAIL = "/conversation_detail";
  static const String SEND_MESSAGE = "/send_message";
  static const String FAVOURITE_TOPICS = "/favourite_topics";
  static const String BOOKMARKS = "/bookmarks";
  static const String TOPIC_HISTORY = "/topic_history";
  static const String CONVERSATIONS = "/conversations";
  static const String MESSAGE_BLOCKLIST = "/conversations/blocklist";
  static const String NOTIFICATIONS = "/notifications";

  /// 初始化路由
  static void configureRoutes(GoRouter r) {
    router = r;
  }

  /// 页面跳转（支持查询参数）
  static Future navigateTo(
    BuildContext context,
    String path, {
    bool replace = false,
    bool clearStack = false,
    Map<String, String>? queryParams,
    Object? extra,
  }) {
    final uri = Uri.parse(path);
    final mergedQueryParams = {...uri.queryParameters, ...?queryParams};
    final newUri = uri.replace(queryParameters: mergedQueryParams);

    if (clearStack) {
      context.go(newUri.toString(), extra: extra);
      return Future.value();
    } else if (replace) {
      context.replace(newUri.toString(), extra: extra);
      return Future.value();
    } else {
      return context.push(newUri.toString(), extra: extra);
    }
  }

  /// 带参数的页面跳转
  static Future navigateToWithParams(
    BuildContext context,
    String path,
    Map<String, String> params, {
    bool replace = false,
    bool clearStack = false,
    Object? extra,
  }) {
    return navigateTo(
      context,
      path,
      replace: replace,
      clearStack: clearStack,
      queryParams: params,
      extra: extra,
    );
  }

  /// 打开图片预览页。[url] 作为查询参数编码，可含中文与 `?`、`&` 等字符。
  static Future openPhotoPreview(BuildContext context, String url) {
    return navigateToWithParams(context, PHOTO_PREVIEW, {'url': url});
  }

  /// 打开图片预览页，从 [urls] 的第 [index] 张开始，可在整组图片内翻看。
  ///
  /// 整组地址经 `extra` 传递；`extra` 丢失时（如 Web 刷新）仍能凭查询参数显示
  /// 当前这一张。
  static Future openAlbumPreview(
    BuildContext context,
    List<String> urls,
    int index,
  ) {
    return navigateToWithParams(context, PHOTO_PREVIEW, {
      'url': urls[index],
      'index': '$index',
    }, extra: urls);
  }

  /// 简单的页面跳转（无参数）
  static Future push(BuildContext context, String path, {Object? extra}) {
    return context.push(path, extra: extra);
  }

  /// 替换当前页面
  static Future replace(BuildContext context, String path, {Object? extra}) {
    context.replace(path, extra: extra);
    return Future.value();
  }

  /// 返回上一页，可带回 [result]
  static void pop<T extends Object?>(BuildContext context, [T? result]) {
    context.pop(result);
  }

  /// 处理 html 控件中超链接点击事件
  static void onLinkTap(BuildContext context, String? link) {
    debugPrint("User tap link: $link");
    var replyOpenMode = ReplyOpenMode.locateInTopic;
    try {
      replyOpenMode = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(interfaceSettingsProvider).replyOpenMode;
    } catch (_) {
      // 无 ProviderScope 的测试场景回退默认值
    }
    final target = NgaLinkParser.parse(
      link,
      allowRelative: true,
      extraAllowedHost: Data().domain,
      replyOpenMode: replyOpenMode,
    );
    if (target != null) {
      target.open(context);
      return;
    }
    final uri = Uri.tryParse(link?.trim() ?? "");
    if (uri != null && uri.hasScheme) {
      openInExternalBrowser(uri);
    }
  }
}

/// 构建所有路由配置
List<GoRoute> buildRoutes() {
  return [
    GoRoute(
      path: Routes.SPLASH,
      name: Routes.SPLASH,
      builder: (context, state) => SplashPage(),
    ),
    GoRoute(
      path: Routes.HOME,
      name: Routes.HOME,
      builder: (context, state) => HomePage(),
    ),
    GoRoute(
      path: Routes.LOGIN,
      name: Routes.LOGIN,
      pageBuilder: (context, state) => _AdaptiveModalPage<Object?>(
        key: state.pageKey,
        maxWidth: 520,
        maxHeight: 640,
        barrierDismissible: false,
        builder: (asDialog) => LoginPage(asDialog: asDialog),
      ),
    ),
    GoRoute(
      path: Routes.FORUM_DETAIL,
      name: Routes.FORUM_DETAIL,
      builder: (context, state) => ForumDetailPage(
        fid: int.tryParse(state.uri.queryParameters["fid"] ?? "") ?? 0,
        name: state.uri.queryParameters["name"] ?? "",
        type: int.tryParse(state.uri.queryParameters["type"] ?? "") ?? 0,
      ),
    ),
    GoRoute(
      path: Routes.TOPIC_DETAIL,
      name: Routes.TOPIC_DETAIL,
      builder: (context, state) => TopicDetailPage(
        int.tryParse(state.uri.queryParameters["tid"] ?? ""),
        int.tryParse(state.uri.queryParameters["fid"] ?? ""),
        subject: state.uri.queryParameters["subject"],
        authorid: int.tryParse(state.uri.queryParameters["authorid"] ?? ""),
        initialPage: int.tryParse(state.uri.queryParameters["page"] ?? ""),
        initialPid: int.tryParse(state.uri.queryParameters["pid"] ?? ""),
        onlyPost: state.uri.queryParameters["onlyPost"] == "1",
        favouriteFolderId: int.tryParse(
          state.uri.queryParameters["favfolder"] ?? "",
        ),
      ),
    ),
    GoRoute(
      path: Routes.TOPIC_PUBLISH,
      name: Routes.TOPIC_PUBLISH,
      pageBuilder: (context, state) {
        final tid = int.tryParse(state.uri.queryParameters["tid"] ?? "");
        final fid = int.tryParse(state.uri.queryParameters["fid"] ?? "");
        final pid = int.tryParse(state.uri.queryParameters["pid"] ?? "");
        final action = PostAction.tryParse(state.uri.queryParameters["action"]);
        final content = state.extra as String?;
        return _AdaptiveModalPage<Object?>(
          key: state.pageKey,
          builder: (asDialog) => PublishPage(
            tid: tid,
            fid: fid,
            pid: pid,
            action: action,
            content: content,
            asDialog: asDialog,
          ),
        );
      },
    ),
    GoRoute(
      path: Routes.USER,
      name: Routes.USER,
      builder: (context, state) {
        final uid = state.uri.queryParameters["uid"];
        final name = state.uri.queryParameters["name"];
        if (uid != null && uid.isNotEmpty) {
          return UserInfoPage(uid: uid);
        } else {
          return UserInfoPage(username: name ?? "");
        }
      },
    ),
    GoRoute(
      path: Routes.USER_TOPICS,
      name: Routes.USER_TOPICS,
      builder: (context, state) => UserTopicsPage(
        uid: int.tryParse(state.uri.queryParameters["uid"] ?? "") ?? 0,
        username: state.uri.queryParameters["username"] ?? "",
      ),
    ),
    GoRoute(
      path: Routes.USER_REPLIES,
      name: Routes.USER_REPLIES,
      builder: (context, state) => UserRepliesPage(
        uid: int.tryParse(state.uri.queryParameters["uid"] ?? "") ?? 0,
        username: state.uri.queryParameters["username"] ?? "",
      ),
    ),
    GoRoute(
      path: Routes.SETTINGS,
      name: Routes.SETTINGS,
      builder: (context, state) => SettingsPage(),
    ),
    GoRoute(
      path: Routes.INTERFACE_SETTINGS,
      name: Routes.INTERFACE_SETTINGS,
      builder: (context, state) => InterfaceSettingsPage(),
    ),
    GoRoute(
      path: Routes.BLOCKLIST_SETTINGS,
      name: Routes.BLOCKLIST_SETTINGS,
      builder: (context, state) => BlocklistSettingsPage(),
    ),
    GoRoute(
      path: Routes.BLOCKLIST_USERS,
      name: Routes.BLOCKLIST_USERS,
      builder: (context, state) => BlocklistUsersPage(),
    ),
    GoRoute(
      path: Routes.BLOCKLIST_KEYWORDS,
      name: Routes.BLOCKLIST_KEYWORDS,
      builder: (context, state) => BlocklistKeywordsPage(),
    ),
    GoRoute(
      path: Routes.ACCOUNT_MANAGEMENT,
      name: Routes.ACCOUNT_MANAGEMENT,
      builder: (context, state) => AccountManagementPage(),
    ),
    GoRoute(
      path: Routes.SEARCH,
      name: Routes.SEARCH,
      pageBuilder: (context, state) {
        final fidStr = state.uri.queryParameters["fid"];
        final fid = fidStr != null && fidStr.isNotEmpty
            ? int.tryParse(fidStr) ?? 0
            : null;
        return _AdaptiveModalPage<Object?>(
          key: state.pageKey,
          maxWidth: 560,
          maxHeight: 420,
          shrinkWrapHeight: true,
          builder: (asDialog) => SearchPage(fid: fid, asDialog: asDialog),
        );
      },
    ),
    GoRoute(
      path: Routes.SEARCH_FORUM,
      name: Routes.SEARCH_FORUM,
      builder: (context, state) =>
          SearchForumPage(state.uri.queryParameters["keyword"] ?? ""),
    ),
    GoRoute(
      path: Routes.SEARCH_TOPIC_LIST,
      name: Routes.SEARCH_TOPIC_LIST,
      builder: (context, state) {
        final content = state.uri.queryParameters["content"] == "1";
        final fid = state.uri.queryParameters["fid"];
        if (fid != null && fid.isNotEmpty) {
          return SearchTopicListPage(
            state.uri.queryParameters["keyword"] ?? "",
            fid: int.tryParse(fid) ?? 0,
            content: content,
          );
        } else {
          return SearchTopicListPage(
            state.uri.queryParameters["keyword"] ?? "",
            content: content,
          );
        }
      },
    ),
    GoRoute(
      path: Routes.PHOTO_PREVIEW,
      name: Routes.PHOTO_PREVIEW,
      builder: (context, state) => PhotoPreviewPage(
        urls: switch (state.extra) {
          // Web 从浏览历史恢复时元素类型会丢失，不能直接匹配 List<String>。
          final List<Object?> urls when urls.whereType<String>().isNotEmpty =>
            urls.whereType<String>().toList(),
          _ => [state.uri.queryParameters["url"] ?? ""],
        },
        initialIndex:
            int.tryParse(state.uri.queryParameters["index"] ?? "") ?? 0,
      ),
    ),
    GoRoute(
      path: Routes.CONVERSATION_DETAIL,
      name: Routes.CONVERSATION_DETAIL,
      builder: (context, state) => ConversationDetailPage(
        mid: int.tryParse(state.uri.queryParameters["mid"] ?? "") ?? 0,
      ),
    ),
    GoRoute(
      path: Routes.MESSAGE_BLOCKLIST,
      name: Routes.MESSAGE_BLOCKLIST,
      builder: (context, state) => const MessageBlockListPage(),
    ),
    GoRoute(
      path: Routes.SEND_MESSAGE,
      name: Routes.SEND_MESSAGE,
      pageBuilder: (context, state) {
        final mid = int.tryParse(state.uri.queryParameters["mid"] ?? "") ?? 0;
        final to = state.uri.queryParameters["to"];
        return _AdaptiveModalPage<Object?>(
          key: state.pageKey,
          maxWidth: 620,
          maxHeight: 560,
          builder: (asDialog) =>
              SendMessagePage(mid: mid, initialTo: to, asDialog: asDialog),
        );
      },
    ),
    GoRoute(
      path: Routes.ABOUT,
      name: Routes.ABOUT,
      builder: (context, state) => const AboutPage(),
    ),
    GoRoute(
      path: Routes.FAVOURITE_TOPICS,
      name: Routes.FAVOURITE_TOPICS,
      builder: (context, state) => const FavouriteTopicListPage(),
    ),
    GoRoute(
      path: Routes.BOOKMARKS,
      name: Routes.BOOKMARKS,
      builder: (context, state) => const ReplyBookmarkListPage(),
    ),
    GoRoute(
      path: Routes.TOPIC_HISTORY,
      name: Routes.TOPIC_HISTORY,
      builder: (context, state) => const TopicHistoryListPage(),
    ),
    GoRoute(
      path: Routes.CONVERSATIONS,
      name: Routes.CONVERSATIONS,
      builder: (context, state) => const ConversationListPage(),
    ),
    GoRoute(
      path: Routes.NOTIFICATIONS,
      name: Routes.NOTIFICATIONS,
      builder: (context, state) => const NotificationListPage(),
    ),
  ];
}

bool _shouldUseDesktopDialog(BuildContext context) {
  final isDesktop =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);
  return isDesktop && MediaQuery.sizeOf(context).width >= 600;
}

/// 自适应模态编辑页：始终保持单一 [Page] 运行时类型，避免窗口跨越 600pt 断点时
/// 触发 Navigator 重建路由并丢失正在编辑的草稿。
/// - 打开时为桌面宽屏：创建居中圆角 `DialogRoute`，窗口拉窄时自动收缩边距贴合；
/// - 其余情况：创建 `MaterialPageRoute`（Apple 风格下启用 `fullscreenDialog`）。
class _AdaptiveModalPage<T> extends Page<T> {
  const _AdaptiveModalPage({
    required this.builder,
    this.maxWidth = 680,
    this.maxHeight = 620,
    this.shrinkWrapHeight = false,
    this.barrierDismissible = true,
    super.key,
  });

  final Widget Function(bool asDialog) builder;
  final double maxWidth;
  final double maxHeight;
  final bool shrinkWrapHeight;
  final bool barrierDismissible;

  @override
  Route<T> createRoute(BuildContext context) {
    final openAsDialog = _shouldUseDesktopDialog(context);
    if (!openAsDialog) {
      return MaterialPageRoute<T>(
        settings: this,
        fullscreenDialog: context.isAppleStyle,
        builder: (_) => builder(false),
      );
    }

    final child = builder(true);
    return DialogRoute<T>(
      context: context,
      settings: this,
      barrierDismissible: barrierDismissible,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        final isApple = dialogContext.isAppleStyle;
        final isCompact = MediaQuery.sizeOf(dialogContext).width < 600;
        final radius = isCompact ? 0.0 : (isApple ? 14.0 : Dimen.radiusXL);
        final topInset = !isCompact && dialogContext.macTitlebarInset > 0
            ? 56.0
            : 32.0;
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: isCompact
              ? EdgeInsets.zero
              : EdgeInsets.fromLTRB(32, topInset, 32, 32),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isCompact ? double.infinity : maxWidth,
              maxHeight: isCompact ? double.infinity : maxHeight,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: !isCompact && !isApple
                      ? colorScheme.surfaceContainerHigh
                      : colorScheme.surface,
                  borderRadius: BorderRadius.circular(radius),
                  border: isCompact || !isApple
                      ? null
                      : Border.all(
                          color: colorScheme.outlineVariant,
                          width: 0.5,
                        ),
                ),
                child: MediaQuery.removePadding(
                  context: dialogContext,
                  removeTop: !isCompact,
                  removeBottom: !isCompact,
                  child: shrinkWrapHeight
                      ? Material(
                          type: MaterialType.transparency,
                          child: SingleChildScrollView(child: child),
                        )
                      : child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
