import 'dart:async';
import 'dart:math';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:vibration/vibration.dart';
import '../db/local_db.dart';
import 'pin_service.dart';

class SocketService {
  SocketService._();
  static final SocketService instance = SocketService._();

  io.Socket? _socket;
  String? _myPin;

  final StreamController<dynamic> _messageCtrl =
      StreamController<dynamic>.broadcast();
  final StreamController<dynamic> _statusCtrl =
      StreamController<dynamic>.broadcast();

  Stream> get onMessage => _messageCtrl.stream;
  Stream> get onStatusUpdate => _statusCtrl.stream;

  Future<void> connect(String serverUrl) async {
    _myPin = await PinService.getOrCreateMyPin();

    if (_socket != null) {
      _socket!.dispose();
      _socket = null;
    }

    final socket = io.io(
      serverUrl.trim(),
      io.OptionBuilder()
          .setTransports(['websocket'])
          .enableAutoConnect()
          .enableReconnection()
          .setQuery({'pin': _myPin!})
          .build(),
    );

    _socket = socket;

    socket.onConnect((_) {
      socket.emit('register_pin', {'pin': _myPin});
    });

    socket.on('receive_message', (data) async {
      if (data is! Map) return;
      final map = Map<String, dynamic>.from(data);

      final msgId = (map['id'] ?? _generateMsgId()).toString();
      final fromPin = (map['fromPin'] ?? '').toString().trim().toUpperCase();
      final msgType = (map['msgType'] ?? map['type'] ?? 'text').toString();
      final content = (map['content'] ?? '').toString();
      final createdAt = map['createdAt'] is int
          ? map['createdAt'] as int
          : DateTime.now().millisecondsSinceEpoch;

      if (fromPin.isEmpty) return;

      await LocalDb.instance.insertMessage(
        id: msgId,
        peerPin: fromPin,
        isMe: false,
        msgType: msgType,
        content: content,
        status: 'delivered',
        createdAt: createdAt,
      );

      // Beri tahu server bahwa pesan sudah diterima (Delivered / D)
      socket.emit('message_delivered', {
        'messageId': msgId,
        'toPin': fromPin,
        'byPin': _myPin,
      });

      // Efek getar khusus saat menerima PING!!!
      if (msgType == 'ping' || content.trim() == 'PING!!!') {
        final hasVibrator = await Vibration.hasVibrator();
        if (hasVibrator == true) {
          Vibration.vibrate(pattern: [0, 350, 120, 350, 120, 500]);
        }
      }

      _messageCtrl.add({
        'id': msgId,
        'peerPin': fromPin,
        'msgType': msgType,
        'content': content,
      });
    });

    socket.on('message_status', (data) async {
      if (data is! Map) return;
      final map = Map<String, dynamic>.from(data);

      final msgId = (map['messageId'] ?? map['id'] ?? '').toString();
      final status = (map['status'] ?? '').toString().toLowerCase();
      if (msgId.isEmpty || status.isEmpty) return;

      await LocalDb.instance.updateMessageStatus(msgId, status);
      _statusCtrl.add({
        'messageId': msgId,
        'status': status,
      });
    });
  }

  Future<void> sendMessage({
    required String toPin,
    required String content,
    String type = 'text',
  }) async {
    final cleanToPin = toPin.trim().toUpperCase();
    final myPin = _myPin ?? await PinService.getOrCreateMyPin();
    final msgId = _generateMsgId();
    final now = DateTime.now().millisecondsSinceEpoch;

    await LocalDb.instance.insertMessage(
      id: msgId,
      peerPin: cleanToPin,
      isMe: true,
      msgType: type,
      content: content,
      status: 'pending',
      createdAt: now,
    );

    final socket = _socket;
    if (socket != null && socket.connected) {
      socket.emit('send_message', {
        'id': msgId,
        'fromPin': myPin,
        'toPin': cleanToPin,
        'msgType': type,
        'content': content,
        'createdAt': now,
      });
      await LocalDb.instance.updateMessageStatus(msgId, 'sent');
      _statusCtrl.add({'messageId': msgId, 'status': 'sent'});
    }
  }

  void markMessagesAsRead({
    required String senderPin,
    required List<String> messageIds,
  }) {
    final socket = _socket;
    if (socket == null || !socket.connected || messageIds.isEmpty) return;

    socket.emit('message_read', {
      'messageIds': messageIds,
      'toPin': senderPin.trim().toUpperCase(),
      'byPin': _myPin,
    });
  }

  String _generateMsgId() {
    final rand = Random();
    final suffix = rand.nextInt(999999).toString().padLeft(6, '0');
    return '${DateTime.now().millisecondsSinceEpoch}_$suffix';
  }
}
