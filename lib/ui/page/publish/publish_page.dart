import 'package:community_material_icon/community_material_icon.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/forum_tag_dialog.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/attachment_widget.dart';
import 'package:flutter_nga/ui/widget/emoticon_group_tabs_widget.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';

enum _BottomPanel { emoticon, font, attachment }

class PublishPage extends HookConsumerWidget {
  const PublishPage({
    super.key,
    this.tid,
    this.fid,
    this.pid,
    this.action,
    this.content,
    this.asDialog = false,
  });

  final int? tid;
  final int? fid;
  final int? pid;
  final PostAction? action;
  final String? content;

  /// 桌面端是否以居中模态弹窗形式展示（不占满全屏、不预留红绿灯安全区、顶栏展示关闭按钮）
  final bool asDialog;

  /// 宽屏断点：大于此宽度时面板以对话框形式展示
  static const double _wideBreakpoint = 600;

  /// 宽屏下编辑区域最大宽度
  static const double _contentMaxWidth = 720;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effectiveAction =
        action ?? (tid != null ? PostAction.reply : PostAction.newTopic);
    final isModify = effectiveAction == PostAction.modify;
    final needsPrepare =
        content == null &&
        tid != null &&
        (effectiveAction == PostAction.quote ||
            effectiveAction == PostAction.modify ||
            (effectiveAction == PostAction.reply && pid != null && pid! > 0));

    final subjectController = useTextEditingController();
    final contentController = useTextEditingController(text: content ?? "");
    final isAnonymous = useState(false);
    final openPanel = useState<_BottomPanel?>(null);
    final selectedTags = useState(<String>[]);
    final tagList = useRef(<TopicTag>[]);
    final selection = useRef((
      start: (content ?? '').length,
      end: (content ?? '').length,
    ));
    final attachments = useRef(StringBuffer());
    final attachmentsCheck = useRef(StringBuffer());
    final wasKeyboardVisible = useRef(false);
    final submitting = useState(false);
    final pageRoute = ModalRoute.of(context);
    final hasAttachments = useState(false);

    final preparing = useState(needsPrepare);
    final prepareError = useState<Object?>(null);
    final prepareAttempt = useState(0);
    final resolvedFid = useState<int?>(fid);
    final prefetchedAuth = useState<String?>(null);
    final modifyAppend = useState(false);
    final initialSubject = useState('');
    final initialContent = useState(content ?? '');

    useEffect(() {
      if (!needsPrepare) return null;
      var cancelled = false;
      preparing.value = true;
      prepareError.value = null;
      ref
          .read(topicRepositoryProvider)
          .preparePost(action: effectiveAction, fid: fid, tid: tid, pid: pid)
          .then((draft) {
            if (cancelled) return;
            resolvedFid.value = draft.fid ?? fid;
            prefetchedAuth.value = draft.auth;
            modifyAppend.value = draft.modifyAppend;
            // 追加模式下提交内容会附加到原帖末尾，编辑框正文必须初始化为空，避免重复提交原帖内容。
            final editableContent = draft.modifyAppend ? '' : draft.content;
            initialSubject.value = draft.subject;
            initialContent.value = editableContent;
            subjectController.text = draft.subject;
            contentController.value = TextEditingValue(
              text: editableContent,
              selection: TextSelection.collapsed(
                offset: editableContent.length,
              ),
            );
            selection.value = (
              start: editableContent.length,
              end: editableContent.length,
            );
            preparing.value = false;
          })
          .catchError((Object err) {
            if (cancelled) return;
            prepareError.value = err;
            preparing.value = false;
          });
      return () {
        cancelled = true;
      };
    }, [needsPrepare, effectiveAction, fid, tid, pid, prepareAttempt.value]);

    // 标题、标签、附件或正文相对初始内容发生实质改动时，返回前需要确认。
    final textEdited = useListenableSelector(
      Listenable.merge([subjectController, contentController]),
      () {
        final subjectChanged =
            subjectController.text != initialSubject.value &&
            (initialSubject.value.isNotEmpty ||
                subjectController.text.trim().isNotEmpty);
        final contentChanged =
            contentController.text != initialContent.value &&
            (initialContent.value.isNotEmpty ||
                contentController.text.trim().isNotEmpty);
        return subjectChanged || contentChanged;
      },
    );
    final hasEdits =
        !preparing.value &&
        prepareError.value == null &&
        (textEdited || selectedTags.value.isNotEmpty || hasAttachments.value);

    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final isWide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;

