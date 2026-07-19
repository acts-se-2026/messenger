import 'dart:async';
import 'dart:math' show min;
import 'package:flutter/material.dart';
import '../crypto/e2ee_service.dart';
import '../models/chat_model.dart';
import '../services/chat_service.dart';
import '../services/group_prefs.dart';
import '../services/history_share_range.dart';
import '../services/http_service.dart';
import '../services/key_service.dart';
import '../services/signalr_service.dart';

class GroupInfoScreen extends StatefulWidget {
  final ChatModel chat;
  final String myUserId;

  const GroupInfoScreen(
      {super.key, required this.chat, required this.myUserId});

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  bool _loading = false;

  StreamSubscription<UserAddedEvent>? _userAddedSub;
  StreamSubscription<UserRemovedEvent>? _userRemovedSub;
  StreamSubscription<String>? _chatDeletedSub;

  @override
  void initState() {
    super.initState();

    _userAddedSub = SignalRService.instance.onUserAdded.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      // Backend sends the adder's info — ignore payload, fetch correct data.
      _refreshChatters();
    });

    _userRemovedSub = SignalRService.instance.onUserRemoved.listen((event) {
      if (event.chatId != widget.chat.id || !mounted) return;
      if (event.userId == widget.myUserId) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      } else {
        setState(
            () => widget.chat.chatters.removeWhere((u) => u.id == event.userId));
      }
    });

    _chatDeletedSub = SignalRService.instance.onChatDeleted.listen((chatId) {
      if (chatId != widget.chat.id || !mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
    });
  }

  @override
  void dispose() {
    _userAddedSub?.cancel();
    _userRemovedSub?.cancel();
    _chatDeletedSub?.cancel();
    super.dispose();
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
      });
    } catch (_) {}
  }

  Future<void> _removeUser(UserInfo member) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove Member'),
        content: Text('Remove ${member.username} from this group?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _loading = true);
    try {
      final success = await ChatService.instance
          .removeUserFromChat(widget.chat.id, member.id);
      if (!mounted) return;
      if (success) {
        // Update immediately — don't wait for the SignalR event.
        setState(() {
          widget.chat.chatters.removeWhere((u) => u.id == member.id);
          _loading = false;
        });
      } else {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove member.')),
        );
      }
    } on ConnectionException {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to connect.')),
        );
      }
    }
  }

  Future<void> _leaveGroup() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Leave Group'),
        content: const Text('Are you sure you want to leave this group?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Leave')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _loading = true);
    try {
      final success = await ChatService.instance
          .removeUserFromChat(widget.chat.id, widget.myUserId);
      if (!mounted) return;
      if (success) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      } else {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not leave group.')),
        );
      }
    } on ConnectionException {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to connect.')),
        );
      }
    }
  }

  Future<void> _deleteGroup() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Group'),
        content: const Text(
            'This will delete the group for everyone. This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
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

    setState(() => _loading = true);
    try {
      final status = await ChatService.instance.deleteChat(widget.chat.id);
      if (!mounted) return;
      if (status == 204) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      } else {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(describeChatDeleteFailure(status)),
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } on ConnectionException {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to connect.')),
        );
      }
    }
  }

  Future<void> _showAddMemberDialog() async {
    // Returns (addedUser, historyShareMode) on success.
    final result = await showDialog<(UserInfo, String)>(
      context: context,
      builder: (_) =>
          _AddMemberDialog(chat: widget.chat, myUserId: widget.myUserId),
    );
    if (result == null || !mounted) return;
    final (addedUser, historyShareMode) = result;

    // Update chatters immediately (don't rely on the UserAdded event
    // because the backend sends the adder's info, not the added user's).
    setState(() {
      if (!widget.chat.chatters.any((u) => u.id == addedUser.id)) {
        widget.chat.chatters.add(addedUser);
      }
      if (widget.chat.chatters.length > 2) widget.chat.isGroupChat = true;
    });
    if (widget.chat.isGroupChat) GroupPrefs.markAsGroup(widget.chat.id);

    // Await history grant so envelopes exist before the new member opens the chat.
    if (historyShareMode != 'None') {
      setState(() => _loading = true);
      try {
        final shared = await _grantHistory(addedUser, historyShareMode);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(shared == 0
                ? 'No earlier messages could be shared.'
                : 'Shared $shared message${shared == 1 ? '' : 's'} of history.'),
          ));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Failed to share history: $e')));
        }
      } finally {
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  /// Re-wraps the AES key of each past message so [recipient] can read it.
  ///
  /// The server (`GrantHistory`) rejects the WHOLE batch with 400 if any
  /// message falls outside `[HistorySharedFromSeq, JoinedAtSeq)`, so the range
  /// must be mirrored here exactly. Two server-side details drive this:
  ///
  ///  * `Chat.NextMessageSeq` starts at 0, so a chat's first message has
  ///    seq 0 — but `AddUser` clamps the lower bound with `Math.Max(1, …)`.
  ///    Sending seq 0 was what produced the 400 on every "All messages" share.
  ///  * `JoinedAtSeq` is `NextMessageSeq` at the moment the member was added,
  ///    i.e. one past the newest message that existed then.
  ///
  /// Returns how many messages were successfully shared.
  Future<int> _grantHistory(
      UserInfo recipient, String historyShareMode) async {
    final recipientProfile =
        await KeyService.instance.getCryptoProfile(recipient.id);
    if (recipientProfile == null) {
      throw Exception('Recipient has no crypto profile yet');
    }

    final identity = KeyService.instance.localIdentity ??
        await KeyService.instance.loadIdentity();
    if (identity == null) throw Exception('Local identity unavailable');

    final messages =
        await ChatService.instance.getAllEncryptedMessages(widget.chat.id);
    if (messages.isEmpty) return 0;

    final range = HistoryShareRange.forMode(
        historyShareMode, messages.map((m) => m.seq));
    if (range == null) return 0;

    final toShare = messages.where((m) => range.includes(m.seq)).toList();

    var shared = 0;
    const batchSize = 50; // server allows 1–100 per request

    for (int i = 0; i < toShare.length; i += batchSize) {
      final batch = toShare.sublist(i, min(i + batchSize, toShare.length));
      final envelopes = <Map<String, dynamic>>[];

      for (final em in batch) {
        // Deleted messages keep their envelopes server-side (only the payload
        // is wiped), so they can and should be shared: the recipient then sees
        // "This message was deleted" instead of a gap in the conversation.
        if (em.envelope == null) continue;
        try {
          final keyBytes = await E2eeService.instance.extractMessageKey(
            message: em,
            ownIdentity: identity,
          );
          final env = await E2eeService.instance.createHistoryEnvelope(
            messageId: em.messageId,
            recipientUserId: recipient.id,
            recipientProfile: recipientProfile,
            senderIdentity: identity,
            senderKeyVersion: KeyService.keyVersion,
            recipientKeyVersion: recipientProfile.keyVersion,
            messageKeyBytes: keyBytes,
          );
          envelopes.add(env);
        } catch (_) {
          // Skip messages we can't re-wrap (key mismatch, etc.).
        }
      }

      if (envelopes.isEmpty) continue;
      final status = await ChatService.instance
          .grantMessageHistory(widget.chat.id, recipient.id, envelopes);
      if (status < 200 || status >= 300) {
        throw Exception('HTTP $status from history-envelopes endpoint');
      }
      shared += envelopes.length;
    }
    return shared;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final members = widget.chat.chatters;

    return Scaffold(
      appBar: AppBar(title: const Text('Group Info')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 36,
                        child: Text(
                          widget.chat.initials(widget.myUserId),
                          style: const TextStyle(
                              fontSize: 28, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.chat.displayName(widget.myUserId),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${members.length} member${members.length == 1 ? '' : 's'}',
                        style: TextStyle(color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: scheme.primaryContainer,
                    child: Icon(Icons.person_add,
                        color: scheme.onPrimaryContainer),
                  ),
                  title: const Text('Add member'),
                  onTap: _showAddMemberDialog,
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'MEMBERS',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey[600],
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                ...members.map((member) {
                  final isMe = member.id == widget.myUserId;
                  return ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        member.username.isNotEmpty
                            ? member.username[0].toUpperCase()
                            : '?',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    title: Text(
                        isMe ? '${member.username} (You)' : member.username),
                    trailing: isMe
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.remove_circle_outline,
                                color: Colors.red),
                            onPressed: () => _removeUser(member),
                          ),
                  );
                }),
                const Divider(height: 1),
                const SizedBox(height: 8),
                ListTile(
                  leading:
                      const Icon(Icons.exit_to_app, color: Colors.orange),
                  title: const Text('Leave group',
                      style: TextStyle(color: Colors.orange)),
                  onTap: _leaveGroup,
                ),
                ListTile(
                  leading: Icon(Icons.delete_outline, color: scheme.error),
                  title: Text('Delete group',
                      style: TextStyle(color: scheme.error)),
                  onTap: _deleteGroup,
                ),
              ],
            ),
    );
  }
}

