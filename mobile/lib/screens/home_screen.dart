import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../crypto/e2ee_service.dart';
import '../models/chat_model.dart';
import '../models/encrypted_message_model.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/group_prefs.dart';
import '../services/http_service.dart';
import '../services/key_service.dart';
import '../services/signalr_service.dart';
import 'chat_screen.dart';
import 'login_screen.dart';

// ─── New-chat dialog ──────────────────────────────────────────────────────────

class _NewChatDialog extends StatefulWidget {
  final String myUserId;
  const _NewChatDialog({required this.myUserId});

  @override
  State<_NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends State<_NewChatDialog> {
  final _searchController = TextEditingController();
  List<UserInfo> _allUsers = [];
  final List<UserInfo> _selected = [];
  bool _loadingUsers = true;
  bool _creating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final users = await ChatService.instance.getAllUsers();
      if (mounted) {
        setState(() {
          _allUsers = users.where((u) => u.id != widget.myUserId).toList();
          _loadingUsers = false;
        });
      }
    } on ConnectionException {
      if (mounted) setState(() => _loadingUsers = false);
    } catch (_) {
      if (mounted) setState(() => _loadingUsers = false);
    }
  }

  List<UserInfo> get _filtered {
    final q = _searchController.text.toLowerCase();
    return _allUsers.where((u) {
      if (_selected.any((s) => s.id == u.id)) return false;
      if (q.isEmpty) return true;
      return u.username.toLowerCase().contains(q);
    }).toList();
  }

  void _selectUser(UserInfo user) {
    setState(() {
      _selected.add(user);
      _searchController.clear();
      _error = null;
    });
  }

  Future<void> _create() async {
    if (_selected.isEmpty) {
      setState(() => _error = 'Select at least one person.');
      return;
    }
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final chat = await ChatService.instance
          .createChat(_selected.map((u) => u.id).toList());
      if (!mounted) return;
      if (chat != null) {
        Navigator.pop(context, chat);
      } else {
        setState(() {
          _creating = false;
          _error = 'Could not create chat. Please try again.';
        });
      }
    } on ConnectionException {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = 'Failed to connect.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _filtered;

    return AlertDialog(
      title: const Text('New Chat'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_selected.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: _selected
                    .map((u) => Chip(
                          label: Text(u.username),
                          onDeleted: () => setState(
                              () => _selected.removeWhere((s) => s.id == u.id)),
                        ))
                    .toList(),
              ),
            if (_selected.isNotEmpty) const SizedBox(height: 8),
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Search users',
                hintText: 'Type a username...',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                errorText: _error,
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 8),
            if (_loadingUsers)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: results.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          _searchController.text.isEmpty
                              ? _allUsers.isEmpty
                                  ? 'No other users found.'
                                  : _selected.length == _allUsers.length
                                      ? 'All users selected.'
                                      : 'Type to search for people...'
                              : 'No results for "${_searchController.text}".',
                          style: TextStyle(color: Colors.grey[600]),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: results.length,
                        itemBuilder: (_, i) => ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 16,
                            child: Text(
                              results[i].username[0].toUpperCase(),
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          title: Text(results[i].username),
                          onTap: () => _selectUser(results[i]),
                        ),
                      ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _creating ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: (_creating || _selected.isEmpty) ? null : _create,
          child: _creating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : Text(_selected.length > 1 ? 'Create Group' : 'Start Chat'),
        ),
      ],
    );
  }
}

// ─── Chat tile ────────────────────────────────────────────────────────────────

class _ChatTile extends StatelessWidget {
  final ChatModel chat;
  final String myUserId;
  final bool isDeleted;
  final VoidCallback onTap;

  const _ChatTile({
    required this.chat,
    required this.myUserId,
    required this.onTap,
    this.isDeleted = false,
  });

