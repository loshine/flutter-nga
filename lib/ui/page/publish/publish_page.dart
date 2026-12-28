import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/post_options.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/markdown_editor_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/ui/page/publish/anonymous_confirm_dialog.dart';
import 'package:flutter_nga/ui/page/publish/publish_options_dialog.dart';
import 'package:flutter_nga/ui/page/publish/publish_preview_page.dart';
import 'package:flutter_nga/ui/page/topic_detail/forum_tag_dialog.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/attachment_widget.dart';
import 'package:flutter_nga/ui/widget/emoticon_group_tabs_widget.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/markdown_icon.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/bbcode_builder.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/markdown_to_bbcode.dart';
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
    final effectiveAction = PostAction.resolve(action, tid: tid);
    final isModify = effectiveAction == PostAction.modify;
    final needsPrepare =
        content == null &&
        tid != null &&
        (effectiveAction == PostAction.quote ||
            effectiveAction == PostAction.modify ||
            action == PostAction.reply);

    final subjectController = useTextEditingController();
    final subjectFocusNode = useFocusNode();
    final initialText = content ?? "";
    final contentController = useTextEditingController.fromValue(
      TextEditingValue(
        text: initialText,
        selection: TextSelection.collapsed(offset: initialText.length),
      ),
    );
    final contentFocusNode = useFocusNode();
    final isAnonymous = useState(false);
    // 服务端只保存转换后的 BBCode，编辑旧帖时默认关闭，也不影响记住的选择。
    final modifyMarkdown = useState(false);
    final isMarkdown = isModify
        ? modifyMarkdown.value
        : ref.watch(markdownEditorProvider);
    final selectedTags = useState(<String>[]);
    final tagList = useRef(<TopicTag>[]);
    final selection = useRef((
      start: (content ?? '').length,
      end: (content ?? '').length,
    ));
    final attachments = useRef(StringBuffer());
    final attachmentsCheck = useRef(StringBuffer());
    final submitting = useState(false);
    final options = useState<PublishOptions>((
      options: const PostOptions(),
      answers: const [],
    ));
    // 打开发帖选项时查询的结果，不回填正文。
    final optionsDraft = useRef<PostDraft?>(null);
    final pageRoute = ModalRoute.of(context);
    final hasAttachments = useState(false);

    final preparing = useState(needsPrepare);
    final prepareError = useState<Object?>(null);
    final prepareAttempt = useState(0);
    final preparedDraft = useState<PostDraft?>(null);

    final draft = preparedDraft.value;
    final effectiveFid = draft?.fid ?? fid;
    final prefetchedAuth = (draft ?? optionsDraft.value)?.auth;
    final modifyAppend = draft?.modifyAppend ?? false;
    final initialSubject = draft?.subject ?? '';
    final initialContent = draft == null
        ? (content ?? '')
        : (draft.modifyAppend ? '' : draft.content);

    useEffect(() {
      if (!needsPrepare) return null;
      var cancelled = false;
      preparing.value = true;
      prepareError.value = null;
      ref
          .read(topicRepositoryProvider)
          .preparePost(action: effectiveAction, fid: fid, tid: tid, pid: pid)
          .then((fetched) {
            if (cancelled) return;
            preparedDraft.value = fetched;
            // 追加模式下提交内容会附加到原帖末尾，编辑框正文必须初始化为空，避免重复提交原帖内容。
            final editableContent = fetched.modifyAppend ? '' : fetched.content;
            subjectController.text = fetched.subject;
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
    bool fieldChanged(String current, String initial) =>
        current != initial && (initial.isNotEmpty || current.trim().isNotEmpty);

    final textEdited = useListenableSelector(
      Listenable.merge([subjectController, contentController]),
      () =>
          fieldChanged(subjectController.text, initialSubject) ||
          fieldChanged(contentController.text, initialContent),
    );
    final hasOptions =
        !options.value.options.isDefault ||
        options.value.answers.any((item) => item.answer.trim().isNotEmpty);
    final hasEdits =
        !preparing.value &&
        prepareError.value == null &&
        (textEdited ||
            selectedTags.value.isNotEmpty ||
            hasAttachments.value ||
            hasOptions);

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final viewBottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final keyboardVisible = viewInsetsBottom > 0;
    final isWide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;
    final panelSlot = _useBottomPanelSlot(
      context,
      viewInsetsBottom: viewInsetsBottom,
      viewBottomPadding: viewBottomPadding,
      subjectFocusNode: subjectFocusNode,
      contentFocusNode: contentFocusNode,
    );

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

    // 面板打开时正文可能已失焦，选区以最近一次记录的为准。
    TextEditingValue readContentValue() {
      final text = contentController.text;
      final start = selection.value.start.clamp(0, text.length);
      return TextEditingValue(
        text: text,
        selection: TextSelection(
          baseOffset: start,
          extentOffset: selection.value.end.clamp(start, text.length),
        ),
      );
    }

    void inputCallback(startTag, endTag, hasEnd) {
      final TextEditingValue(:text, selection: range) = readContentValue();
      final left = range.textBefore(text);
      final selected = range.textInside(text);
      final right = range.textAfter(text);
      final String newText;
      final int position;
      if (hasEnd && selected.isNotEmpty) {
        newText = "$left$startTag$selected$endTag$right";
        position =
            left.length +
            (startTag.length as int) +
            selected.length +
            (endTag.length as int);
      } else {
        newText = "$left$startTag${hasEnd ? endTag : ""}$right";
        position = left.length + (startTag.length as int);
      }
      contentController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: position),
      );
    }

    void attachmentCallback(att, attCheck) {
      final tab = code_utils.urlEncode("\t");
      attachments.value.write(tab);
      attachments.value.write(code_utils.urlEncode(att));
      attachmentsCheck.value.write(tab);
      attachmentsCheck.value.write(code_utils.urlEncode(attCheck));
      hasAttachments.value = true;
    }

    final uploadController = useMemoized(
      () => AttachmentUploadController(
        readRepository: () => ref.read(topicRepositoryProvider),
        onUploaded: attachmentCallback,
      ),
    );
    useEffect(() => uploadController.dispose, [uploadController]);

    Widget panelChild(_BottomPanel panel) => switch (panel) {
      _BottomPanel.emoticon => EmoticonGroupTabsWidget(callback: inputCallback),
      _BottomPanel.font => FontStyleWidget(
        callback: inputCallback,
        readValue: readContentValue,
      ),
      _BottomPanel.attachment => AttachmentWidget(
        controller: uploadController,
        tid: tid,
        fid: effectiveFid,
        pid: pid,
        action: effectiveAction,
        initialAuthCode: prefetchedAuth,
        callback: inputCallback,
      ),
    };

    // 缓存当前面板子树，避免面板展开/收起及键盘退场期间逐帧重建重型网格面板。
    final cachedPanelWidget = useMemoized<Widget?>(
      () {
        final activePanel = panelSlot.activePanel;
        if (activePanel == null) return null;
        final panel = panelChild(activePanel);
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: panelSlot.panelTotalHeight,
            maxHeight: panelSlot.panelTotalHeight,
            // Edge-to-Edge：不在外层用 Padding 截断面板，而是通过 MediaQuery 把底部安全区
            // 传给内部可滚动网格（GridView.padding.bottom），让内容滚动穿透到导航栏后方。
            // panel 在 Builder 外预建，确保键盘动画期间 viewInsets 变化不会触发重型面板重建。
            child: Builder(
              builder: (panelContext) {
                final mq = MediaQuery.of(panelContext);
                return MediaQuery(
                  data: mq.copyWith(
                    padding: mq.padding.copyWith(
                      top: 0,
                      bottom: viewBottomPadding,
                    ),
                  ),
                  child: panel,
                );
              },
            ),
          ),
        );
      },
      [
        panelSlot.activePanel,
        tid,
        effectiveFid,
        pid,
        effectiveAction,
        prefetchedAuth,
        viewBottomPadding,
      ],
    );

    void openPanelAction(_BottomPanel panel, String title) {
      if (isWide) {
        showDialog(
          context: context,
          builder: (_) => _PanelDialog(title: title, child: panelChild(panel)),
        );
      } else {
        panelSlot.toggle(panel);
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

    final canSubmit =
        !submitting.value && !preparing.value && prepareError.value == null;

    /// 实际提交的正文：Markdown 模式下先转换为 BBCode。
    String submitContent() {
      final body = isMarkdown
          ? convertMarkdownToBbcode(contentController.text)
          : contentController.text;
      return body + buildAnswerTemplate(options.value.answers);
    }

    /// 主题分类没有独立参数，按站内约定写在标题前；接口返回的分类自带方括号。
    String submitSubject() => selectedTags.value.isEmpty
        ? subjectController.text
        : '${selectedTags.value.join()} ${subjectController.text}'.trim();

    Future<void> openOptions() async {
      final isNewTopic = effectiveAction == PostAction.newTopic;
      final isReply = effectiveAction == PostAction.reply;
      final repository = ref.read(topicRepositoryProvider);
      final result = await PublishOptionsDialog.show(
        context,
        isNewTopic: isNewTopic,
        // 与网页版一致，引用回复不显示；编辑的回复里已有回答时直接改正文。
        showQuestions:
            isReply ||
            (isModify &&
                (pid ?? 0) > 0 &&
                !initialContent.contains('[template=')),
        initial: options.value,
        draft: draft ?? optionsDraft.value,
        loadDraft: isNewTopic || isReply
            ? () async => optionsDraft.value = await repository.preparePost(
                action: effectiveAction,
                fid: fid,
                tid: tid,
                pid: pid,
              )
            : null,
      );
      if (result != null && context.mounted) options.value = result;
    }

    void toggleMarkdown() {
      final enabled = !isMarkdown;
      if (isModify) {
        modifyMarkdown.value = enabled;
      } else {
        ref.read(markdownEditorProvider.notifier).setEnabled(enabled);
      }
      AppToast.info(enabled ? '已开启 Markdown，可混用 BBCode' : '已关闭 Markdown');
    }

    void openPreview() {
      final subject = submitSubject();
      final body = submitContent();
      if (subject.trim().isEmpty && body.trim().isEmpty) {
        AppToast.info('还没有输入内容');
        return;
      }
      if (isWide) {
        showDialog<void>(
          context: context,
          builder: (_) => _PanelDialog(
            title: '预览',
            height: 560,
            child: PublishPreview(subject: subject, content: body),
          ),
        );
      } else {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PublishPreviewPage(subject: subject, content: body),
          ),
        );
      }
    }

    Future<void> publish() async {
      // 实时读取 submitting/preparing，防止同一帧内连续触发两次提交绕过构建期快照。
      if (submitting.value || preparing.value || prepareError.value != null) {
        return;
      }
      if (uploadController.isUploading) {
        AppToast.warning('附件上传中，请稍候再发送');
        return;
      }
      final body = submitContent();
      final subject = subjectController.text;
      final contentNotModify =
          isModify && !modifyAppend && body == initialContent;
      final subjectNotModify = isModify && subject == initialSubject;
      final allowShortBodyWhenUnchanged =
          contentNotModify &&
          (!subjectNotModify || options.value.options.hidden != null);
      if (!allowShortBodyWhenUnchanged) {
        final gbkLength = code_utils.gbkSubmitByteLength(body);
        if (gbkLength < 6 || gbkLength > 65530) {
          AppToast.warning("内容过短或过长(6~65530 byte)");
          return;
        }
      }
      final taggedSubject = submitSubject();
      submitting.value = true;
      final container = ProviderScope.containerOf(context, listen: false);
      try {
        final repository = container.read(topicRepositoryProvider);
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
            modifyAppend: modifyAppend,
            contentNotModify: contentNotModify,
            subjectNotModify: subjectNotModify,
            options: options.value.options,
          );
        } else if (tid != null) {
          message = await repository.createReply(
            tid,
            effectiveFid,
            taggedSubject,
            body,
            isAnonymous.value,
            attachments.value.toString(),
            attachmentsCheck.value.toString(),
            pid: pid,
            action: effectiveAction,
            options: options.value.options,
          );
        } else if (effectiveAction == PostAction.newTopic &&
            effectiveFid != null) {
          message = await repository.createTopic(
            effectiveFid,
            taggedSubject,
            body,
            isAnonymous.value,
            attachments.value.toString(),
            attachmentsCheck.value.toString(),
            options: options.value.options,
          );
        } else {
          return;
        }
        AppToast.success(message);
        if (tid != null) {
          final tickProvider = isModify
              ? topicReplyEditedTickProvider(tid!)
              : topicReplyPublishedTickProvider(tid!);
          container.read(tickProvider.notifier).notifyPublished();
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

    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    final panelOpen = panelSlot.isOpen;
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
    final onShowTags = !isModify && effectiveFid != null ? showTagDialog : null;
    Future<void> toggleAnonymous() async {
      if (!isAnonymous.value) {
        final confirmed = await AnonymousConfirmDialog.show(
          context,
          isNewTopic: effectiveAction == PostAction.newTopic,
        );
        if (!confirmed || !context.mounted) return;
      }
      AppToast.info(isAnonymous.value ? "关闭匿名" : "开启匿名");
      isAnonymous.value = !isAnonymous.value;
    }

    Widget buildEditorBody() {
      if (preparing.value) {
        return const Center(child: AppActivityIndicator());
      }
      if (prepareError.value != null) {
        if (!isApple) {
          return ListStatusView.error(
            prepareError.value!,
            onRetry: () => prepareAttempt.value++,
            scrollable: true,
          );
        }
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  errorMessage(prepareError.value, fallback: '加载失败'),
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

      final contentHint = isModify && modifyAppend ? '输入要追加至原帖末尾的内容' : '回复内容';
      final toolbarChild = isApple
          ? ReadableWidth(
              maxWidth: _contentMaxWidth,
              alignment: Alignment.center,
              child: _buildAppleToolbar(
                context,
                asDialog: asDialog,
                isMacOS: isMacOS,
                showAnonymous: !isModify,
                isAnonymous: isAnonymous.value,
                isMarkdown: isMarkdown,
                openPanel: panelSlot.openPanel,
                onToggleAnonymous: toggleAnonymous,
                onToggleMarkdown: toggleMarkdown,
                onOpenPanel: openPanelAction,
              ),
            )
          : Material(
              key: const ValueKey('publish_material_toolbar'),
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height:
                      Theme.of(context).bottomAppBarTheme.height ??
                      kToolbarHeight,
                  child: Padding(
                    padding: asDialog
                        ? EdgeInsets.zero
                        : const EdgeInsets.symmetric(horizontal: 16),
                    child: ReadableWidth(
                      maxWidth: _contentMaxWidth,
                      alignment: Alignment.center,
                      child: _buildMaterialToolbar(
                        context,
                        asDialog: asDialog,
                        showAnonymous: !isModify,
                        isAnonymous: isAnonymous.value,
                        isMarkdown: isMarkdown,
                        openPanel: panelSlot.openPanel,
                        canSubmit: canSubmit,
                        submitting: submitting.value,
                        onToggleAnonymous: toggleAnonymous,
                        onToggleMarkdown: toggleMarkdown,
                        onOpenPanel: openPanelAction,
                        onPublish: publish,
                      ),
                    ),
                  ),
                ),
              ),
            );
      return Column(
        children: [
          if (isModify && modifyAppend && !keyboardVisible && !panelOpen)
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
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: !asDialog,
              child: ReadableWidth(
                maxWidth: _contentMaxWidth,
                child: isApple
                    ? _buildAppleEditor(
                        context,
                        subjectController: subjectController,
                        subjectFocusNode: subjectFocusNode,
                        contentController: contentController,
                        contentFocusNode: contentFocusNode,
                        contentHint: contentHint,
                        selectedTags: selectedTags,
                        onShowTags: onShowTags,
                      )
                    : _buildMaterialEditor(
                        subjectController: subjectController,
                        subjectFocusNode: subjectFocusNode,
                        contentController: contentController,
                        contentFocusNode: contentFocusNode,
                        contentHint: contentHint,
                        selectedTags: selectedTags,
                        onShowTags: onShowTags,
                      ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: panelSlot.animation,
            child: toolbarChild,
            builder: (context, cachedToolbar) {
              final hasBottomSlot = panelSlot.hasBottomSlot;
              final slotHeight = panelSlot.slotHeight(
                asDialog: asDialog,
                viewInsetsBottom: viewInsetsBottom,
                viewBottomPadding: viewBottomPadding,
              );

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isApple)
                    Container(
                      width: double.infinity,
                      height:
                          (asDialog ? 44.0 : kToolbarHeight) +
                          (hasBottomSlot ? 0 : bottomPadding),
                      padding: EdgeInsets.only(
                        bottom: hasBottomSlot ? 0 : bottomPadding,
                      ),
                      decoration: BoxDecoration(
                        color: toolbarBg,
                        border: Border(
                          top: BorderSide(
                            color: colorScheme.outlineVariant,
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: cachedToolbar,
                    )
                  else
                    // 面板展开或切换保高期间由底槽承担底部安全区；纯键盘进出时工具栏直接跟随安全区无二次动画。
                    MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      removeBottom: hasBottomSlot,
                      child: cachedToolbar!,
                    ),
                  if (slotHeight > 0)
                    Container(
                      width: double.infinity,
                      height: slotHeight,
                      color: hasBottomSlot ? toolbarBg : Colors.transparent,
                      child: panelSlot.hasPanelVisual
                          ? cachedPanelWidget
                          : null,
                    ),
                ],
              );
            },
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
          panelSlot.closeWithoutKeyboard();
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
          resizeToAvoidBottomInset: asDialog ? null : false,
          leading: asDialog
              ? IconButton(
                  tooltip: '关闭',
                  icon: Icon(
                    AppIcons.close(context),
                    size: isApple ? 18 : null,
                  ),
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
            IconButton(
              tooltip: '发帖选项',
              isSelected: hasOptions,
              icon: Icon(
                isApple
                    ? CupertinoIcons.slider_horizontal_3
                    : Icons.tune_outlined,
                size: isApple ? 20 : null,
              ),
              onPressed: canSubmit ? openOptions : null,
            ),
            IconButton(
              tooltip: '预览',
              icon: Icon(
                isApple
                    ? CupertinoIcons.doc_text_search
                    : Icons.preview_outlined,
                size: isApple ? 20 : null,
              ),
              onPressed: preparing.value || prepareError.value != null
                  ? null
                  : openPreview,
            ),
            if (asDialog && !isApple)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton.icon(
                  onPressed: canSubmit ? publish : null,
                  icon: submitting.value
                      ? AppActivityIndicator(
                          radius: 8,
                          strokeWidth: 2,
                          color: colorScheme.onSurfaceVariant,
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
    required FocusNode subjectFocusNode,
    required TextEditingController contentController,
    required FocusNode contentFocusNode,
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
                  focusNode: subjectFocusNode,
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
              focusNode: contentFocusNode,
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
    required FocusNode subjectFocusNode,
    required TextEditingController contentController,
    required FocusNode contentFocusNode,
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
            focusNode: subjectFocusNode,
            decoration: InputDecoration(
              labelText: "标题(可选)",
              suffixIcon: onShowTags != null
                  ? IconButton(
                      tooltip: '选择标签',
                      icon: const Icon(Icons.sell),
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
              focusNode: contentFocusNode,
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

  static String _markdownTooltip(bool enabled) =>
      enabled ? '关闭 Markdown' : '开启 Markdown';

  /// Material 风格底部工具栏。
  Widget _buildMaterialToolbar(
    BuildContext context, {
    required bool asDialog,
    required bool showAnonymous,
    required bool isAnonymous,
    required bool isMarkdown,
    required _BottomPanel? openPanel,
    required bool canSubmit,
    required bool submitting,
    required VoidCallback onToggleAnonymous,
    required VoidCallback onToggleMarkdown,
    required void Function(_BottomPanel panel, String title) onOpenPanel,
    required VoidCallback onPublish,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final toggleStyle = ButtonStyle(
      backgroundColor: WidgetStateProperty.fromMap({
        WidgetState.selected: colorScheme.secondaryContainer,
      }),
      foregroundColor: WidgetStateProperty.fromMap({
        WidgetState.selected: colorScheme.onSecondaryContainer,
      }),
    );

    return Row(
      mainAxisAlignment: asDialog
          ? MainAxisAlignment.spaceEvenly
          : MainAxisAlignment.start,
      children: [
        if (showAnonymous)
          IconButton(
            tooltip: isAnonymous ? '关闭匿名' : '开启匿名',
            isSelected: isAnonymous,
            style: toggleStyle,
            icon: const Icon(Icons.visibility_outlined),
            selectedIcon: const Icon(Icons.visibility_off),
            onPressed: onToggleAnonymous,
          ),
        IconButton(
          tooltip: '表情',
          isSelected: openPanel == _BottomPanel.emoticon,
          style: toggleStyle,
          icon: const Icon(Icons.emoji_emotions_outlined),
          selectedIcon: const Icon(Icons.emoji_emotions),
          onPressed: () => onOpenPanel(_BottomPanel.emoticon, '表情'),
        ),
        IconButton(
          tooltip: '格式',
          isSelected: openPanel == _BottomPanel.font,
          style: toggleStyle,
          icon: const Icon(Icons.text_fields),
          onPressed: () => onOpenPanel(_BottomPanel.font, '格式'),
        ),
        IconButton(
          tooltip: '附件',
          isSelected: openPanel == _BottomPanel.attachment,
          style: toggleStyle,
          icon: const Icon(Icons.attach_file),
          onPressed: () => onOpenPanel(_BottomPanel.attachment, '附件'),
        ),
        IconButton(
          tooltip: _markdownTooltip(isMarkdown),
          isSelected: isMarkdown,
          style: toggleStyle,
          icon: const MarkdownIcon(),
          onPressed: onToggleMarkdown,
        ),
        if (!asDialog) ...[
          const Spacer(),
          IconButton.filled(
            tooltip: '发送',
            style: IconButton.styleFrom(
              fixedSize: const Size.square(42),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            onPressed: canSubmit ? onPublish : null,
            icon: submitting
                ? AppActivityIndicator(
                    radius: 9,
                    strokeWidth: 2,
                    color: colorScheme.onSurfaceVariant,
                  )
                : const Icon(Icons.send, size: 20),
          ),
        ],
      ],
    );
  }

  /// Apple 风格底部工具栏：SF Symbols 图标；桌面弹窗内左侧紧凑排列工具并附带「匿名」胶囊和快捷键提示。
  Widget _buildAppleToolbar(
    BuildContext context, {
    required bool asDialog,
    required bool isMacOS,
    required bool showAnonymous,
    required bool isAnonymous,
    required bool isMarkdown,
    required _BottomPanel? openPanel,
    required VoidCallback onToggleAnonymous,
    required VoidCallback onToggleMarkdown,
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

    final markdownButton = IconButton(
      tooltip: _markdownTooltip(isMarkdown),
      isSelected: isMarkdown,
      icon: MarkdownIcon(
        size: asDialog ? 19 : 22,
        color: isMarkdown ? colorScheme.primary : inactiveColor,
      ),
      onPressed: onToggleMarkdown,
    );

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
          markdownButton,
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
          markdownButton,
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

/// 宽屏下面板（表情/格式/附件）与预览的居中对话框容器
class _PanelDialog extends StatelessWidget {
  final String title;
  final Widget child;
  final double? height;

  const _PanelDialog({required this.title, required this.child, this.height});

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
              height: height ?? 400,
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
        height: height ?? 420,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: textTheme.headlineSmallEmphasizedOrDefault,
                    ),
                  ),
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

/// 底部面板与软键盘互斥底槽的视图状态与操作接口。
class _BottomPanelSlot {
  const _BottomPanelSlot({
    required this.openPanel,
    required this.activePanel,
    required this.animation,
    required this.holdHeight,
    required this.panelTotalHeight,
    required this.toggle,
    required this.closeWithoutKeyboard,
  });

  final _BottomPanel? openPanel;
  final _BottomPanel? activePanel;
  final Animation<double> animation;
  final double holdHeight;
  final double panelTotalHeight;
  final void Function(_BottomPanel panel) toggle;
  final VoidCallback closeWithoutKeyboard;

  bool get isOpen => openPanel != null;
  bool get hasPanelVisual => isOpen || animation.value > 0;
  bool get hasBottomSlot => hasPanelVisual || holdHeight > 0;

  double slotHeight({
    required bool asDialog,
    required double viewInsetsBottom,
    required double viewBottomPadding,
  }) {
    if (asDialog) return 0;
    final panelSlotHeight = hasPanelVisual
        ? viewBottomPadding +
              Dimen.bottomPanelHeight *
                  Motion.emphasized.transform(animation.value)
        : 0.0;
    return math.max(viewInsetsBottom, math.max(panelSlotHeight, holdHeight));
  }
}

/// 协调发帖页底部面板展开/收起动画与软键盘进出时的底槽保高，避免高度叠加或下坠抖动。
_BottomPanelSlot _useBottomPanelSlot(
  BuildContext context, {
  required double viewInsetsBottom,
  required double viewBottomPadding,
  required FocusNode subjectFocusNode,
  required FocusNode contentFocusNode,
}) {
  final openPanel = useState<_BottomPanel?>(null);
  final lastPanel = useRef<_BottomPanel?>(null);
  final panelAnim = useAnimationController(
    duration: Motion.resolveDuration(context, Motion.durationShort4),
  );
  final holdBottomHeight = useState(0.0);
  final holdTimer = useRef<Timer?>(null);
  final wasKeyboardVisible = useRef(false);

  useEffect(
    () =>
        () => holdTimer.value?.cancel(),
    const [],
  );

  final panelTotalHeight = Dimen.bottomPanelHeight + viewBottomPadding;
  final keyboardVisible = viewInsetsBottom > 0;

  void cancelHold() {
    holdTimer.value?.cancel();
    holdTimer.value = null;
    holdBottomHeight.value = 0;
  }

  void startHold() {
    holdTimer.value?.cancel();
    holdBottomHeight.value = panelTotalHeight;
    holdTimer.value = Timer(const Duration(milliseconds: 350), () {
      if (context.mounted) cancelHold();
    });
  }

  void dismissToKeyboardHold({required bool hold}) {
    if (hold) startHold();
    openPanel.value = null;
    panelAnim.value = 0.0;
  }

  // 键盘弹出时收起底部面板；若键盘尚未升过面板高度，暂保底槽高度避免闪跳。
  if (keyboardVisible && !wasKeyboardVisible.value && openPanel.value != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      dismissToKeyboardHold(hold: viewInsetsBottom < panelTotalHeight);
    });
  }
  if (holdBottomHeight.value > 0 &&
      viewInsetsBottom >= holdBottomHeight.value) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      cancelHold();
    });
  }
  wasKeyboardVisible.value = keyboardVisible;

  void closeWithoutKeyboard() {
    cancelHold();
    openPanel.value = null;
    panelAnim.reverse();
  }

  void toggle(_BottomPanel panel) {
    if (openPanel.value == panel) {
      dismissToKeyboardHold(hold: true);
      if (subjectFocusNode.hasFocus || contentFocusNode.hasFocus) {
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      } else {
        contentFocusNode.requestFocus();
      }
    } else {
      cancelHold();
      final wasPanelOpen = openPanel.value != null;
      lastPanel.value = panel;
      openPanel.value = panel;
      if (keyboardVisible) {
        SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        // 键盘退场时面板直接在背后就位，由底槽取 max 高度自然衔接，避免叠加抖动。
        panelAnim.value = 1.0;
      } else if (!wasPanelOpen) {
        panelAnim.forward();
      }
    }
  }

  return _BottomPanelSlot(
    openPanel: openPanel.value,
    activePanel: openPanel.value ?? lastPanel.value,
    animation: panelAnim,
    holdHeight: holdBottomHeight.value,
    panelTotalHeight: panelTotalHeight,
    toggle: toggle,
    closeWithoutKeyboard: closeWithoutKeyboard,
  );
}