// ─── Add-member dialog ────────────────────────────────────────────────────────

class _AddMemberDialog extends StatefulWidget {
  final ChatModel chat;
  final String myUserId;
  const _AddMemberDialog({required this.chat, required this.myUserId});

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final _controller = TextEditingController();
  List<UserInfo> _available = [];
  bool _loadingUsers = true;
  bool _adding = false;
  String? _error;
  String _historyShareMode = 'None';

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final all = await ChatService.instance.getAllUsers();
      if (mounted) {
        setState(() {
          _available = all
              .where((u) =>
                  u.id != widget.myUserId &&
                  !widget.chat.chatters.any((c) => c.id == u.id))
              .toList();
          _loadingUsers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingUsers = false);
    }
  }

  List<UserInfo> get _filtered {
    final q = _controller.text.toLowerCase();
    if (q.isEmpty) return _available;
    return _available
        .where((u) => u.username.toLowerCase().contains(q))
        .toList();
  }

  Future<void> _add(UserInfo user) async {
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final ok = await ChatService.instance.addUserToChat(
        widget.chat.id,
        user.id,
        historyShareMode: _historyShareMode,
      );
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context, (user, _historyShareMode));
      } else {
        setState(() {
          _adding = false;
          _error = 'Could not add ${user.username}.';
        });
      }
    } on ConnectionException {
      if (!mounted) return;
      setState(() {
        _adding = false;
        _error = 'Failed to connect.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _filtered;

    return AlertDialog(
      title: const Text('Add Member'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Search by username...',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _historyShareMode,
              decoration: const InputDecoration(
                labelText: 'Share chat history',
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              items: const [
                DropdownMenuItem(value: 'None', child: Text('No history')),
                DropdownMenuItem(
                    value: 'Last50', child: Text('Last 50 messages')),
                DropdownMenuItem(
                    value: 'AllAvailable', child: Text('All messages')),
              ],
              onChanged: (v) => setState(() => _historyShareMode = v!),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!,
                    style:
                        const TextStyle(color: Colors.red, fontSize: 12)),
              ),
            if (_adding || _loadingUsers)
              const Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator())
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: results.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _available.isEmpty
                              ? 'Everyone is already in this group.'
                              : 'No results for "${_controller.text}".',
                          style: TextStyle(color: Colors.grey[600]),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: results.length,
                        itemBuilder: (_, i) {
                          final u = results[i];
                          return ListTile(
                            leading: CircleAvatar(
                              child: Text(u.username[0].toUpperCase()),
                            ),
                            title: Text(u.username),
                            onTap: () => _add(u),
                          );
                        },
                      ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _adding ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