  String _formatTime(DateTime t) {
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inDays == 0) {
      return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    } else if (diff.inDays < 7) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[t.weekday - 1];
    } else {
      return '${t.day}/${t.month}/${t.year % 100}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = chat.displayName(myUserId);
    final last = chat.lastMessage;

    return ListTile(
      leading: CircleAvatar(
        child: Text(
          chat.initials(myUserId),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: last != null
          ? Builder(builder: (ctx) {
              final raw = last.content;
              // Deleted wins over every other state, including "still
              // encrypted" — otherwise a deleted message shows as
              // "🔒 Encrypted message" until the next decrypt completes.
              if (isDeleted || last.isDeleted) {
                return Text(
                  kDeletedMessagePreview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontStyle: FontStyle.italic,
                  ),
                );
              }
              final isEncrypted = raw.isEmpty || raw.startsWith('{');
              final preview = isEncrypted ? '🔒 Encrypted message' : raw;
              final label = last.senderId == myUserId ? 'You: $preview' : preview;
              return Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.grey[600]),
              );
            })
          : Text('No messages yet',
              style: TextStyle(
                  color: Colors.grey[500], fontStyle: FontStyle.italic)),
      trailing: last != null
          ? Text(
              _formatTime(last.createdAt),
              style: TextStyle(fontSize: 12, color: Colors.grey[500]),
            )
          : null,
      onTap: onTap,
    );
  }
}

