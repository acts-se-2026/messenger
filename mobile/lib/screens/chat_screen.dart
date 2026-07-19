import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:uuid/uuid.dart';
import '../crypto/crypto_profile.dart';
import '../crypto/e2ee_service.dart';
import '../models/attachment_model.dart';
import '../models/chat_model.dart';
import '../models/encrypted_message_model.dart';
import '../services/attachment_service.dart';
import '../services/attachment_store.dart';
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

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _msgController = TextEditingController();
  final _scrollController = ScrollController();
  List<MessageModel> _messages = [];
  bool _loading = true;
  bool _sending = false;
  String? _sendError;

  final Map<String, String> _knownNames = {};
  bool _isDeleting = false;
  final Map<String, String> _decryptedContent = {};
  // Original EncryptedMessageModel per messageId — needed to extract AES key for edits.
  final Map<String, EncryptedMessageModel> _encryptedModels = {};
  // messageIds known to be deleted — from the server on load, from a SignalR
  // event, or set optimistically by this device before the server confirms.
  // Single source of truth for deletion, so no decrypted text can impersonate
  // a deleted message.
  final Set<String> _deletedMessages = {};
  // messageIds the server has confirmed as edited
  final Set<String> _editedMessages = {};

  // Reply / edit overlay state
  MessageModel? _replyingTo;
  String? _replyPreviewText;
  MessageModel? _editingMessage;

  StreamSubscription<MessageModel>? _msgSub;
  StreamSubscription<EncryptedMessageModel>? _encryptedMsgSub;
  StreamSubscription<EncryptedMessageModel>? _encryptedMsgEditedSub;
  StreamSubscription<EncryptedMessageDeletedEvent>? _encryptedMsgDeletedSub;
  StreamSubscription<UserAddedEvent>? _userAddedSub;
  StreamSubscription<UserRemovedEvent>? _userRemovedSub;
  StreamSubscription<String>? _chatDeletedSub;
  StreamSubscription<EncryptedHistoryAvailableEvent>? _historyAvailableSub;
  StreamSubscription<void>? _reconnectedSub;
  PlatformFile? _pendingAttachment;
  final Set<String> _downloadingAttachments = {};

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

  Future<bool> _sendEncrypted(String text, {String? attachmentId}) async {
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
        final ok = await ChatService.instance
            .sendEncryptedMessage(widget.chat.id, payload);
        if (ok && attachmentId != null) {
          AttachmentService.instance
              .linkToMessage(attachmentId, messageId)
              .ignore();
        }
        return ok;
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

    _encryptedModels[msg.messageId] = msg;

    if (msg.isDeleted) {
      setState(() {
        _messages.add(msg.toMessageModel());
        _deletedMessages.add(msg.messageId);
      });
      _scrollToBottom();
      return;
    }

    final content = await _decryptEncryptedMessage(msg);
    if (!mounted) return;

    // Old legacy command message or undecryptable — hide.
    if (content.startsWith(_cmdPrefix) || content == '🔒 Encrypted') return;

    setState(() {
      _messages.add(msg.toMessageModel());
      _decryptedContent[msg.messageId] = content;
      if (msg.isEdited) _editedMessages.add(msg.messageId);
    });
    _scrollToBottom();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // The socket can drop while this screen is open (backgrounding, network
    // blip). Re-fetch on reconnect so messages sent meanwhile still appear.
    _reconnectedSub = SignalRService.instance.onReconnected.listen((_) {
      if (mounted) _loadMessages();
    });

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

    _encryptedMsgEditedSub =
        SignalRService.instance.onEncryptedMessageEdited.listen((em) async {
      if (em.chatId != widget.chat.id || !mounted) return;
      final content = await _decryptEncryptedMessage(em);
      if (!mounted || content == '🔒 Encrypted') return;
      setState(() {
        _decryptedContent[em.messageId] = content;
        _encryptedModels[em.messageId] = em;
        _editedMessages.add(em.messageId);
      });
    });

    _encryptedMsgDeletedSub =
        SignalRService.instance.onEncryptedMessageDeleted.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      setState(() => _deletedMessages.add(event.messageId));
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

    _historyAvailableSub =
        SignalRService.instance.onEncryptedHistoryAvailable.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      _loadMessages();
    });

    _loadMessages();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _msgSub?.cancel();
    _encryptedMsgSub?.cancel();
    _encryptedMsgEditedSub?.cancel();
    _encryptedMsgDeletedSub?.cancel();
    _userAddedSub?.cancel();
    _userRemovedSub?.cancel();
    _chatDeletedSub?.cancel();
    _historyAvailableSub?.cancel();
    _reconnectedSub?.cancel();
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Android/iOS suspend the socket while backgrounded; reconnect eagerly
    // rather than waiting out the backoff, then pull anything missed.
    SignalRService.instance.ensureConnected();
    _loadMessages();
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

  // ─── Legacy command-message detection ────────────────────────────────────────
  // Edit/delete now use real API endpoints. Old \x1b messages in history are
  // silently hidden so they don't appear as garbled bubbles.
  static const _cmdPrefix = '\x1b';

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

      final decryptedContent = <String, String>{};
      final encModels = <String, EncryptedMessageModel>{};
      final editedIds = <String>{};
      final deletedIds = <String>{};

      final visibleEncMsgs = <EncryptedMessageModel>[];

      for (final em in encMsgs) {
        encModels[em.messageId] = em;
        if (em.isDeleted) {
          // Show a placeholder bubble — don't attempt to decrypt.
          deletedIds.add(em.messageId);
          visibleEncMsgs.add(em);
          continue;
        }
        final text = await _decryptEncryptedMessage(em);
        // Old command messages (pre-API) — hide silently.
        if (text.startsWith(_cmdPrefix)) continue;
        // Messages we can't decrypt — hide them entirely.
        if (text == '🔒 Encrypted') continue;
        decryptedContent[em.messageId] = text;
        if (em.isEdited) editedIds.add(em.messageId);
        visibleEncMsgs.add(em);
      }

      if (!mounted) return;

      final encAsPlain = {
        for (final em in visibleEncMsgs) em.messageId: em.toMessageModel()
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

      setState(() {
        _messages = unique;
        _decryptedContent.addAll(decryptedContent);
        _encryptedModels.addAll(encModels);
        _editedMessages.addAll(editedIds);
        // Union, never assignment: an optimistic local delete whose SignalR
        // confirmation hasn't landed yet must survive a reload.
        _deletedMessages.addAll(deletedIds);
        _loading = false;
      });
      _scrollToBottom();
      _refreshDownloadedAttachments();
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
    // The bubble renders the "restricted" icon alongside this text, so no
    // emoji belongs in the string itself.
    if (_isDeletedMsg(msg)) return kDeletedMessageText;
    return _decryptedContent[msg.messageId] ??
        (msg.content.isEmpty ? '' : msg.content);
  }

  bool _isDeletedMsg(MessageModel msg) =>
      _deletedMessages.contains(msg.messageId) || msg.isDeleted;

  void _startReply(MessageModel msg) {
    var preview = _displayTextFor(msg);
    // If the message being replied to is itself a reply, quote only its main
    // body — not the nested "> Name: snippet" prefix it already carries.
    if (preview.startsWith('> ') && preview.contains('\n\n')) {
      preview = preview.substring(preview.indexOf('\n\n') + 2);
    }
    // For attachment messages, use the filename as the preview text.
    final att = AttachmentInfo.fromPlaintext(preview);
    if (att != null) {
      final body = AttachmentInfo.bodyFrom(preview).trim();
      preview = body.isNotEmpty ? '📎 ${att.fileName}: $body' : '📎 ${att.fileName}';
    }
    setState(() {
      _replyingTo = msg;
      _replyPreviewText = preview;
      _editingMessage = null;
    });
  }

  void _startEdit(MessageModel msg) {
    if (_isDeletedMsg(msg)) return;
    var current = _displayTextFor(msg);
    // Strip attachment prefix — editing only modifies the text caption.
    final att = AttachmentInfo.fromPlaintext(current);
    if (att != null) current = AttachmentInfo.bodyFrom(current);
    // Strip nested reply prefix so the user edits only the main body.
    if (current.startsWith('> ') && current.contains('\n\n')) {
      current = current.substring(current.indexOf('\n\n') + 2);
    }
    setState(() {
      _editingMessage = msg;
      _replyingTo = null;
      _replyPreviewText = null;
      _pendingAttachment = null;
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
    ).then((confirmed) async {
      if (confirmed != true || !mounted) return;
      final id = msg.messageId;
      // Optimistic UI: mark as deleted immediately (Issue 3 — no refresh).
      setState(() => _deletedMessages.add(id));

      final status =
          await ChatService.instance.deleteEncryptedMessage(widget.chat.id, id);
      final ok = status >= 200 && status < 300;
      if (!ok && mounted) {
        // Revert — the plaintext is still in _decryptedContent, untouched.
        setState(() => _deletedMessages.remove(id));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete message (HTTP $status).')));
      }
    });
  }

  void _showMessageOptions(MessageModel msg) {
    final isMe = msg.senderId == widget.myUserId;
    final isAttachment =
        AttachmentInfo.fromPlaintext(_displayTextFor(msg)) != null;
    final canEdit = isMe && !_isDeletedMsg(msg) && !isAttachment;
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
            if (canEdit)
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Edit'),
                onTap: () {
                  Navigator.pop(context);
                  _startEdit(msg);
                },
              ),
            if (isMe && !_isDeletedMsg(msg))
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
    final pendingAtt = _pendingAttachment;
    if ((text.isEmpty && pendingAtt == null) || _sending) return;

    // Edit via server API — re-encrypt with the original AES key.
    if (_editingMessage != null) {
      final editing = _editingMessage!;
      setState(() {
        _editingMessage = null;
        _replyingTo = null;
        _replyPreviewText = null;
      });
      _msgController.clear();
      _editViaApi(editing, text);
      return;
    }

    // Build text with optional reply quote prefix.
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
      _pendingAttachment = null;
    });
    _msgController.clear();

    String? attachmentId;

    // Upload attachment before encrypting the message.
    if (pendingAtt != null) {
      try {
        final bytes = pendingAtt.bytes!;
        if (bytes.isEmpty) throw Exception('File is empty');
        final mime = _mimeFromExtension(pendingAtt.name);
        final upload = await AttachmentService.instance
            .initiateUpload(pendingAtt.name, mime, bytes.length);
        await AttachmentService.instance
            .uploadToS3(upload.uploadUrl, bytes, mime);
        await AttachmentService.instance.confirmUpload(upload.id);
        final att = AttachmentInfo(
          id: upload.id,
          fileName: pendingAtt.name,
          contentType: mime,
          sizeBytes: bytes.length,
        );
        // Attachment header goes first; reply prefix and text follow.
        finalText = att.toPlaintextPrefix() + finalText;
        attachmentId = upload.id;
      } catch (e) {
        if (mounted) {
          setState(() {
            _sending = false;
            _sendError = 'Upload failed: $e';
          });
        }
        return;
      }
    }

    try {
      final encrypted =
          await _sendEncrypted(finalText, attachmentId: attachmentId);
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

  Future<void> _pickAttachment() async {
    final result = await FilePicker.platform.pickFiles(withData: true);
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.bytes == null) return;
    setState(() => _pendingAttachment = file);
  }

  // Resolves which attachments in the current message list already exist on
  // disk, so the bubble can show "Open" rather than a download button.
  Future<void> _refreshDownloadedAttachments() async {
    final attachments = <({String id, String fileName})>[];
    for (final msg in _messages) {
      final att = AttachmentInfo.fromPlaintext(_displayTextFor(msg));
      if (att != null) attachments.add((id: att.id, fileName: att.fileName));
    }
    if (attachments.isEmpty) return;
    await AttachmentStore.instance.warmCache(attachments);
    if (mounted) setState(() {});
  }

  // Downloads the attachment's bytes and writes them to app storage. Once this
  // succeeds the file persists across restarts and the button becomes "Open".
  Future<void> _downloadAttachment(AttachmentInfo info) async {
    if (_downloadingAttachments.contains(info.id)) return;
    setState(() => _downloadingAttachments.add(info.id));
    try {
      final bytes = await AttachmentService.instance.downloadBytes(info.id);
      await AttachmentStore.instance.save(info.id, info.fileName, bytes);
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved ${info.fileName}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => _openAttachment(info),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Download failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _downloadingAttachments.remove(info.id));
    }
  }

  Future<void> _openAttachment(AttachmentInfo info) async {
    final path =
        await AttachmentStore.instance.localPath(info.id, info.fileName);
    if (!mounted) return;
    if (path == null) {
      // File vanished (cleared storage, manual delete) — offer it again.
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('File is no longer on this device.')));
      return;
    }
    final result = await OpenFilex.open(path);
    if (!mounted || result.type == ResultType.done) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open file: ${result.message}')));
  }

  static String _mimeFromExtension(String fileName) {
    final ext = fileName.split('.').last.toLowerCase();
    const map = {
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'gif': 'image/gif',
      'webp': 'image/webp',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'avi': 'video/x-msvideo',
      'mp3': 'audio/mpeg',
      'wav': 'audio/wav',
      'ogg': 'audio/ogg',
      'pdf': 'application/pdf',
      'doc': 'application/msword',
      'docx':
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls': 'application/vnd.ms-excel',
      'xlsx':
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'zip': 'application/zip',
      'txt': 'text/plain',
    };
    return map[ext] ?? 'application/octet-stream';
  }

  Future<void> _editViaApi(MessageModel editing, String newText) async {
    final origModel = _encryptedModels[editing.messageId];
    if (origModel == null || origModel.envelope == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Cannot edit: reload the chat and try again.')));
      }
      return;
    }
    // Optimistic UI — show new text immediately.
    final prevContent = _decryptedContent[editing.messageId];
    setState(() => _decryptedContent[editing.messageId] = newText);

    try {
      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null) throw StateError('No identity');

      final keyBytes = await E2eeService.instance.extractMessageKey(
        message: origModel,
        ownIdentity: identity,
      );
      final payload = await E2eeService.instance.encryptPayload(
        messageId: editing.messageId,
        chatId: widget.chat.id,
        senderId: widget.myUserId,
        plaintext: newText,
        senderIdentity: identity,
        messageKeyBytes: keyBytes,
      );
      final ok = await ChatService.instance.editEncryptedMessage(
          widget.chat.id, editing.messageId, payload);
      if (ok && mounted) {
        setState(() => _editedMessages.add(editing.messageId));
      } else if (mounted) {
        // Revert on failure.
        setState(() {
          if (prevContent != null) {
            _decryptedContent[editing.messageId] = prevContent;
          } else {
            _decryptedContent.remove(editing.messageId);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Edit failed. Please try again.')));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (prevContent != null) {
            _decryptedContent[editing.messageId] = prevContent;
          } else {
            _decryptedContent.remove(editing.messageId);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Edit failed. Please try again.')));
      }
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
      final status = await ChatService.instance.deleteChat(widget.chat.id);
      if (!mounted) return;
      if (status == 204) {
        Navigator.pop(context, 'deleted');
      } else {
        _isDeleting = false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(describeChatDeleteFailure(status)),
            duration: const Duration(seconds: 6),
          ),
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
                          final rawContent = _displayTextFor(msg);
                          // Hide messages with empty content (shouldn't appear).
                          if (rawContent.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          // Parse optional attachment prefix from decrypted text.
                          final att = AttachmentInfo.fromPlaintext(rawContent);
                          final displayContent = att != null
                              ? AttachmentInfo.bodyFrom(rawContent)
                              : rawContent;
                          final isMe = msg.senderId == widget.myUserId;
                          final isDeleted = _isDeletedMsg(msg);
                          final isEdited = _editedMessages.contains(msg.messageId);

                          return _MessageBubble(
                            message: msg,
                            isMe: isMe,
                            isDeleted: isDeleted,
                            isEdited: isEdited,
                            senderName: widget.chat.isGroupChat && !isMe
                                ? _knownNames[msg.senderId]
                                : null,
                            displayContent: displayContent,
                            attachmentInfo: att,
                            isDownloadingAttachment: att != null &&
                                _downloadingAttachments.contains(att.id),
                            isAttachmentDownloaded: att != null &&
                                AttachmentStore.instance.cachedPath(att.id) !=
                                    null,
                            onDownload: att != null
                                ? () => _downloadAttachment(att)
                                : null,
                            onOpenAttachment:
                                att != null ? () => _openAttachment(att) : null,
                            onOptions: isDeleted ? null : () => _showMessageOptions(msg),
                            onDoubleTap: isDeleted ? null : () => _startReply(msg),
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
          if (_pendingAttachment != null)
            _PendingAttachmentBar(
              fileName: _pendingAttachment!.name,
              onRemove: () => setState(() => _pendingAttachment = null),
            ),
          _MessageInput(
            controller: _msgController,
            sending: _sending,
            onSend: _send,
            onAttach: _pickAttachment,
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
  final bool isDeleted;
  final bool isEdited;
  final String? senderName;
  final String displayContent;
  final AttachmentInfo? attachmentInfo;
  final bool isDownloadingAttachment;
  final bool isAttachmentDownloaded;
  final VoidCallback? onDownload;
  final VoidCallback? onOpenAttachment;
  final VoidCallback? onOptions;
  final VoidCallback? onDoubleTap;

  const _MessageBubble({
    required this.message,
    required this.isMe,
    required this.displayContent,
    this.isDeleted = false,
    this.isEdited = false,
    this.senderName,
    this.attachmentInfo,
    this.isDownloadingAttachment = false,
    this.isAttachmentDownloaded = false,
    this.onDownload,
    this.onOpenAttachment,
    this.onOptions,
    this.onDoubleTap,
  });

  String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _buildAttachmentCard(
      AttachmentInfo info, Color textColor, ColorScheme scheme) {
    final icon = switch (info.mimeCategory) {
      'image' => Icons.image_rounded,
      'video' => Icons.videocam_rounded,
      'audio' => Icons.music_note_rounded,
      'pdf' => Icons.picture_as_pdf_rounded,
      _ => Icons.insert_drive_file_rounded,
    };
    final accent = isMe ? Colors.white : scheme.primary;

    return InkWell(
      // Once saved, tapping the card opens the file.
      onTap: isAttachmentDownloaded ? onOpenAttachment : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
        decoration: BoxDecoration(
          color: isMe
              ? Colors.white.withValues(alpha: 0.18)
              : scheme.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 28,
                color: isMe ? Colors.white70 : scheme.primary),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    info.fileName,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        info.formattedSize,
                        style: TextStyle(
                          color: textColor.withValues(alpha: 0.65),
                          fontSize: 11,
                        ),
                      ),
                      if (isAttachmentDownloaded) ...[
                        Text(
                          ' · Saved',
                          style: TextStyle(
                            color: textColor.withValues(alpha: 0.65),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            if (isDownloadingAttachment)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: accent,
                ),
              )
            // Downloaded: the download affordance is replaced by "open".
            else if (isAttachmentDownloaded)
              IconButton(
                onPressed: onOpenAttachment,
                tooltip: 'Open file',
                icon: Icon(Icons.folder_open_rounded, color: accent, size: 22),
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 32, minHeight: 32),
              )
            else if (onDownload != null)
              IconButton(
                onPressed: onDownload,
                tooltip: 'Download',
                icon: Icon(Icons.download_rounded, color: accent, size: 22),
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
          ],
        ),
      ),
    );
  }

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

    // Deleted message: render a simple muted placeholder.
    if (isDeleted) {
      return Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.75,
          ),
          margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.outline.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.do_not_disturb_alt_rounded,
                  size: 14, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                displayContent,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 14,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final hasText = displayContent.isNotEmpty;

    final bubbleContent = Column(
      crossAxisAlignment:
          isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        // Attachment card (shown above text / reply quote).
        if (attachmentInfo != null) ...[
          _buildAttachmentCard(attachmentInfo!, textColor, scheme),
          if (hasText || _isReply) const SizedBox(height: 6),
        ],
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
        if (hasText)
          Text(
            _isReply ? _mainText : displayContent,
            style: TextStyle(color: textColor, fontSize: 16),
          ),
        const SizedBox(height: 3),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isEdited)
              Text(
                'Edited · ',
                style: TextStyle(
                  color: textColor.withValues(alpha: 0.5),
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                ),
              ),
            Text(
              _formatTime(message.createdAt),
              style: TextStyle(
                color: textColor.withValues(alpha: 0.6),
                fontSize: 11,
              ),
            ),
          ],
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
  final VoidCallback? onAttach;

  const _MessageInput({
    required this.controller,
    required this.sending,
    required this.onSend,
    this.onAttach,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
        child: Row(
          children: [
            IconButton(
              onPressed: sending ? null : onAttach,
              icon: Icon(
                Icons.attach_file_rounded,
                color: sending
                    ? scheme.onSurfaceVariant.withValues(alpha: 0.4)
                    : scheme.onSurfaceVariant,
              ),
              tooltip: 'Attach file',
            ),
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

// ─── Pending attachment bar ───────────────────────────────────────────────────

class _PendingAttachmentBar extends StatelessWidget {
  final String fileName;
  final VoidCallback onRemove;

  const _PendingAttachmentBar({
    required this.fileName,
    required this.onRemove,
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
            color: scheme.outline.withValues(alpha: 0.25),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.attach_file_rounded, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              fileName,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: scheme.onSurface, fontSize: 14),
            ),
          ),
          IconButton(
            onPressed: onRemove,
            icon: Icon(Icons.close_rounded,
                size: 18, color: scheme.onSurfaceVariant),
            padding: EdgeInsets.zero,
            constraints:
                const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        ],
      ),
    );
  }
}