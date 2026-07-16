import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/chat_model.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/http_service.dart';
import '../services/signalr_service.dart';
import 'chat_screen.dart';
import 'login_screen.dart';

class _NewChatDialog extends StatefulWidget {
  const _NewChatDialog();

  @override
  State<_NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends State<_NewChatDialog> {
  final _controller = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final username = _controller.text.trim();
    if (username.isEmpty) {
      setState(() => _error = 'Username cannot be empty.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final userId = await ChatService.instance.findUserByUsername(username);

      if (!mounted) return;

      if (userId == null) {
        setState(() {
          _loading = false;
          _error = 'User "$username" not found.';
        });
        return;
      }

      final chat = await ChatService.instance.createChat([userId]);

      if (!mounted) return;

      if (chat != null) {
        Navigator.pop(context, chat);
      } else {
        setState(() {
          _loading = false;
          _error = 'Could not create chat. Please try again.';
        });
      }
    } on ConnectionException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Failed to connect.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New Chat'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Username',
              hintText: "Enter the person's username",
              prefixIcon: const Icon(Icons.person_outline),
              border: const OutlineInputBorder(),
              errorText: _error,
            ),
            onSubmitted: (_) => _loading ? null : _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Text('Start Chat'),
        ),
      ],
    );
  }
}

class _ChatTile extends StatelessWidget {
  final ChatModel chat;
  final String myUserId;
  final VoidCallback onTap;

  const _ChatTile({
    required this.chat,
    required this.myUserId,
    required this.onTap,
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
          ? Text(
              last.senderId == myUserId
                  ? 'You: ${last.content}'
                  : last.content,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.grey[600]),
            )
          : Text('No messages yet',
              style: TextStyle(color: Colors.grey[500], fontStyle: FontStyle.italic)),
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

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<ChatModel> _chats = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  String _myUserId = '';

  final _searchController = TextEditingController();
  StreamSubscription<ChatModel>? _chatSub;
  StreamSubscription<MessageModel>? _msgSub;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _chatSub?.cancel();
    _msgSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    _myUserId = prefs.getString('userId') ?? '';

    // Connect SignalR in the background — don't block chat list loading.
    SignalRService.instance.connect().catchError((_) {});

    _chatSub = SignalRService.instance.onChatCreated.listen((chat) {
      if (!mounted) return;
      setState(() {
        // Avoid duplicates (server may echo back what we just created)
        if (!_chats.any((c) => c.id == chat.id)) {
          _chats.insert(0, chat);
        }
      });
    });

    _msgSub = SignalRService.instance.onMessage.listen((msg) {
      if (!mounted) return;
      setState(() {
        final idx = _chats.indexWhere((c) => c.id == msg.chatId);
        if (idx == -1) return;
        _chats[idx].lastMessage = msg;
        // Bubble the chat to the top
        final chat = _chats.removeAt(idx);
        _chats.insert(0, chat);
      });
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
      // Sort newest last-message first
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
        final success = await AuthService().deleteAccount();
        if (!mounted) return;
        if (success) {
          _goToLogin();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not delete account. Please try again.')),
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
      builder: (_) => const _NewChatDialog(),
    );

    if (chat != null && mounted) {
      if (!_chats.any((c) => c.id == chat.id)) {
        setState(() => _chats.insert(0, chat));
      }
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(chat: chat, myUserId: _myUserId),
        ),
      );
    }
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
          onTap: () => Navigator.push(
            ctx,
            MaterialPageRoute(
              builder: (_) =>
                  ChatScreen(chat: chats[i], myUserId: _myUserId),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Messenger'),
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
