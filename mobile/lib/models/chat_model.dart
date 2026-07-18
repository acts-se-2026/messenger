class UserInfo {
  final String id;
  final String username;

  const UserInfo({required this.id, required this.username});

  factory UserInfo.fromJson(Map<String, dynamic> j) =>
      UserInfo(id: j['id'] as String, username: j['username'] as String);
}

class MessageModel {
  final String messageId;
  final String chatId;
  final String senderId;
  final int seq;
  final String content;
  final DateTime createdAt;

  const MessageModel({
    required this.messageId,
    required this.chatId,
    required this.senderId,
    required this.seq,
    required this.content,
    required this.createdAt,
  });

  factory MessageModel.fromJson(Map<String, dynamic> j) => MessageModel(
        messageId: j['messageId'] as String,
        chatId: j['chatId'] as String,
        senderId: j['senderId'] as String,
        seq: (j['seq'] as num).toInt(),
        content: (j['content'] as String?) ?? '',
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
      );
}

class ChatModel {
  final String id;
  final List<UserInfo> chatters;
  MessageModel? lastMessage;

  // True when this chat was created as a group (3+ members at creation) or
  // is persisted as a group in GroupPrefs. Does NOT reset when members leave.
  bool isGroupChat;

  ChatModel({
    required this.id,
    required this.chatters,
    this.lastMessage,
    bool? isGroupChat,
  }) : isGroupChat = isGroupChat ?? chatters.length > 2;

  factory ChatModel.fromJson(Map<String, dynamic> j) {
    final chatters = (j['chatters'] as List<dynamic>)
        .map((e) => UserInfo.fromJson(e as Map<String, dynamic>))
        .toList();
    return ChatModel(
      id: j['id'] as String,
      chatters: chatters,
      lastMessage: j['lastMessage'] != null
          ? MessageModel.fromJson(j['lastMessage'] as Map<String, dynamic>)
          : null,
      // Default: group if 3+ members. Overridden later from GroupPrefs.
      isGroupChat: chatters.length > 2,
    );
  }

  bool get isGroup => isGroupChat;

  String? usernameFor(String userId) {
    for (final u in chatters) {
      if (u.id == userId) return u.username;
    }
    return null;
  }

  String displayName(String myUserId) {
    final others = chatters.where((u) => u.id != myUserId).toList();
    if (others.isEmpty) return '(Just me)';
    return others.map((u) => u.username).join(', ');
  }

  String initials(String myUserId) {
    final name = displayName(myUserId);
    final parts = name.trim().split(' ');
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.isNotEmpty ? name[0].toUpperCase() : '?';
  }
}
