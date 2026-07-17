import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../crypto/crypto_profile.dart';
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

  // Persisted local-only overrides (keyed per user+chat in SharedPreferences).
  final Map<String, String> _localEdits = {};   // messageId → edited text
  final Set<String> _localDeletes = {};          // messageIds hidden locally

  // Reply / edit overlay state
  MessageModel? _replyingTo;
  String? _replyPreviewText;
  MessageModel? _editingMessage;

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
      if (identity == null) {
        debugPrint('[E2EE] no local identity for msg ${msg.messageId}');
        return '🔒 Encrypted';
      }

      // For own messages, use local keys for signature verification so there's
      // no failure when local keys differ from what the server currently has.
      final CryptoProfile senderProfile;
      if (msg.senderId == widget.myUserId) {
        senderProfile = CryptoProfile(
          userId: widget.myUserId,
          keyVersion: KeyService.keyVersion,
          encryptionPublicKey: base64Encode(identity.encryptionPublicKey),
          signingPublicKey: base64Encode(identity.signingPublicKey),
        );
      } else {
        final fetched = await KeyService.instance.getCryptoProfile(msg.senderId);
        if (fetched == null) {
          debugPrint('[E2EE] sender profile null for ${msg.senderId}');
          return '🔒 Encrypted';
        }
        senderProfile = fetched;
      }

      return await E2eeService.instance.decryptMessage(
        message: msg,
        ownIdentity: identity,
        senderProfile: senderProfile,
      );
    } catch (e) {
      debugPrint('[E2EE] decrypt failed for ${msg.messageId}: $e');
      return '🔒 Encrypted';
    }
  }

  Future<bool> _sendEncrypted(String text) async {
    try {
      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null) return false;

      // Build a CryptoProfile from our LOCAL keys so the envelope we create for
      // ourselves is decryptable with our local private key, regardless of what
      // the server currently has registered as our public key.
      final localProfile = CryptoProfile(
        userId: widget.myUserId,
        keyVersion: KeyService.keyVersion,
        encryptionPublicKey: base64Encode(identity.encryptionPublicKey),
        signingPublicKey: base64Encode(identity.signingPublicKey),
      );

      Future<bool> tryWithSnapshot(ChatCryptoSnapshot snap) async {
        final messageId = const Uuid().v4();
        // Replace the sender's server profile with the local one; add it if absent.
        final members = snap.members
            .map((m) => m.userId == widget.myUserId ? localProfile : m)
            .toList();
        if (!members.any((m) => m.userId == widget.myUserId)) {
          members.add(localProfile);
        }
        final payload = await E2eeService.instance.encryptMessage(
          messageId: messageId,
          chatId: widget.chat.id,
          senderId: widget.myUserId,
          senderKeyVersion: KeyService.keyVersion,
          membershipVersion: snap.membershipVersion,
          plaintext: text,
          senderIdentity: identity,
          chatMembers: members,
        );
        return ChatService.instance
            .sendEncryptedMessage(widget.chat.id, payload);
      }

      var snapshot =
          await ChatService.instance.getChatCryptoSnapshot(widget.chat.id);
      if (snapshot == null) return false;
      if (await tryWithSnapshot(snapshot)) return true;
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
    if (_localDeletes.contains(msg.messageId)) return;
    final content = await _decryptEncryptedMessage(msg);
    if (!mounted) return;

    // Command message — apply silently, never show as a bubble.
    if (content.startsWith(_cmdPrefix)) {
      setState(() => _applyCommandContent(content));
      return;
    }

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
      if (msg.content.isEmpty) return;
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

  String get _editKey =>
      'local_edits_${widget.myUserId}_${widget.chat.id}';
  String get _deleteKey =>
      'local_deletes_${widget.myUserId}_${widget.chat.id}';

  Future<void> _loadLocalOverrides() async {
    final prefs = await SharedPreferences.getInstance();
    final editsJson = prefs.getString(_editKey);
    final deletesJson = prefs.getString(_deleteKey);
    if (editsJson != null) {
      _localEdits.addAll(
          Map<String, String>.from(jsonDecode(editsJson) as Map));
    }
    if (deletesJson != null) {
      _localDeletes.addAll(
          (jsonDecode(deletesJson) as List).cast<String>());
    }
  }

  Future<void> _saveLocalEdits() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_editKey, jsonEncode(_localEdits));
  }

  Future<void> _saveLocalDeletes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deleteKey, jsonEncode(_localDeletes.toList()));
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

  // ─── Command messages ─────────────────────────────────────────────────────────
  // Edit/delete are propagated to other users by sending a special encrypted
  // message whose plaintext starts with \x1b (ESC). These messages are never
  // shown as chat bubbles; they silently update the recipient's local state.

  static const _cmdPrefix = '\x1b';

  void _applyCommandContent(String content) {
    try {
      if (!content.startsWith(_cmdPrefix)) return;
      final json = jsonDecode(content.substring(1)) as Map<String, dynamic>;
      final op = json['op'] as String?;
      final id = json['id'] as String?;
      if (op == null || id == null) return;
      if (op == 'del') {
        _localDeletes.add(id);
        _messages.removeWhere((m) => m.messageId == id);
        _decryptedContent.remove(id);
        _localEdits.remove(id);
      } else if (op == 'edit') {
        final text = json['text'] as String?;
        if (text != null) _localEdits[id] = text;
      }
    } catch (_) {}
  }

  Future<void> _sendCommandEncrypted(String op, String targetId,
      [String? text]) async {
    try {
      final payload = <String, dynamic>{'op': op, 'id': targetId};
      if (text != null) payload['text'] = text;
      final cmd = jsonEncode(payload);
      await _sendEncrypted('$_cmdPrefix$cmd');
      // No plaintext fallback — commands must stay private.
    } catch (_) {}
  }

  Future<void> _loadMessages() async {
    _rebuildNameCache();
    await _loadLocalOverrides();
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

      final decrypted = <String, String>{};
      for (final em in encMsgs) {
        decrypted[em.messageId] = await _decryptEncryptedMessage(em);
      }

      if (!mounted) return;

      // Separate command messages (invisible) from regular messages.
      final regularEncMsgs = <EncryptedMessageModel>[];
      for (final em in encMsgs) {
        final text = decrypted[em.messageId] ?? '';
        if (text.startsWith(_cmdPrefix)) {
          _applyCommandContent(text); // updates _localDeletes / _localEdits
        } else {
          regularEncMsgs.add(em);
        }
      }

      final encAsPlain = {
        for (final em in regularEncMsgs) em.messageId: em.toMessageModel()
      };

      final merged = <MessageModel>[
        ...plainMsgs.where(
            (m) => m.content.isNotEmpty || !encAsPlain.containsKey(m.messageId)),
        ...encAsPlain.values,
      ];

      final seen = <String>{};
      final unique = <MessageModel>[];
      for (final m in merged) {
        if (seen.add(m.messageId)) unique.add(m);
      }

      unique.sort((a, b) => a.seq.compareTo(b.seq));

      // Apply persistent local deletes so hidden messages stay hidden.
      final visible =
          unique.where((m) => !_localDeletes.contains(m.messageId)).toList();

      setState(() {
        _messages = visible;
        _decryptedContent.addAll(decrypted);
        _loading = false;
      });
      _scrollToBottom();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ─── Display item list with date separators ──────────────────────────────────

  List<Object> _buildDisplayItems() {
    final items = <Object>[];
    DateTime? lastDay;
    for (final msg in _messages) {
      final day = DateTime(
          msg.createdAt.year, msg.createdAt.month, msg.createdAt.day);
      if (lastDay == null || day != lastDay) {
        items.add(day);
        lastDay = day;
      }
      items.add(msg);
    }
    return items;
  }

  String _formatDateLabel(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    if (day == today) return 'Today';
    if (day == yesterday) return 'Yesterday';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final m = months[day.month - 1];
    if (day.year == now.year) return '${day.day} $m';
    return '${day.day} $m ${day.year}';
  }

  // ─── Reply / Edit / Delete actions ───────────────────────────────────────────

  String _displayTextFor(MessageModel msg) {
    if (_localEdits.containsKey(msg.messageId)) return _localEdits[msg.messageId]!;
    return _decryptedContent[msg.messageId] ??
        (msg.content.isEmpty ? '🔒 Encrypted' : msg.content);
  }

  void _startReply(MessageModel msg) {
    setState(() {
      _replyingTo = msg;
      _replyPreviewText = _displayTextFor(msg);
      _editingMessage = null;
    });
  }

  void _startEdit(MessageModel msg) {
    final current = _displayTextFor(msg);
    if (current == '🔒 Encrypted') return;
    setState(() {
      _editingMessage = msg;
      _replyingTo = null;
      _replyPreviewText = null;
    });
    _msgController.text = current;
  }

  void _confirmDelete(MessageModel msg) {
    showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Message'),
        content: const Text(
            'Delete this message for everyone in this chat?'),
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
    ).then((confirmed) {
      if (confirmed == true && mounted) {
        final id = msg.messageId;
        setState(() {
          _messages.removeWhere((m) => m.messageId == id);
          _decryptedContent.remove(id);
          _localDeletes.add(id);
        });
        _saveLocalDeletes();
        _sendCommandEncrypted('del', id).ignore();
      }
    });
  }

  void _showMessageOptions(MessageModel msg) {
    final isMe = msg.senderId == widget.myUserId;
    final canEdit = _displayTextFor(msg) != '🔒 Encrypted';
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.reply_rounded),
              title: const Text('Reply'),
              onTap: () {
                Navigator.pop(context);
                _startReply(msg);
              },
            ),
            if (isMe && canEdit)
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Edit'),
                onTap: () {
                  Navigator.pop(context);
                  _startEdit(msg);
                },
              ),
            if (isMe)
              ListTile(
                leading: Icon(Icons.delete_rounded,
                    color: Theme.of(context).colorScheme.error),
                title: Text('Delete',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error)),
                onTap: () {
                  Navigator.pop(context);
                  _confirmDelete(msg);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // ─── Send ─────────────────────────────────────────────────────────────────────

  Future<void> _send() async {
    final text = _msgController.text.trim();
    if (text.isEmpty || _sending) return;

    // Apply local edit — persisted locally and broadcast to other chat members.
    if (_editingMessage != null) {
      final editing = _editingMessage!;
      setState(() {
        _localEdits[editing.messageId] = text;
        _decryptedContent[editing.messageId] = text;
        _editingMessage = null;
        _replyingTo = null;
        _replyPreviewText = null;
      });
      _msgController.clear();
      _saveLocalEdits();
      _sendCommandEncrypted('edit', editing.messageId, text).ignore();
      return;
    }

    // Build text with optional reply quote prefix
    String finalText = text;
    if (_replyingTo != null && _replyPreviewText != null) {
      final senderName = _knownNames[_replyingTo!.senderId] ?? 'Unknown';
      final snippet = _replyPreviewText!.length > 60
          ? '${_replyPreviewText!.substring(0, 60)}...'
          : _replyPreviewText!;
      finalText = '> $senderName: $snippet\n\n$text';
    }

    setState(() {
      _sending = true;
      _sendError = null;
      _replyingTo = null;
      _replyPreviewText = null;
    });
    _msgController.clear();

    try {
      final encrypted = await _sendEncrypted(finalText);
      if (!encrypted) {
        await SignalRService.instance.sendMessage(widget.chat.id, finalText);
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

  // ─── Delete chat ──────────────────────────────────────────────────────────────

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

  // ─── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final displayItems = _buildDisplayItems();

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
                        itemCount: displayItems.length,
                        itemBuilder: (_, i) {
                          final item = displayItems[i];

                          if (item is DateTime) {
                            return _DateSeparator(
                                label: _formatDateLabel(item));
                          }

                          final msg = item as MessageModel;
                          final isMe = msg.senderId == widget.myUserId;
                          final displayContent = _displayTextFor(msg);

                          return _MessageBubble(
                            message: msg,
                            isMe: isMe,
                            senderName: widget.chat.isGroupChat && !isMe
                                ? _knownNames[msg.senderId]
                                : null,
                            displayContent: displayContent,
                            onOptions: () => _showMessageOptions(msg),
                            onDoubleTap: () => _startReply(msg),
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
          if (_replyingTo != null)
            _ReplyBar(
              senderName: _knownNames[_replyingTo!.senderId] ?? 'Unknown',
              previewText: _replyPreviewText ?? '',
              onCancel: () => setState(() {
                _replyingTo = null;
                _replyPreviewText = null;
              }),
            ),
          if (_editingMessage != null)
            _EditBar(
              onCancel: () => setState(() {
                _editingMessage = null;
                _msgController.clear();
              }),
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

// ─── Date separator ───────────────────────────────────────────────────────────

class _DateSeparator extends StatelessWidget {
  final String label;

  const _DateSeparator({required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

// ─── Reply bar ────────────────────────────────────────────────────────────────

class _ReplyBar extends StatelessWidget {
  final String senderName;
  final String previewText;
  final VoidCallback onCancel;

  const _ReplyBar({
    required this.senderName,
    required this.previewText,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border(
            top: BorderSide(
                color: scheme.outline.withValues(alpha: 0.25), width: 1)),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Replying to $senderName',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  previewText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

// ─── Edit bar ─────────────────────────────────────────────────────────────────

class _EditBar extends StatelessWidget {
  final VoidCallback onCancel;

  const _EditBar({required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border(
            top: BorderSide(
                color: scheme.outline.withValues(alpha: 0.25), width: 1)),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.tertiary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Edit message',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.tertiary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Visible to everyone in this chat',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: onCancel,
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
  final VoidCallback? onOptions;
  final VoidCallback? onDoubleTap;

  const _MessageBubble({
    required this.message,
    required this.isMe,
    required this.displayContent,
    this.senderName,
    this.onOptions,
    this.onDoubleTap,
  });

  String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  // Detect reply format: '> SenderName: snippet\n\nActual text'
  bool get _isReply =>
      displayContent.startsWith('> ') && displayContent.contains('\n\n');

  // Full quote line: 'SenderName: snippet'
  String get _quoteRaw {
    final idx = displayContent.indexOf('\n\n');
    return displayContent.substring(2, idx); // skip '> '
  }

  // 'SenderName' portion of the quote
  String get _quoteSender {
    final idx = _quoteRaw.indexOf(': ');
    return idx == -1 ? '' : _quoteRaw.substring(0, idx);
  }

  // 'snippet' portion of the quote
  String get _quoteBody {
    final idx = _quoteRaw.indexOf(': ');
    return idx == -1 ? _quoteRaw : _quoteRaw.substring(idx + 2);
  }

  String get _mainText {
    final idx = displayContent.indexOf('\n\n');
    return displayContent.substring(idx + 2);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bubbleColor =
        isMe ? scheme.primary : scheme.surfaceContainerHighest;
    final textColor = isMe ? scheme.onPrimary : scheme.onSurface;

    final borderRadius = BorderRadius.only(
      topLeft: const Radius.circular(18),
      topRight: const Radius.circular(18),
      bottomLeft: Radius.circular(isMe ? 18 : 4),
      bottomRight: Radius.circular(isMe ? 4 : 18),
    );

    final bubbleContent = Column(
      crossAxisAlignment:
          isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (_isReply)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            decoration: BoxDecoration(
              color: isMe
                  ? Colors.white.withValues(alpha: 0.22)
                  : scheme.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border(
                left: BorderSide(
                  color: isMe ? Colors.white : scheme.primary,
                  width: 3.5,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_quoteSender.isNotEmpty)
                  Text(
                    _quoteSender,
                    style: TextStyle(
                      color: isMe ? Colors.white : scheme.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (_quoteSender.isNotEmpty) const SizedBox(height: 2),
                Text(
                  _quoteBody,
                  style: TextStyle(
                    color: textColor.withValues(alpha: 0.75),
                    fontSize: 13,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        Text(
          _isReply ? _mainText : displayContent,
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
    );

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
            // Material provides the background so InkWell ripple is visible.
            child: Material(
              color: bubbleColor,
              borderRadius: borderRadius,
              child: InkWell(
                borderRadius: borderRadius,
                onLongPress: onOptions,
                onDoubleTap: onDoubleTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 10, horizontal: 14),
                  child: bubbleContent,
                ),
              ),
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