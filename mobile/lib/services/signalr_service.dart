import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, min;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config.dart';
import '../models/chat_model.dart';
import '../models/encrypted_message_model.dart';

class UserAddedEvent {
  final String chatId;
  final UserInfo user;
  const UserAddedEvent({required this.chatId, required this.user});
}

class UserRemovedEvent {
  final String chatId;
  final String userId;
  const UserRemovedEvent({required this.chatId, required this.userId});
}

class EncryptedMessageDeletedEvent {
  final String chatId;
  final String messageId;
  const EncryptedMessageDeletedEvent(
      {required this.chatId, required this.messageId});
}

class EncryptedHistoryAvailableEvent {
  final String chatId;
  final int count;
  const EncryptedHistoryAvailableEvent(
      {required this.chatId, required this.count});
}

class SignalRService {
  static final SignalRService instance = SignalRService._();
  SignalRService._();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  int _invocationId = 0;
  final _pending = <String, Completer<dynamic>>{};
  Completer<void>? _connectCompleter;
  bool _connected = false;

  // Reconnect state. Without this the socket stays dead after the first drop
  // and the client silently stops receiving messages until it is restarted.
  bool _shouldReconnect = false;
  int _reconnectAttempt = 0;
  Timer? _reconnectTimer;
  Timer? _keepAliveTimer;
  final _random = Random();

  // The server (SignalR default ClientTimeoutInterval) drops a connection that
  // has sent nothing for 30s, so a purely passive client gets disconnected
  // roughly every 30 seconds. Ping well inside that window.
  static const _keepAliveInterval = Duration(seconds: 12);

  bool get isConnected => _connected;

  final _reconnectedController = StreamController<void>.broadcast();

  /// Fires after the connection is re-established following a drop. Screens
  /// listen to this to re-fetch anything that happened while they were offline.
  Stream<void> get onReconnected => _reconnectedController.stream;

  final _messageController = StreamController<MessageModel>.broadcast();
  final _chatCreatedController = StreamController<ChatModel>.broadcast();
  final _userAddedController = StreamController<UserAddedEvent>.broadcast();
  final _userRemovedController = StreamController<UserRemovedEvent>.broadcast();
  final _chatDeletedController = StreamController<String>.broadcast();
  final _encryptedMsgController =
      StreamController<EncryptedMessageModel>.broadcast();
  final _encryptedMsgEditedController =
      StreamController<EncryptedMessageModel>.broadcast();
  final _encryptedMsgDeletedController =
      StreamController<EncryptedMessageDeletedEvent>.broadcast();
  final _encryptedHistoryAvailableController =
      StreamController<EncryptedHistoryAvailableEvent>.broadcast();

  Stream<MessageModel> get onMessage => _messageController.stream;
  Stream<ChatModel> get onChatCreated => _chatCreatedController.stream;
  Stream<UserAddedEvent> get onUserAdded => _userAddedController.stream;
  Stream<UserRemovedEvent> get onUserRemoved => _userRemovedController.stream;
  Stream<String> get onChatDeleted => _chatDeletedController.stream;
  Stream<EncryptedMessageModel> get onEncryptedMessage =>
      _encryptedMsgController.stream;
  Stream<EncryptedMessageModel> get onEncryptedMessageEdited =>
      _encryptedMsgEditedController.stream;
  Stream<EncryptedMessageDeletedEvent> get onEncryptedMessageDeleted =>
      _encryptedMsgDeletedController.stream;
  Stream<EncryptedHistoryAvailableEvent> get onEncryptedHistoryAvailable =>
      _encryptedHistoryAvailableController.stream;

  static const _sep = '\x1e';

  Future<void> connect() async {
    _shouldReconnect = true;
    if (_connected) return;
    if (_connectCompleter != null && !_connectCompleter!.isCompleted) {
      return _connectCompleter!.future;
    }

    _connectCompleter = Completer<void>();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) {
        // Logged out — don't keep retrying against a hub that will reject us.
        _shouldReconnect = false;
        _connectCompleter = null;
        throw Exception('No auth token');
      }

      final uri = Uri.parse('${Config.wsBaseUrl}/hubs/chat?access_token=$token');
      _channel = WebSocketChannel.connect(uri);

      _subscription = _channel!.stream.listen(
        _onData,
        onDone: _onDone,
        onError: _onError,
        cancelOnError: false,
      );

      _rawSend({'protocol': 'json', 'version': 1});

