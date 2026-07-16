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
        content: j['content'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
      );
}

class ChatModel {
  final String id;
  final List<UserInfo> chatters;
  MessageModel? lastMessage;

  ChatModel({
    required this.id,
    required this.chatters,
    this.lastMessage,
  });

  factory ChatModel.fromJson(Map<String, dynamic> j) => ChatModel(
        id: j['id'] as String,
        chatters: (j['chatters'] as List<dynamic>)
            .map((e) => UserInfo.fromJson(e as Map<String, dynamic>))
            .toList(),
        lastMessage: j['lastMessage'] != null
            ? MessageModel.fromJson(j['lastMessage'] as Map<String, dynamic>)
            : null,
      );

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
