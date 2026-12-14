import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:vibration/vibration.dart';
import '../db/local_db.dart';
import 'pin_service.dart';

class SocketService {
  SocketService._();
  static final SocketService instance = SocketService._();

  io.Socket? _socket;
  String? _myPin;
  String _lastError = '';
  bool _isConnected = false;

  final StreamController<Map<String, dynamic>> _messageCtrl =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _statusCtrl =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<bool> _connectionCtrl =
      StreamController<bool>.broadcast();

  Stream<Map<String, dynamic>> get onMessage => _messageCtrl.stream;
  Stream<Map<String, dynamic>> get onStatusUpdate => _statusCtrl.stream;
  Stream<bool> get onConnectionChanged => _connectionCtrl.stream;

  bool get isConnected => _isConnected;
  String get lastError => _lastError;

  Future<void> connect(String serverUrl) async {
    _myPin = await PinService.getOrCreateMyPin();

    if (_socket != null) {
      _socket!.dispose();
      _socket = null;
    }

    final socket = io.io(
      serverUrl.trim(),
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(1500)
          .setQuery({'pin': _myPin!})
          .build(),
    );

    _socket = socket;

    socket.onConnect((_) {
      _isConnected = true;
      _lastError = '';
      _connectionCtrl.add(true);
      debugPrint('BBM Socket terhubung ke $serverUrl dengan PIN $_myPin');
      socket.emit('register_pin', {'pin': _myPin});
    });

    socket.onDisconnect((_) {
      _isConnected = false;
      _connectionCtrl.add(false);
      debugPrint('BBM Socket terputus');
    });

    socket.onConnectError((err) {
      _isConnected = false;
      _lastError = err.toString();
      _connectionCtrl.add(false);
      debugPrint('BBM Socket connect_error: $_lastError');
    });

    socket.onError((err) {
      _lastError = err.toString();
      debugPrint('BBM Socket error: $_lastError');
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

      socket.emit('message_delivered', {
        'messageId': msgId,
        'toPin': fromPin,
        'byPin': _myPin,
      });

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