      return await _connectCompleter!.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          // Tear down the half-open socket but keep auto-reconnect armed.
          _teardownSocket();
          _scheduleReconnect();
          throw TimeoutException('SignalR handshake timed out');
        },
      );
    } catch (e) {
      final completer = _connectCompleter;
      _connectCompleter = null;
      if (completer != null && !completer.isCompleted) {
        // The handshake future may have no listener left (e.g. the timeout path
        // already threw); ignore() keeps this from becoming an unhandled error.
        completer.future.ignore();
        completer.completeError(e);
      }
      _scheduleReconnect();
      rethrow;
    }
  }

  void _onData(dynamic data) {
    final raw = data as String;
    for (final part in raw.split(_sep)) {
      if (part.isEmpty) continue;
      try {
        _dispatch(jsonDecode(part) as Map<String, dynamic>);
      } catch (_) {}
    }
  }

  void _dispatch(Map<String, dynamic> msg) {
    final type = msg['type'];

    if (type == null) {
      final wasReconnecting = _reconnectAttempt > 0;
      _connected = true;
      _reconnectAttempt = 0;
      _startKeepAlive();
      if (!(_connectCompleter?.isCompleted ?? true)) {
        _connectCompleter!.complete();
      }
      // Let screens re-sync anything missed while the socket was down.
      if (wasReconnecting) _reconnectedController.add(null);
      return;
    }

    switch ((type as num).toInt()) {
      case 1:
        final target = ((msg['target'] as String?) ?? '').toLowerCase();
        final args = (msg['arguments'] as List<dynamic>?) ?? [];
        if (args.isEmpty) break;
        if (target == 'messagecreated') {
          _messageController.add(
            MessageModel.fromJson(args[0] as Map<String, dynamic>),
          );
        } else if (target == 'chatcreated') {
          _chatCreatedController.add(
            ChatModel.fromJson(args[0] as Map<String, dynamic>),
          );
        } else if (target == 'useradded' && args.length >= 2) {
          _userAddedController.add(UserAddedEvent(
            chatId: args[0] as String,
            user: UserInfo.fromJson(args[1] as Map<String, dynamic>),
          ));
        } else if (target == 'userremoved' && args.length >= 2) {
          _userRemovedController.add(UserRemovedEvent(
            chatId: args[0] as String,
            userId: args[1] as String,
          ));
        } else if (target == 'chatdeleted') {
          _chatDeletedController.add(args[0] as String);
        } else if (target == 'encryptedmessagecreated') {
          _encryptedMsgController.add(
            EncryptedMessageModel.fromJson(args[0] as Map<String, dynamic>),
          );
        } else if (target == 'encryptedmessageedited') {
          _encryptedMsgEditedController.add(
            EncryptedMessageModel.fromJson(args[0] as Map<String, dynamic>),
          );
        } else if (target == 'messagedeleted') {
          // Backend sends: { chatId, messageId } as a single JSON object in args[0].
          try {
            if (args[0] is Map<String, dynamic>) {
              final data = args[0] as Map<String, dynamic>;
              _encryptedMsgDeletedController.add(EncryptedMessageDeletedEvent(
                chatId: data['chatId'].toString(),
                messageId: data['messageId'].toString(),
              ));
            } else if (args.length >= 2) {
              _encryptedMsgDeletedController.add(EncryptedMessageDeletedEvent(
                chatId: args[0].toString(),
                messageId: args[1].toString(),
              ));
            }
          } catch (_) {}
        } else if (target == 'encryptedhistoryavailable') {
          // Backend sends: { chatId, count } after grantMessageHistory completes.
          try {
            final data = args[0] as Map<String, dynamic>;
            _encryptedHistoryAvailableController
                .add(EncryptedHistoryAvailableEvent(
              chatId: data['chatId'].toString(),
              count: (data['count'] as num).toInt(),
            ));
          } catch (_) {}
        }
      case 3:
        final id = msg['invocationId'] as String?;
        if (id != null) {
          final c = _pending.remove(id);
          if (msg.containsKey('error')) {
            c?.completeError(Exception(msg['error']));
          } else {
            c?.complete(msg['result']);
          }
        }
      case 6:
        break;
    }
  }

  void _rawSend(Map<String, dynamic> msg) {
    _channel?.sink.add(jsonEncode(msg) + _sep);
  }

  // Keeps the connection alive by sending SignalR ping frames. A client that
  // only ever receives is disconnected by the server after ClientTimeoutInterval.
  void _startKeepAlive() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(_keepAliveInterval, (_) {
      if (!_connected) return;
      try {
        _rawSend({'type': 6});
      } catch (_) {}
    });
  }

  void _scheduleReconnect() {
    if (!_shouldReconnect) return;
    if (_reconnectTimer?.isActive ?? false) return;

    // Exponential backoff capped at 30s, with jitter so many clients coming
    // back after a server restart don't retry in lockstep.
    final base = min(30, 1 << min(_reconnectAttempt, 5));
    final delay = Duration(
      milliseconds: (base * 1000) + _random.nextInt(1000),
    );
    _reconnectAttempt++;

    _reconnectTimer = Timer(delay, () async {
      if (!_shouldReconnect || _connected) return;
      try {
        await connect();
      } catch (_) {
        _scheduleReconnect();
      }
    });
  }

  void _teardownSocket() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    _subscription?.cancel();
    _subscription = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _connected = false;
    _connectCompleter = null;
    // In-flight invocations can never complete on a dead socket.
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(Exception('Disconnected'));
    }
    _pending.clear();
  }

  void _onDone() {
    _teardownSocket();
    _scheduleReconnect();
  }

  void _onError(Object error) {
    _connected = false;
    if (!(_connectCompleter?.isCompleted ?? true)) {
      _connectCompleter!.completeError(error);
    }
    _teardownSocket();
    _scheduleReconnect();
  }

  Future<void> sendMessage(String chatId, String content) async {
    if (!_connected) await connect();

    final id = '${++_invocationId}';
    final c = Completer<dynamic>();
    _pending[id] = c;

    _rawSend({
      'type': 1,
      'invocationId': id,
      'target': 'SendMessage',
      'arguments': [
        {'chatId': chatId, 'content': content},
      ],
    });

    await c.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _pending.remove(id);
        throw Exception('Send timed out');
      },
    );
  }

  /// Explicit teardown (logout / account deletion). Suppresses auto-reconnect;
  /// a later [connect] re-enables it.
  void disconnect() {
    _shouldReconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempt = 0;
    _teardownSocket();
  }

  /// Reconnects immediately if the socket is down — used when the app returns
  /// to the foreground, where waiting out the backoff would be user-visible.
  Future<void> ensureConnected() async {
    if (_connected) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempt = 0;
    try {
      await connect();
    } catch (_) {
      _scheduleReconnect();
    }
  }
}
