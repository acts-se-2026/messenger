import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config.dart';
import '../models/chat_model.dart';

class SignalRService {
  static final SignalRService instance = SignalRService._();
  SignalRService._();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  int _invocationId = 0;
  final _pending = <String, Completer<dynamic>>{};
  Completer<void>? _connectCompleter;
  bool _connected = false;

  final _messageController = StreamController<MessageModel>.broadcast();
  final _chatCreatedController = StreamController<ChatModel>.broadcast();

  Stream<MessageModel> get onMessage => _messageController.stream;
  Stream<ChatModel> get onChatCreated => _chatCreatedController.stream;

  static const _sep = '\x1e';

  Future<void> connect() async {
    if (_connected) return;
    if (_connectCompleter != null && !_connectCompleter!.isCompleted) {
      return _connectCompleter!.future;
    }

    _connectCompleter = Completer<void>();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) {
        _connectCompleter!.completeError(Exception('No auth token'));
        _connectCompleter = null;
        return;
      }

      final uri = Uri.parse('${Config.wsBaseUrl}/hubs/chat?access_token=$token');
      _channel = WebSocketChannel.connect(uri);

      _subscription = _channel!.stream.listen(
        _onData,
        onDone: _onDone,
        onError: _onError,
        cancelOnError: false,
      );

      // Send SignalR JSON hub handshake
      _rawSend({'protocol': 'json', 'version': 1});

      return _connectCompleter!.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          _connectCompleter?.completeError(Exception('SignalR handshake timed out'));
          disconnect();
        },
      );
    } catch (e) {
      if (!(_connectCompleter?.isCompleted ?? true)) {
        _connectCompleter!.completeError(e);
      }
      _connectCompleter = null;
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

    // Handshake response has no 'type'
    if (type == null) {
      _connected = true;
      if (!(_connectCompleter?.isCompleted ?? true)) {
        _connectCompleter!.complete();
      }
      return;
    }

    switch ((type as num).toInt()) {
      case 1: // Server→client invocation (event)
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
        }
      case 3: // Completion (response to our invocation)
        final id = msg['invocationId'] as String?;
        if (id != null) {
          final c = _pending.remove(id);
          if (msg.containsKey('error')) {
            c?.completeError(Exception(msg['error']));
          } else {
            c?.complete(msg['result']);
          }
        }
      case 6: // Ping — ignore
        break;
    }
  }

  void _rawSend(Map<String, dynamic> msg) {
    _channel?.sink.add(jsonEncode(msg) + _sep);
  }

  void _onDone() {
    _connected = false;
    _connectCompleter = null;
  }

  void _onError(Object error) {
    _connected = false;
    if (!(_connectCompleter?.isCompleted ?? true)) {
      _connectCompleter!.completeError(error);
    }
    _connectCompleter = null;
  }

  // Sends a message via SignalR. The response arrives as a MessageCreated event
  // on the onMessage stream — do not double-add it from the return value here.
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

  void disconnect() {
    _subscription?.cancel();
    _channel?.sink.close();
    _channel = null;
    _subscription = null;
    _connected = false;
    _connectCompleter = null;
    for (final c in _pending.values) {
      c.completeError(Exception('Disconnected'));
    }
    _pending.clear();
  }
}
