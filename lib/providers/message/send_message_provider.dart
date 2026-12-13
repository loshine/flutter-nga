import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/providers/core/repository_providers.dart';

final _messageUserSeparator = RegExp(r'[\s,，]+');

class SendMessageState {
  final List<String> contacts;

  /// 页面打开时的初始收信人快照，用于判断用户是否修改过收信人列表。
  final List<String> initialContacts;

  /// 新对话：参与者只能看到自己的回复。
  final bool isolate;

  const SendMessageState({
    this.contacts = const [],
    this.initialContacts = const [],
    this.isolate = false,
  });

  bool get hasContactsChanged => !listEquals(contacts, initialContacts);

  SendMessageState copyWith({List<String>? contacts, bool? isolate}) {
    return SendMessageState(
      contacts: contacts ?? this.contacts,
      initialContacts: initialContacts,
      isolate: isolate ?? this.isolate,
    );
  }
}

/// 写短消息状态分桶键：按会话 [mid] 与预填收信人 [initialTo] 隔离，
/// 避免不同入口间串用状态，并让初始收信人在首帧即就绪。
typedef SendMessageKey = ({int? mid, String? initialTo});

List<String> _parseInitialContacts(int? mid, String? initialTo) {
  final isNew = mid == null || mid == 0;
  if (!isNew || initialTo == null) return const [];
  return List.unmodifiable(splitMessageUsers(initialTo).toSet());
}

class SendMessageNotifier extends Notifier<SendMessageState> {
  SendMessageNotifier(this.key);

  final SendMessageKey key;

  int? get mid => key.mid;

  @override
  SendMessageState build() {
    final initial = _parseInitialContacts(key.mid, key.initialTo);
    return SendMessageState(contacts: initial, initialContacts: initial);
  }

  /// 添加收信人，支持一次输入多个（空格或逗号分隔），重复的忽略。
  void add(String input) {
    final added = splitMessageUsers(input);
    if (added.isEmpty) return;
    state = state.copyWith(contacts: {...state.contacts, ...added}.toList());
  }

  void remove(String contact) {
    final newContacts = List<String>.from(state.contacts)
      ..removeWhere((element) => element == contact);
    state = state.copyWith(contacts: newContacts);
  }

  void setIsolate(bool value) {
    state = state.copyWith(isolate: value);
  }

  /// 发送失败时抛出异常，由页面提示。
  Future<void> send(String subject, String content) {
    return ref
        .read(messageRepositoryProvider)
        .sendMessage(
          mid,
          state.contacts,
          subject,
          content,
          isolate: state.isolate,
        );
  }
}

/// 拆分用户输入的多个 UID / 用户名（空格、英文或中文逗号分隔）。
List<String> splitMessageUsers(String input) => input
    .split(_messageUserSeparator)
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList();

final sendMessageProvider = NotifierProvider.autoDispose
    .family<SendMessageNotifier, SendMessageState, SendMessageKey>(
      SendMessageNotifier.new,
    );