    // 键盘弹出时收起底部面板
    if (keyboardVisible &&
        !wasKeyboardVisible.value &&
        openPanel.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        openPanel.value = null;
      });
    }
    wasKeyboardVisible.value = keyboardVisible;

    useEffect(() {
      void listener() {
        final sel = contentController.selection;
        if (sel.start > -1) {
          selection.value = (
            start: sel.start,
            end: sel.end > -1 ? sel.end : selection.value.end,
          );
        }
        if (sel.end > -1) {
          selection.value = (start: selection.value.start, end: sel.end);
        }
      }

      contentController.addListener(listener);
      return () => contentController.removeListener(listener);
    }, [contentController]);

    void inputCallback(startTag, endTag, hasEnd) {
      final start = selection.value.start;
      final end = selection.value.end;
      final text = contentController.text;
      final left = text.substring(0, start);
      final right = text.substring(end, text.length);
      if (start == end) {
        contentController.text = "$left$startTag${hasEnd ? endTag : ""}$right";
        final position = left.length + (startTag.length as int);
        contentController.selection = TextSelection(
          extentOffset: position,
          baseOffset: position,
        );
      } else {
        final selected = text.substring(start, end);
        if (hasEnd) {
          contentController.text = "$left$startTag$selected$endTag$right";
          final position =
              left.length +
              (startTag.length as int) +
              selected.length +
              (endTag.length as int);
          contentController.selection = TextSelection(
            extentOffset: position,
            baseOffset: position,
          );
        } else {
          contentController.text = "$left$startTag$right";
          final position = left.length + (startTag.length as int);
          contentController.selection = TextSelection(
            extentOffset: position,
            baseOffset: position,
          );
        }
      }
    }

    void attachmentCallback(att, attCheck) {
      final tab = code_utils.urlEncode("\t");
      attachments.value.write(tab);
      attachments.value.write(code_utils.urlEncode(att));
      attachmentsCheck.value.write(tab);
      attachmentsCheck.value.write(code_utils.urlEncode(attCheck));
      hasAttachments.value = true;
    }

    final effectiveFid = resolvedFid.value ?? fid;

    Widget panelChild(_BottomPanel panel) => switch (panel) {
      _BottomPanel.emoticon => EmoticonGroupTabsWidget(callback: inputCallback),
      _BottomPanel.font => FontStyleWidget(callback: inputCallback),
      _BottomPanel.attachment => AttachmentWidget(
        tid: tid,
        fid: effectiveFid,
        pid: pid,
        action: effectiveAction,
        initialAuthCode: prefetchedAuth.value,
        callback: inputCallback,
        attachmentCallback: attachmentCallback,
      ),
    };

    void togglePanel(_BottomPanel panel) {
      if (keyboardVisible) {
        SystemChannels.textInput.invokeMethod('TextInput.hide');
      }
      if (openPanel.value == panel) {
        openPanel.value = null;
      } else {
        openPanel.value = panel;
      }
    }

    void openPanelAction(_BottomPanel panel, String title) {
      if (isWide) {
        showDialog(
          context: context,
          builder: (_) => _PanelDialog(title: title, child: panelChild(panel)),
        );
      } else {
        togglePanel(panel);
      }
    }

    void showTagDialog() {
      if (effectiveFid == null) return;
      ForumTagDialog.show(
        context,
        fid: effectiveFid,
        tagList: tagList.value,
        onSelected: (tag) {
          if (!selectedTags.value.contains(tag)) {
            selectedTags.value = [...selectedTags.value, tag];
          }
        },
        onLoadComplete: (list) => tagList.value = list,
      );
    }

    Future<void> publish() async {
      if (submitting.value || preparing.value || prepareError.value != null) {
        return;
      }
      final body = contentController.text;
      final subject = subjectController.text;
      final contentNotModify =
          isModify && !modifyAppend.value && body == initialContent.value;
      final subjectNotModify = isModify && subject == initialSubject.value;
      final gbkLength = const GbkCodec(allowMalformed: true)
          .encode(TopicDataRepository.encodeForGbkSubmit(body))
          .length;
      final allowShortBodyForSubjectOnlyEdit =
          isModify &&
          !modifyAppend.value &&
          contentNotModify &&
          !subjectNotModify;
      if (!allowShortBodyForSubjectOnlyEdit &&
          (gbkLength < 6 || gbkLength > 65530)) {
        AppToast.warning("内容过短或过长(6~65530 byte)");
        return;
      }
      submitting.value = true;
      try {
        final repository = ref.read(topicRepositoryProvider);
        final String message;
        if (isModify) {
          if (tid == null) return;
          message = await repository.modifyPost(
            tid: tid!,
            fid: effectiveFid,
            pid: pid,
            subject: subject,
            content: body,
            attachments: attachments.value.toString(),
            attachmentsCheck: attachmentsCheck.value.toString(),
            modifyAppend: modifyAppend.value,
            contentNotModify: contentNotModify,
            subjectNotModify: subjectNotModify,
          );
        } else if (tid != null) {
          message = await repository.createReply(
            tid,
            effectiveFid,
            subject,
            body,
            isAnonymous.value,
            attachments.value.toString(),
            attachmentsCheck.value.toString(),
            pid: pid,
            action: effectiveAction,
          );
        } else if (effectiveFid != null) {
          message = await repository.createTopic(
            effectiveFid,
            subject,
            body,
            isAnonymous.value,
            attachments.value.toString(),
            attachmentsCheck.value.toString(),
          );
        } else {
          return;
        }
        AppToast.success(message);
        if (tid != null) {
          final tickProvider = isModify
              ? topicReplyEditedTickProvider(tid!)
              : topicReplyPublishedTickProvider(tid!);
          ref.read(tickProvider.notifier).notifyPublished();
        }
        // 提交期间可能打开了标签、面板等对话框，先关掉它们再关闭编辑页，
        // 避免只关掉对话框、内容留在页面上被再次提交。
        if (context.mounted) {
          final navigator = Navigator.of(context);
          if (pageRoute != null) navigator.popUntil((r) => r == pageRoute);
          navigator.pop(true);
        }
      } catch (err) {
        AppToast.error(err);
      } finally {
        if (context.mounted) submitting.value = false;
      }
    }

    Future<void> confirmDiscard() async {
      final discard = await showDialog<bool>(
        context: context,
        builder: (_) => const M3ConfirmDialog(
          title: '放弃编辑？',
          content: '已输入的内容不会保存。',
          cancelText: '继续编辑',
          confirmText: '放弃',
          destructive: true,
        ),
      );
      // Navigator.pop 不经过 PopScope 拦截，直接关闭页面。
      if (discard == true && context.mounted) Navigator.of(context).pop();
    }

    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    final panelOpen = openPanel.value != null;
    final isMacOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    final toolbarBg = isApple
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainer;

    final pageTitle = switch (effectiveAction) {
      PostAction.newTopic => '发帖',
      PostAction.reply => '回帖',
      PostAction.quote => '引用回复',
      PostAction.modify => '编辑',
    };
    final canSubmit =
        !submitting.value && !preparing.value && prepareError.value == null;

    Widget buildEditorBody() {
      if (preparing.value) {
        return const Center(child: AppActivityIndicator());
      }
      if (prepareError.value != null) {
        final err = prepareError.value;
        final errorText = err is DioException && err.error != null
            ? err.error.toString()
            : err.toString();
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  errorText,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => prepareAttempt.value++,
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        );
      }

      final contentHint = isModify && modifyAppend.value
          ? '输入要追加至原帖末尾的内容'
          : '回复内容';
      return Column(
        children: [
          if (isModify && modifyAppend.value && !keyboardVisible)
            ReadableWidth(
              maxWidth: _contentMaxWidth,
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '帖子已超过修改时限，提交的内容将追加至原帖末尾',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
          Expanded(
            child: ReadableWidth(
              maxWidth: _contentMaxWidth,
              child: isApple
                  ? _buildAppleEditor(
                      context,
                      subjectController: subjectController,
                      contentController: contentController,
                      contentHint: contentHint,
                      selectedTags: selectedTags,
                      onShowTags: !isModify && effectiveFid != null
                          ? showTagDialog
                          : null,
                    )
                  : _buildMaterialEditor(
                      subjectController: subjectController,
                      contentController: contentController,
                      contentHint: contentHint,
                      selectedTags: selectedTags,
                      onShowTags: !isModify && effectiveFid != null
                          ? showTagDialog
                          : null,
                    ),
            ),
          ),
          AnimatedSize(
            duration: Motion.resolveDuration(context, Motion.durationMedium2),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  height:
                      (isApple && asDialog ? 44.0 : kToolbarHeight) +
                      (panelOpen ? 0 : bottomPadding),
                  padding: EdgeInsets.only(
                    bottom: panelOpen ? 0 : bottomPadding,
                  ),
                  decoration: BoxDecoration(
                    color: toolbarBg,
                    border: isApple
                        ? Border(
                            top: BorderSide(
                              color: colorScheme.outlineVariant,
                              width: 0.5,
                            ),
                          )
                        : null,
                  ),
                  child: ReadableWidth(
                    maxWidth: _contentMaxWidth,
                    alignment: Alignment.center,
                    child: isApple
                        ? _buildAppleToolbar(
                            context,
                            asDialog: asDialog,
                            isMacOS: isMacOS,
                            showAnonymous: !isModify,
                            isAnonymous: isAnonymous.value,
                            openPanel: openPanel.value,
                            onToggleAnonymous: () {
                              AppToast.info(
                                isAnonymous.value ? "关闭匿名" : "开启匿名",
                              );
                              isAnonymous.value = !isAnonymous.value;
                            },
                            onOpenPanel: openPanelAction,
                          )
                        : Padding(
                            padding: EdgeInsets.fromLTRB(
                              asDialog ? 0 : 8,
                              0,
                              asDialog ? 0 : 12,
                              0,
                            ),
                            child: Row(
                              mainAxisAlignment: asDialog
                                  ? MainAxisAlignment.spaceEvenly
                                  : MainAxisAlignment.start,
                              children: [
                                if (!isModify)
                                  IconButton(
                                    tooltip: isAnonymous.value
                                        ? '关闭匿名'
                                        : '开启匿名',
                                    isSelected: isAnonymous.value,
                                    icon: const Icon(
                                      CommunityMaterialIcons.incognito_off,
                                    ),
                                    selectedIcon: const Icon(
                                      CommunityMaterialIcons.incognito,
                                    ),
                                    onPressed: () {
                                      AppToast.info(
                                        isAnonymous.value ? "关闭匿名" : "开启匿名",
                                      );
                                      isAnonymous.value = !isAnonymous.value;
                                    },
                                  ),
                                IconButton(
                                  tooltip: '表情',
                                  isSelected:
                                      openPanel.value == _BottomPanel.emoticon,
                                  icon: const Icon(
                                    CommunityMaterialIcons.emoticon,
                                  ),
                                  onPressed: () => openPanelAction(
                                    _BottomPanel.emoticon,
                                    '表情',
                                  ),
                                ),
                                IconButton(
                                  tooltip: '格式',
                                  isSelected:
                                      openPanel.value == _BottomPanel.font,
                                  icon: const Icon(
                                    CommunityMaterialIcons.format_text,
                                  ),
                                  onPressed: () =>
                                      openPanelAction(_BottomPanel.font, '格式'),
                                ),
                                IconButton(
                                  tooltip: '附件',
                                  isSelected:
                                      openPanel.value ==
                                      _BottomPanel.attachment,
                                  icon: const Icon(
                                    CommunityMaterialIcons.attachment,
                                  ),
                                  onPressed: () => openPanelAction(
                                    _BottomPanel.attachment,
                                    '附件',
                                  ),
                                ),
                                if (!asDialog) ...[
                                  const Spacer(),
                                  IconButton.filled(
                                    tooltip: '发送',
                                    onPressed: canSubmit ? publish : null,
                                    icon: submitting.value
                                        ? const SizedBox.square(
                                            dimension: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.send, size: 20),
                                  ),
                                ],
                              ],
                            ),
                          ),
                  ),
                ),
                Container(
                  width: double.infinity,
                  color: toolbarBg,
                  height: panelOpen
                      ? Dimen.bottomPanelHeight + bottomPadding
                      : 0,
                  padding: EdgeInsets.only(
                    bottom: panelOpen ? bottomPadding : 0,
                  ),
                  child: panelOpen ? panelChild(openPanel.value!) : null,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return PopScope(
      // 提交中不允许返回：请求结束后会自动关闭页面或恢复编辑。
      canPop: !submitting.value && !panelOpen && !hasEdits,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || submitting.value) return;
        if (panelOpen) {
          openPanel.value = null;
        } else {
          confirmDiscard();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          SingleActivator(
            LogicalKeyboardKey.enter,
            meta: isMacOS,
            control: !isMacOS,
          ): publish,
        },
        child: AppScaffold(
          embedded: asDialog,
          leading: asDialog
              ? IconButton(
                  tooltip: '关闭',
                  icon: Icon(AppIcons.close(context), size: 18),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : (isApple
                    ? TextButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Text('取消'),
                      )
                    : null),
          title: Text(pageTitle),
          actions: [
            if (asDialog && !isApple)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton.icon(
                  onPressed: canSubmit ? publish : null,
                  icon: submitting.value
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send, size: 16),
                  label: const Text('发送'),
                ),
              ),
          ],
          body: buildEditorBody(),
          primaryAction: isApple
              ? AppPrimaryAction(
                  tooltip: '发送',
                  loading: submitting.value,
                  onPressed: canSubmit ? publish : null,
                  icon: const Icon(Icons.send),
                  appleIcon: Icon(AppIcons.send(context)),
                  appleLabel: '发送',
                )
              : null,
        ),
      ),
    );
  }

  /// Apple / macOS Mail 风格的简洁编辑区：无框标题行 + 0.5pt 细分隔线 + 胶囊标签 + 纯净正文区。
  Widget _buildAppleEditor(
    BuildContext context, {
    required TextEditingController subjectController,
    required TextEditingController contentController,
    required String contentHint,
    required ValueNotifier<List<String>> selectedTags,
    required VoidCallback? onShowTags,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final hintColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.65);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  maxLines: 1,
                  controller: subjectController,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    hintText: '标题(可选)',
                    hintStyle: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                      color: hintColor,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  keyboardType: TextInputType.text,
                ),
              ),
              if (onShowTags != null)
                IconButton(
                  tooltip: '选择标签',
                  icon: Icon(
                    CupertinoIcons.tag,
                    size: 17,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  onPressed: onShowTags,
                ),
            ],
          ),
        ),
        if (selectedTags.value.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in selectedTags.value)
                  Container(
                    padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tag,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        GestureDetector(
                          onTap: () {
                            selectedTags.value = selectedTags.value
                                .where((t) => t != tag)
                                .toList();
                          },
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 12,
                            color: colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        Divider(height: 0.5, thickness: 0.5, color: colorScheme.outlineVariant),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
            child: TextField(
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              controller: contentController,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.55,
                color: colorScheme.onSurface,
              ),
              decoration: InputDecoration(
                hintText: contentHint,
                hintStyle: TextStyle(fontSize: 14.5, color: hintColor),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              keyboardType: TextInputType.multiline,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMaterialEditor({
    required TextEditingController subjectController,
    required TextEditingController contentController,
    required String contentHint,
    required ValueNotifier<List<String>> selectedTags,
    required VoidCallback? onShowTags,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        children: [
          TextField(
            maxLines: 1,
            controller: subjectController,
            decoration: InputDecoration(
              labelText: "标题(可选)",
              suffixIcon: onShowTags != null
                  ? IconButton(
                      tooltip: '选择标签',
                      icon: const Icon(CommunityMaterialIcons.tag_multiple),
                      onPressed: onShowTags,
                    )
                  : null,
            ),
            keyboardType: TextInputType.text,
          ),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8.0,
              runSpacing: 4.0,
              children: selectedTags.value.map((tag) {
                return InputChip(
                  label: Text(tag),
                  onDeleted: () {
                    selectedTags.value = selectedTags.value
                        .where((t) => t != tag)
                        .toList();
                  },
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: TextField(
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              controller: contentController,
              decoration: InputDecoration(
                labelText: contentHint,
                alignLabelWithHint: true,
              ),
              keyboardType: TextInputType.multiline,
            ),
          ),
        ],
      ),
    );
  }

  /// Apple 风格底部工具栏：SF Symbols 图标；桌面弹窗内左侧紧凑排列工具并附带「匿名」胶囊和快捷键提示。
  Widget _buildAppleToolbar(
    BuildContext context, {
    required bool asDialog,
    required bool isMacOS,
    required bool showAnonymous,
    required bool isAnonymous,
    required _BottomPanel? openPanel,
    required VoidCallback onToggleAnonymous,
    required void Function(_BottomPanel panel, String title) onOpenPanel,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final inactiveColor = colorScheme.onSurfaceVariant;

    Widget toolButton({
      required String tooltip,
      required IconData icon,
      required bool selected,
      required VoidCallback onPressed,
    }) {
      return IconButton(
        tooltip: tooltip,
        isSelected: selected,
        icon: Icon(
          icon,
          size: asDialog ? 17 : 20,
          color: selected ? colorScheme.primary : inactiveColor,
        ),
        onPressed: onPressed,
      );
    }

    if (!asDialog) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          if (showAnonymous)
            toolButton(
              tooltip: isAnonymous ? '关闭匿名' : '开启匿名',
              icon: isAnonymous
                  ? CupertinoIcons.eye_slash_fill
                  : CupertinoIcons.eye_slash,
              selected: isAnonymous,
              onPressed: onToggleAnonymous,
            ),
          toolButton(
            tooltip: '表情',
            icon: CupertinoIcons.smiley,
            selected: openPanel == _BottomPanel.emoticon,
            onPressed: () => onOpenPanel(_BottomPanel.emoticon, '表情'),
          ),
          toolButton(
            tooltip: '格式',
            icon: CupertinoIcons.textformat,
            selected: openPanel == _BottomPanel.font,
            onPressed: () => onOpenPanel(_BottomPanel.font, '格式'),
          ),
          toolButton(
            tooltip: '附件',
            icon: CupertinoIcons.paperclip,
            selected: openPanel == _BottomPanel.attachment,
            onPressed: () => onOpenPanel(_BottomPanel.attachment, '附件'),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          toolButton(
            tooltip: '表情',
            icon: CupertinoIcons.smiley,
            selected: openPanel == _BottomPanel.emoticon,
            onPressed: () => onOpenPanel(_BottomPanel.emoticon, '表情'),
          ),
          toolButton(
            tooltip: '格式',
            icon: CupertinoIcons.textformat,
            selected: openPanel == _BottomPanel.font,
            onPressed: () => onOpenPanel(_BottomPanel.font, '格式'),
          ),
          toolButton(
            tooltip: '附件',
            icon: CupertinoIcons.paperclip,
            selected: openPanel == _BottomPanel.attachment,
            onPressed: () => onOpenPanel(_BottomPanel.attachment, '附件'),
          ),
          if (showAnonymous) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: isAnonymous ? '关闭匿名' : '开启匿名',
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onToggleAnonymous,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isAnonymous
                        ? colorScheme.primary.withValues(alpha: 0.14)
                        : colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isAnonymous
                            ? CupertinoIcons.eye_slash_fill
                            : CupertinoIcons.eye_slash,
                        size: 13,
                        color: isAnonymous
                            ? colorScheme.primary
                            : inactiveColor,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '匿名',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isAnonymous
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isAnonymous
                              ? colorScheme.primary
                              : inactiveColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          const Spacer(),
          Text(
            isMacOS ? '⌘↵ 发送' : 'Ctrl+Enter 发送',
            style: TextStyle(
              fontSize: 11.5,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}

/// 宽屏下面板（表情/格式/附件）的居中对话框容器
class _PanelDialog extends StatelessWidget {
  final String title;
  final Widget child;

  const _PanelDialog({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;

    if (isApple) {
      return Dialog(
        backgroundColor: Colors.transparent,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colorScheme.outlineVariant, width: 0.5),
            ),
            child: SizedBox(
              width: 540,
              height: 400,
              child: Column(
                children: [
                  SizedBox(
                    height: 44,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '关闭',
                            icon: Icon(
                              CupertinoIcons.xmark,
                              size: 16,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: colorScheme.outlineVariant,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: child,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 560,
        height: 420,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 8, 8),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: textTheme.titleMedium)),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
