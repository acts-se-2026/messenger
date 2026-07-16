import 'dart:async';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../crypto/e2ee_service.dart';
import '../models/chat_model.dart';
import '../models/encrypted_message_model.dart';
import '../services/chat_service.dart';
import '../services/http_service.dart';
import '../services/key_service.dart';
import '../services/signalr_service.dart';
import 'group_info_screen.dart';

class ChatScreen extends StatefulWidget {
  final ChatModel chat;
  final String myUserId;

  const ChatScreen({super.key, required this.chat, required this.myUserId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _msgController = TextEditingController();
  final _scrollController = ScrollController();
  List<MessageModel> _messages = [];
  bool _loading = true;
  bool _sending = false;
  String? _sendError;

  final Map<String, String> _knownNames = {};
  bool _isDeleting = false;
  final Map<String, String> _decryptedContent = {};

  StreamSubscription<MessageModel>? _msgSub;
  StreamSubscription<EncryptedMessageModel>? _encryptedMsgSub;
  StreamSubscription<UserAddedEvent>? _userAddedSub;
  StreamSubscription<UserRemovedEvent>? _userRemovedSub;
  StreamSubscription<String>? _chatDeletedSub;

  void _rebuildNameCache() {
    for (final u in widget.chat.chatters) {
      _knownNames.putIfAbsent(u.id, () => u.username);
    }
  }

  Future<void> _refreshChatters() async {
    try {
      final chats = await ChatService.instance.getChats();
      if (!mounted) return;
      final updated = chats.firstWhere(
        (c) => c.id == widget.chat.id,
        orElse: () => widget.chat,
      );
      if (identical(updated, widget.chat)) return;
      setState(() {
        widget.chat.chatters
          ..clear()
          ..addAll(updated.chatters);
        if (updated.chatters.length > 2) widget.chat.isGroupChat = true;
        _rebuildNameCache();
      });
    } catch (_) {}
  }

  Future<String> _decryptEncryptedMessage(EncryptedMessageModel msg) async {
    try {
      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null) return '🔒 Encrypted';
      final senderProfile =
          await KeyService.instance.getCryptoProfile(msg.senderId);
      if (senderProfile == null) return '🔒 Encrypted';
      return await E2eeService.instance.decryptMessage(
        message: msg,
        ownIdentity: identity,
        senderProfile: senderProfile,
      );
    } catch (_) {
      return '🔒 Encrypted';
    }
  }

  Future<bool> _sendEncrypted(String text) async {
    try {
      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null) return false;

      Future<bool> tryWithSnapshot(ChatCryptoSnapshot snap) async {
        final messageId = const Uuid().v4();
        final payload = await E2eeService.instance.encryptMessage(
          messageId: messageId,
          chatId: widget.chat.id,
          senderId: widget.myUserId,
          senderKeyVersion: KeyService.keyVersion,
          membershipVersion: snap.membershipVersion,
          plaintext: text,
          senderIdentity: identity,
          chatMembers: snap.members,
        );
        return ChatService.instance
            .sendEncryptedMessage(widget.chat.id, payload);
      }

      var snapshot =
          await ChatService.instance.getChatCryptoSnapshot(widget.chat.id);
      if (snapshot == null) return false;
      if (await tryWithSnapshot(snapshot)) return true;
      // Retry once in case membership changed (409 stale version)
      snapshot =
          await ChatService.instance.getChatCryptoSnapshot(widget.chat.id);
      if (snapshot == null) return false;
      return tryWithSnapshot(snapshot);
    } catch (_) {
      return false;
    }
  }

  Future<void> _handleIncomingEncryptedMessage(
      EncryptedMessageModel msg) async {
    if (_messages.any((m) => m.messageId == msg.messageId)) return;
    final content = await _decryptEncryptedMessage(msg);
    if (!mounted) return;
    setState(() {
      _messages.add(msg.toMessageModel());
      _decryptedContent[msg.messageId] = content;
    });
    _scrollToBottom();
  }

