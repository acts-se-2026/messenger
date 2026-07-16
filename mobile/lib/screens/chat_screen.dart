import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../crypto/e2ee_service.dart';
import '../models/chat_model.dart';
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

  // Persists sender names even after users are kicked/leave, so old
  // message bubbles continue to show who sent them.
  final Map<String, String> _knownNames = {};

  // True while we are the ones deleting this chat — suppresses the SignalR
  // "chat deleted" info dialog so we don't get stuck waiting to tap OK.
  bool _isDeleting = false;

  // Maps messageId → decrypted plaintext so the ListView can stay sync.
  final Map<String, String> _decryptedContent = {};

  StreamSubscription<MessageModel>? _msgSub;
  StreamSubscription<UserAddedEvent>? _userAddedSub;
  StreamSubscription<UserRemovedEvent>? _userRemovedSub;
  StreamSubscription<String>? _chatDeletedSub;

  void _rebuildNameCache() {
    for (final u in widget.chat.chatters) {
      _knownNames.putIfAbsent(u.id, () => u.username);
    }
  }

  // Fetches the latest chatters from the API and updates widget.chat in-place.
  // Called when UserAdded fires — the event payload is unreliable (backend bug).
  Future<void> _refreshChatters() async {
    try {
      final chats = await ChatService.instance.getChats();
      if (!mounted) return;
      final updated = chats.firstWhere(
        (c) => c.id == widget.chat.id,
        orElse: () => widget.chat,
      );
      if (identical(updated, widget.chat)) return; // chat not found
      setState(() {
        widget.chat.chatters
          ..clear()
          ..addAll(updated.chatters);
        if (updated.chatters.length > 2) widget.chat.isGroupChat = true;
        _rebuildNameCache();
      });
    } catch (_) {}
  }

  /// Decrypts a single message. Returns the plaintext, or the raw content if
  /// the message is not encrypted, or '🔒 Encrypted' if decryption fails.
  Future<String> _decryptSingle(MessageModel msg) async {
    final raw = msg.content;
    if (!raw.startsWith('{')) return raw;
    try {
      final payload = jsonDecode(raw) as Map<String, dynamic>;
      if (payload['protocolVersion'] is! int) return raw;
      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null) return '🔒 Encrypted';
      final senderProfile =
          await KeyService.instance.getCryptoProfile(msg.senderId);
      if (senderProfile == null) return '🔒 Encrypted';
      return await E2eeService.instance.decryptMessage(
        message: payload,
        ownIdentity: identity,
        myUserId: widget.myUserId,
        senderProfile: senderProfile,
      );
    } catch (_) {
      return '🔒 Encrypted';
    }
  }

  /// Encrypts [text] for all chat members.
  /// Falls back to the original plaintext if any member has no key profile yet
  /// or if encryption fails for any reason.
  Future<String> _encryptOrPlaintext(String text) async {
    try {
      final identity = await KeyService.instance.ensureIdentity();
      final memberIds = widget.chat.chatters.map((u) => u.id).toList();
      final profiles = await KeyService.instance.getCryptoProfiles(memberIds);
      if (profiles.length < memberIds.length) return text;
      final messageId = const Uuid().v4();
      final payload = await E2eeService.instance.encryptMessage(
        messageId: messageId,
        chatId: widget.chat.id,
        senderId: widget.myUserId,
        plaintext: text,
        senderIdentity: identity,
        chatMembers: profiles,
      );
      return jsonEncode(payload);
    } catch (_) {
      return text;
    }
  }

  /// Decrypts a newly-arrived message then adds it to the UI state.
  Future<void> _handleIncomingMessage(MessageModel msg) async {
    final content = await _decryptSingle(msg);
    if (!mounted) return;
    setState(() {
      _messages.add(msg);
      _decryptedContent[msg.messageId] = content;
    });
    _scrollToBottom();
  }

  @override
  void initState() {
    super.initState();

    _msgSub = SignalRService.instance.onMessage.listen((msg) {
      if (msg.chatId != widget.chat.id || !mounted) return;
      _handleIncomingMessage(msg);
    });

    _userAddedSub = SignalRService.instance.onUserAdded.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      // Backend sends the adder's info — ignore payload, fetch correct data.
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
      // If we initiated the delete, _deleteChat() already handles navigation.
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
              Navigator.pop(context); // close dialog
              Navigator.pop(context); // go back to home
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadMessages() async {
    _rebuildNameCache();
    // Warm the key cache in the background while we fetch messages.
    KeyService.instance
        .getCryptoProfiles(widget.chat.chatters.map((u) => u.id).toList())
        .ignore();
    try {
      final msgs = await ChatService.instance.getMessages(widget.chat.id);
      if (!mounted) return;
      final decrypted = <String, String>{};
      for (final msg in msgs) {
        decrypted[msg.messageId] = await _decryptSingle(msg);
      }
      if (mounted) {
        setState(() {
          _messages = msgs;
          _decryptedContent.addAll(decrypted);
          _loading = false;
        });
        _scrollToBottom();
      }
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
      final content = await _encryptOrPlaintext(text);
      await SignalRService.instance.sendMessage(widget.chat.id, content);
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
        // Pass 'deleted' back so HomeScreen can remove the chat immediately
        // without waiting for the SignalR event.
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
                          return _MessageBubble(
                            message: msg,
                            isMe: isMe,
                            senderName: widget.chat.isGroupChat && !isMe
                                ? _knownNames[msg.senderId]
                                : null,
                            displayContent: _decryptedContent[msg.messageId] ??
                                msg.content,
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