// ─── Home screen ──────────────────────────────────────────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<ChatModel> _chats = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  String _myUserId = '';
  String _myUsername = '';

  // messageIds known to be deleted, so the preview keeps saying so across
  // refreshes that would otherwise overwrite it with server data.
  final Set<String> _deletedMessageIds = {};

  final _searchController = TextEditingController();
  StreamSubscription<ChatModel>? _chatSub;
  StreamSubscription<MessageModel>? _msgSub;
  StreamSubscription<EncryptedMessageModel>? _encryptedMsgSub;
  StreamSubscription<UserAddedEvent>? _userAddedSub;
  StreamSubscription<UserRemovedEvent>? _userRemovedSub;
  StreamSubscription<String>? _chatDeletedSub;
  StreamSubscription<EncryptedMessageDeletedEvent>? _msgDeletedSub;
  StreamSubscription<void>? _reconnectedSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chatSub?.cancel();
    _msgSub?.cancel();
    _encryptedMsgSub?.cancel();
    _userAddedSub?.cancel();
    _userRemovedSub?.cancel();
    _chatDeletedSub?.cancel();
    _msgDeletedSub?.cancel();
    _reconnectedSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The socket is suspended while backgrounded — bring it back before
    // refreshing, otherwise live updates stay dead for this session.
    SignalRService.instance.ensureConnected();
    _silentRefresh();
  }

  // Fetches fresh chat data and merges it into _chats in-place, so open
  // screens (ChatScreen, GroupInfoScreen) that hold references to the same
  // ChatModel objects automatically pick up the updated chatters list.
  Future<void> _silentRefresh() async {
    try {
      final freshChats = await ChatService.instance.getChats();
      if (!mounted) return;
      final groupIds = await GroupPrefs.getGroupIds();
      if (!mounted) return;

      for (final fresh in freshChats) {
        if (groupIds.contains(fresh.id)) {
          fresh.isGroupChat = true;
        } else if (fresh.isGroupChat) {
          GroupPrefs.markAsGroup(fresh.id);
        }
      }

      // Chats whose last message actually changed and so needs decrypting.
      final needsDecrypt = <ChatModel>[];

      setState(() {
        for (final fresh in freshChats) {
          final idx = _chats.indexWhere((c) => c.id == fresh.id);
          if (idx == -1) {
            // Chat this user was added to while we weren't subscribed
            _chats.insert(0, fresh);
            if (fresh.lastMessage?.content.isEmpty == true) {
              needsDecrypt.add(fresh);
            }
          } else {
            // Update in-place — ChatScreen/GroupInfoScreen share these objects
            _chats[idx].chatters
              ..clear()
              ..addAll(fresh.chatters);
            if (fresh.isGroupChat) _chats[idx].isGroupChat = true;

            // Only overwrite the preview when it's a genuinely different
            // message. The server sends encrypted messages with empty content,
            // so blindly assigning would wipe an already-decrypted preview —
            // and revive a deleted one — on every refresh.
            final freshLast = fresh.lastMessage;
            final currentLast = _chats[idx].lastMessage;
            if (freshLast != null &&
                freshLast.messageId != currentLast?.messageId) {
              _chats[idx].lastMessage = freshLast;
              if (freshLast.content.isEmpty) needsDecrypt.add(_chats[idx]);
            }
          }
        }
        // Remove chats this user no longer belongs to
        _chats.removeWhere((c) => !freshChats.any((f) => f.id == c.id));
      });

      for (final chat in needsDecrypt) {
        _decryptLastMessage(chat);
      }
    } catch (_) {}
  }

  void _showKeyMismatchBanner() {
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showMaterialBanner(
      MaterialBanner(
        backgroundColor: scheme.errorContainer,
        leading: Icon(Icons.warning_rounded, color: scheme.onErrorContainer),
        content: Text(
          'Encryption keys mismatch — E2EE messages cannot be decrypted. '
          'Delete your account and re-register to restore end-to-end encryption.',
          style: TextStyle(color: scheme.onErrorContainer),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                ScaffoldMessenger.of(context).hideCurrentMaterialBanner(),
            child: Text('Dismiss',
                style: TextStyle(color: scheme.onErrorContainer)),
          ),
        ],
      ),
    );
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    _myUserId = prefs.getString('userId') ?? '';
    final username = prefs.getString('username') ?? '';
    if (mounted && username.isNotEmpty) {
      setState(() => _myUsername = username);
    }

    // Bind the singleton to this user's ID so each account gets its own keys.
    KeyService.instance.setCurrentUser(_myUserId);

    // Ensure crypto keys exist and are uploaded. If 409 (profile exists) is
    // returned, also verify the server keys still match our local keys.
    KeyService.instance.ensureIdentity().then((_) {
      if (mounted && KeyService.instance.keysMismatch) {
        _showKeyMismatchBanner();
      }
    }).catchError((_) {});

    SignalRService.instance.connect().catchError((_) {});

    _chatSub = SignalRService.instance.onChatCreated.listen((chat) {
      if (!mounted) return;
      setState(() {
        if (!_chats.any((c) => c.id == chat.id)) {
          _chats.insert(0, chat);
        }
      });
    });

    _msgSub = SignalRService.instance.onMessage.listen((msg) {
      if (!mounted) return;
      if (msg.content.isEmpty) return; // encrypted — handled below
      setState(() {
        final idx = _chats.indexWhere((c) => c.id == msg.chatId);
        if (idx == -1) return;
        _chats[idx].lastMessage = msg;
        final chat = _chats.removeAt(idx);
        _chats.insert(0, chat);
      });
    });

    _encryptedMsgSub =
        SignalRService.instance.onEncryptedMessage.listen((em) {
      if (!mounted) return;
      setState(() {
        final idx = _chats.indexWhere((c) => c.id == em.chatId);
        if (idx == -1) return;
        _chats[idx].lastMessage = em.toMessageModel(); // placeholder
        final chat = _chats.removeAt(idx);
        _chats.insert(0, chat);
      });
      // Replace placeholder with decrypted text once available.
      _decryptAndUpdatePreview(em);
    });

    _userAddedSub = SignalRService.instance.onUserAdded.listen((event) {
      if (!mounted) return;
      // The backend sends the adder's info (not the added person's) in the
      // event payload — ignore it and fetch fresh data from the API instead.
      _silentRefresh();
    });

    _userRemovedSub = SignalRService.instance.onUserRemoved.listen((event) {
      if (!mounted) return;
      setState(() {
        if (event.userId == _myUserId) {
          _chats.removeWhere((c) => c.id == event.chatId);
        } else {
          final idx = _chats.indexWhere((c) => c.id == event.chatId);
          if (idx != -1) {
            _chats[idx].chatters.removeWhere((u) => u.id == event.userId);
          }
        }
      });
    });

    _chatDeletedSub = SignalRService.instance.onChatDeleted.listen((chatId) {
      if (!mounted) return;
      setState(() => _chats.removeWhere((c) => c.id == chatId));
    });

    // Keeps the conversation list in step with deletions made anywhere —
    // this device or another participant's — with no refresh needed.
    _msgDeletedSub =
        SignalRService.instance.onEncryptedMessageDeleted.listen((event) {
      if (!mounted) return;
      setState(() {
        _deletedMessageIds.add(event.messageId);
        final idx = _chats.indexWhere((c) => c.id == event.chatId);
        if (idx == -1) return;
        final last = _chats[idx].lastMessage;
        if (last?.messageId != event.messageId) return;
        _chats[idx].lastMessage = last!.asDeleted();
      });
    });

    _reconnectedSub = SignalRService.instance.onReconnected.listen((_) {
      if (mounted) _silentRefresh();
    });

    await _loadChats();
  }

  Future<void> _loadChats() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final chats = await ChatService.instance.getChats();
      // Apply persisted group status (covers groups that shrunk to 2 members).
      final groupIds = await GroupPrefs.getGroupIds();
      for (final chat in chats) {
        if (groupIds.contains(chat.id)) {
          chat.isGroupChat = true;
        } else if (chat.isGroupChat) {
          // 3+ members right now → persist so it survives member loss.
          GroupPrefs.markAsGroup(chat.id);
        }
      }
      chats.sort((a, b) {
        final at = a.lastMessage?.createdAt;
        final bt = b.lastMessage?.createdAt;
        if (at == null && bt == null) return 0;
        if (at == null) return 1;
        if (bt == null) return -1;
        return bt.compareTo(at);
      });
      if (mounted) {
        setState(() {
          _chats = chats;
          _loading = false;
        });
        // Background-decrypt encrypted last-message previews.
        for (final chat in chats) {
          if (chat.lastMessage?.content.isEmpty == true) {
            _decryptLastMessage(chat);
          }
        }
      }
    } on ConnectionException {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Failed to connect.';
        });
      }
    }
  }

  List<ChatModel> get _filtered {
    if (_query.isEmpty) return _chats;
    final q = _query.toLowerCase();
    return _chats
        .where((c) => c.displayName(_myUserId).toLowerCase().contains(q))
        .toList();
  }

  void _goToLogin() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  Future<void> _showLogoutDialog() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Logout'),
        content: const Text('Are you sure you want to logout?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Logout'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await AuthService().logout();
      KeyService.instance.clearIdentity();
      if (mounted) _goToLogin();
    }
  }

  Future<void> _showDeleteDialog() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Account'),
        content: const Text(
          'Are you sure you want to delete your account?\n\nThis cannot be undone.',
        ),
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
    if (ok == true) {
      try {
        final status = await AuthService().deleteAccount();
        if (!mounted) return;
        if (status == 204) {
          KeyService.instance.clearIdentity();
          _goToLogin();
        } else {
          // 500 here means the server's Users foreign keys are `Restrict` and
          // the account still has chat memberships/messages — a backend fix.
          final detail = status >= 500
              ? 'the server could not remove accounts that are still in a chat'
              : 'server returned HTTP $status';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not delete account — $detail.'),
              duration: const Duration(seconds: 6),
            ),
          );
        }
      } on ConnectionException {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to connect.')),
        );
      }
    }
  }

  Future<void> _showNewChatDialog() async {
    final chat = await showDialog<ChatModel>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _NewChatDialog(myUserId: _myUserId),
    );

    if (chat != null && mounted) {
      // Persist as group if it was created with 3+ members.
      if (chat.isGroupChat) GroupPrefs.markAsGroup(chat.id);
      if (!_chats.any((c) => c.id == chat.id)) {
        setState(() => _chats.insert(0, chat));
      }
      final result = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(chat: chat, myUserId: _myUserId),
        ),
      );
      if (!mounted) return;
      if (result == 'deleted') {
        setState(() => _chats.removeWhere((c) => c.id == chat.id));
      } else {
        setState(() {});
      }
    }
  }

  // Decrypts the last encrypted message for [chat] and updates the preview.
  Future<void> _decryptLastMessage(ChatModel chat) async {
    try {
      final lastMsg = chat.lastMessage;
      if (lastMsg == null || lastMsg.content.isNotEmpty) return;
      final seq = lastMsg.seq;
      final enc = await ChatService.instance
          .getEncryptedMessages(chat.id, after: seq > 0 ? seq - 1 : -1);
      if (enc.isEmpty || !mounted) return;
      final target = enc.firstWhere(
        (e) => e.messageId == lastMsg.messageId,
        orElse: () => enc.last,
      );

      // A deleted message has no payload left to decrypt — attempting it is
      // what produced the "🔒 Encrypted message" preview for deleted messages.
      if (target.isDeleted) {
        if (!mounted) return;
        setState(() {
          _deletedMessageIds.add(target.messageId);
          final idx = _chats.indexWhere((c) => c.id == chat.id);
          if (idx != -1) {
            _chats[idx].lastMessage = target.toMessageModel().asDeleted();
          }
        });
        return;
      }

      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null || !mounted) return;
      final senderProfile =
          await KeyService.instance.getCryptoProfile(target.senderId);
      if (senderProfile == null || !mounted) return;
      final plaintext = await E2eeService.instance.decryptMessage(
        message: target,
        ownIdentity: identity,
        senderProfile: senderProfile,
      );
      if (!mounted) return;
      setState(() {
        final idx = _chats.indexWhere((c) => c.id == chat.id);
        if (idx != -1) {
          _chats[idx].lastMessage = MessageModel(
            messageId: target.messageId,
            chatId: target.chatId,
            senderId: target.senderId,
            seq: target.seq,
            content: plaintext,
            createdAt: target.createdAt,
          );
        }
      });
    } catch (_) {}
  }

  // Decrypts a newly-arrived encrypted message and updates the preview.
  Future<void> _decryptAndUpdatePreview(EncryptedMessageModel em) async {
    try {
      if (em.isDeleted) {
        if (!mounted) return;
        setState(() => _deletedMessageIds.add(em.messageId));
        return;
      }
      final identity = KeyService.instance.localIdentity ??
          await KeyService.instance.loadIdentity();
      if (identity == null || !mounted) return;
      final senderProfile =
          await KeyService.instance.getCryptoProfile(em.senderId);
      if (senderProfile == null || !mounted) return;
      final plaintext = await E2eeService.instance.decryptMessage(
        message: em,
        ownIdentity: identity,
        senderProfile: senderProfile,
      );
      if (!mounted) return;
      setState(() {
        final idx = _chats.indexWhere((c) => c.id == em.chatId);
        if (idx != -1 &&
            _chats[idx].lastMessage?.messageId == em.messageId) {
          _chats[idx].lastMessage = MessageModel(
            messageId: em.messageId,
            chatId: em.chatId,
            senderId: em.senderId,
            seq: em.seq,
            content: plaintext,
            createdAt: em.createdAt,
          );
        }
      });
    } catch (_) {}
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 12),
            FilledButton(onPressed: _loadChats, child: const Text('Retry')),
          ],
        ),
      );
    }

    final chats = _filtered;
    if (chats.isEmpty) {
      return Center(
        child: Text(
          _query.isEmpty
              ? 'No conversations yet.\nTap the pencil icon to start one.'
              : 'No results for "$_query".',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey[600]),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadChats,
      child: ListView.builder(
        itemCount: chats.length,
        itemBuilder: (ctx, i) => _ChatTile(
          chat: chats[i],
          myUserId: _myUserId,
          isDeleted:
              _deletedMessageIds.contains(chats[i].lastMessage?.messageId),
          onTap: () async {
            final chatId = chats[i].id;
            final result = await Navigator.push<String>(
              ctx,
              MaterialPageRoute(
                builder: (_) =>
                    ChatScreen(chat: chats[i], myUserId: _myUserId),
              ),
            );
            if (!mounted) return;
            if (result == 'deleted') {
              setState(() => _chats.removeWhere((c) => c.id == chatId));
            } else {
              setState(() {});
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/messenger_app_logo.png',
                width: 32,
                height: 32,
                fit: BoxFit.cover,
                // Never let a missing/corrupt asset take down the home screen.
                errorBuilder: (context, error, stack) =>
                    const Icon(Icons.chat_bubble_rounded, size: 28),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                _myUsername.isEmpty ? 'Messenger' : 'Hi, $_myUsername!',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout),
            onPressed: _showLogoutDialog,
          ),
          IconButton(
            tooltip: 'Delete Account',
            icon: const Icon(Icons.delete_outline),
            onPressed: _showDeleteDialog,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Search conversations...',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'New Chat',
        onPressed: _showNewChatDialog,
        child: const Icon(Icons.edit),
      ),
      body: _buildBody(),
    );
  }
}