  @override
  void initState() {
    super.initState();

    _msgSub = SignalRService.instance.onMessage.listen((msg) {
      if (msg.chatId != widget.chat.id || !mounted) return;
      if (_messages.any((m) => m.messageId == msg.messageId)) return;
      if (msg.content.isEmpty) return; // encrypted message — handled by encrypted stream
      setState(() => _messages.add(msg));
      _scrollToBottom();
    });

    _encryptedMsgSub =
        SignalRService.instance.onEncryptedMessage.listen((em) {
      if (em.chatId != widget.chat.id || !mounted) return;
      _handleIncomingEncryptedMessage(em);
    });

    _userAddedSub = SignalRService.instance.onUserAdded.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      _refreshChatters();
    });

    _userRemovedSub = SignalRService.instance.onUserRemoved.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      if (event.userId == widget.myUserId) {
        _showInfoDialog(
          title: 'Removed',
          message: 'You were removed from this group.',
        );
      } else {
        setState(
            () => widget.chat.chatters.removeWhere((u) => u.id == event.userId));
      }
    });

    _chatDeletedSub = SignalRService.instance.onChatDeleted.listen((chatId) {
      if (chatId != widget.chat.id || !mounted) return;
      if (_isDeleting) return;
      _showInfoDialog(
        title: 'Conversation Deleted',
        message: 'This conversation has been deleted.',
      );
    });

    _loadMessages();
  }

  @override
  void dispose() {
    _msgSub?.cancel();
    _encryptedMsgSub?.cancel();
    _userAddedSub?.cancel();
    _userRemovedSub?.cancel();
    _chatDeletedSub?.cancel();
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _showInfoDialog({required String title, required String message}) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadMessages() async {
    _rebuildNameCache();
    KeyService.instance
        .getCryptoProfiles(widget.chat.chatters.map((u) => u.id).toList())
        .ignore();
    try {
      final results = await Future.wait([
        ChatService.instance.getMessages(widget.chat.id),
        ChatService.instance.getEncryptedMessages(widget.chat.id),
      ]);

      final plainMsgs = results[0] as List<MessageModel>;
      final encMsgs = results[1] as List<EncryptedMessageModel>;

      if (!mounted) return;

      // Decrypt encrypted messages
      final decrypted = <String, String>{};
      for (final em in encMsgs) {
        decrypted[em.messageId] = await _decryptEncryptedMessage(em);
      }

      if (!mounted) return;

      // Convert encrypted messages to MessageModel, keyed by messageId
      final encAsPlain = {
        for (final em in encMsgs) em.messageId: em.toMessageModel()
      };

      // Merge: skip plaintext messages with empty content (they are old
      // encrypted messages whose content was stored as null/empty)
      final merged = <MessageModel>[
        ...plainMsgs.where(
            (m) => m.content.isNotEmpty || !encAsPlain.containsKey(m.messageId)),
        ...encAsPlain.values,
      ];

      // Deduplicate by messageId, keeping first occurrence
      final seen = <String>{};
      final unique = <MessageModel>[];
      for (final m in merged) {
        if (seen.add(m.messageId)) unique.add(m);
      }

      unique.sort((a, b) => a.seq.compareTo(b.seq));

      setState(() {
        _messages = unique;
        _decryptedContent.addAll(decrypted);
        _loading = false;
      });
      _scrollToBottom();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _msgController.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() {
      _sending = true;
      _sendError = null;
    });
    _msgController.clear();

    try {
      final encrypted = await _sendEncrypted(text);
      if (!encrypted) {
        await SignalRService.instance.sendMessage(widget.chat.id, text);
      }
    } catch (_) {
      if (mounted) {
        _msgController.text = text;
        setState(() => _sendError = 'Failed to send. Check your connection.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Chat'),
        content:
            const Text('Delete this conversation? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    _isDeleting = true;
    try {
      final success = await ChatService.instance.deleteChat(widget.chat.id);
      if (!mounted) return;
      if (success) {
        Navigator.pop(context, 'deleted');
      } else {
        _isDeleting = false;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not delete chat.')),
        );
      }
    } on ConnectionException {
      _isDeleting = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to connect.')),
        );
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              child: Text(
                widget.chat.initials(widget.myUserId),
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                widget.chat.displayName(widget.myUserId),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          if (widget.chat.isGroupChat)
            IconButton(
              icon: const Icon(Icons.group),
              tooltip: 'Group Info',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GroupInfoScreen(
                      chat: widget.chat,
                      myUserId: widget.myUserId,
                    ),
                  ),
                );
                if (mounted) {
                  setState(() => _rebuildNameCache());
                }
              },
            )
          else
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'delete') _deleteChat();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete Chat'),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? Center(
                        child: Text(
                          'No messages yet.\nSay hi!',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey[600]),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(
                            vertical: 12, horizontal: 8),
                        itemCount: _messages.length,
                        itemBuilder: (_, i) {
                          final msg = _messages[i];
                          final isMe = msg.senderId == widget.myUserId;
                          final displayContent =
                              _decryptedContent[msg.messageId] ??
                                  (msg.content.isEmpty
                                      ? '🔒 Encrypted'
                                      : msg.content);
                          return _MessageBubble(
                            message: msg,
                            isMe: isMe,
                            senderName: widget.chat.isGroupChat && !isMe
                                ? _knownNames[msg.senderId]
                                : null,
                            displayContent: displayContent,
                          );
                        },
                      ),
          ),
          if (_sendError != null)
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                _sendError!,
                style: const TextStyle(color: Colors.red, fontSize: 12),
              ),
            ),
          _MessageInput(
            controller: _msgController,
            sending: _sending,
            onSend: _send,
          ),
        ],
      ),
    );
  }
}

// ─── Message bubble ───────────────────────────────────────────────────────────

class _MessageBubble extends StatelessWidget {
  final MessageModel message;
  final bool isMe;
  final String? senderName;
  final String displayContent;

  const _MessageBubble({
    required this.message,
    required this.isMe,
    required this.displayContent,
    this.senderName,
  });

  String _formatTime(DateTime t) {
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bubbleColor =
        isMe ? scheme.primary : scheme.surfaceContainerHighest;
    final textColor = isMe ? scheme.onPrimary : scheme.onSurface;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (senderName != null)
            Padding(
              padding: const EdgeInsets.only(left: 14, bottom: 2),
              child: Text(
                senderName!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey[600],
                ),
              ),
            ),
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.75,
            ),
            margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
            padding:
                const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(isMe ? 18 : 4),
                bottomRight: Radius.circular(isMe ? 4 : 18),
              ),
            ),
            child: Column(
              crossAxisAlignment:
                  isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Text(
                  displayContent,
                  style: TextStyle(color: textColor, fontSize: 16),
                ),
                const SizedBox(height: 3),
                Text(
                  _formatTime(message.createdAt),
                  style: TextStyle(
                    color: textColor.withValues(alpha: 0.6),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Message input bar ────────────────────────────────────────────────────────

class _MessageInput extends StatelessWidget {
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  const _MessageInput({
    required this.controller,
    required this.sending,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                minLines: 1,
                maxLines: 5,
                decoration: InputDecoration(
                  hintText: 'Message...',
                  filled: true,
                  fillColor: scheme.surfaceContainerHighest,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Material(
              color: sending
                  ? scheme.primary.withValues(alpha: 0.5)
                  : scheme.primary,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: sending ? null : onSend,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: sending
                      ? SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: scheme.onPrimary,
                          ),
                        )
                      : Icon(Icons.send, color: scheme.onPrimary, size: 22),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}