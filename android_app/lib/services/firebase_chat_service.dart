import 'dart:async';
import 'dart:math';
import 'package:firebase_database/firebase_database.dart';
import 'package:vibration/vibration.dart';
import '../db/local_db.dart';
import 'pin_service.dart';

class FirebaseChatService {
  FirebaseChatService._();
  static final FirebaseChatService instance = FirebaseChatService._();

  final DatabaseReference _db = FirebaseDatabase.instance.ref();

  StreamSubscription<DatabaseEvent>? _inboxSub;
  StreamSubscription<DatabaseEvent>? _outboxStatusSub;
  String? _listeningPin;
  bool _isReady = false;

  final StreamController<Map<String, dynamic>> _messageCtrl =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _statusCtrl =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<bool> _connectionCtrl =
      StreamController<bool>.broadcast();

  Stream<Map<String, dynamic>> get onMessage => _messageCtrl.stream;
  Stream<Map<String, dynamic>> get onStatusUpdate => _statusCtrl.stream;
  Stream<bool> get onConnectionChanged => _connectionCtrl.stream;

  bool get isConnected => _isReady;

  Future<void> startForMyPin([String? explicitPin]) async {
    final myPin = (explicitPin != null && PinService.isValidPin(explicitPin))
        ? explicitPin.trim().toUpperCase()
        : await PinService.getOrCreateMyPin();

    if (_listeningPin == myPin && _isReady) return;

    await _inboxSub?.cancel();
    await _outboxStatusSub?.cancel();
    _listeningPin = myPin;

    // Pantau status koneksi Realtime Database Firebase
    _db.child('.info/connected').onValue.listen((event) {
      final connected = event.snapshot.value == true;
      _isReady = connected;
      _connectionCtrl.add(connected);
    });

    // 1. Dengarkan pesan masuk ke inbox PIN saya: /inbox/{myPin}/{msgId}
    _inboxSub = _db.child('inbox/$myPin').onChildAdded.listen((event) async {
      if (!event.snapshot.exists || event.snapshot.value is! Map) return;
      final map = Map<String, dynamic>.from(event.snapshot.value as Map);

      final msgId = (map['id'] ?? event.snapshot.key ?? _generateMsgId()).toString();
      final fromPin = (map['fromPin'] ?? '').toString().trim().toUpperCase();
      final toPin = (map['toPin'] ?? myPin).toString().trim().toUpperCase();
      final msgType = (map['msgType'] ?? 'text').toString();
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

      // Balas status 'delivered' (D) ke jalur outbox pengirim
      try {
        await _db.child('outbox/$fromPin/$msgId/status').set('delivered');
      } catch (_) {}

      if (msgType == 'ping' || content.trim() == 'PING!!!') {
        final hasVibrator = await Vibration.hasVibrator();
        if (hasVibrator == true) {
          Vibration.vibrate(pattern: [0, 350, 120, 350, 120, 500]);
        }
      }

      _messageCtrl.add({
        'id': msgId,
        'peerPin': fromPin,
        'toPin': toPin,
        'msgType': msgType,
        'content': content,
      });
    });

    // 2. Dengarkan perubahan status 'D' / 'R' pada pesan yang saya kirim: /outbox/{myPin}/{msgId}
    _outboxStatusSub = _db.child('outbox/$myPin').onChildChanged.listen((event) async {
      if (!event.snapshot.exists || event.snapshot.value is! Map) return;
      final map = Map<String, dynamic>.from(event.snapshot.value as Map);
      final msgId = (map['id'] ?? event.snapshot.key ?? '').toString();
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
    final myPin = _listeningPin ?? await PinService.getOrCreateMyPin();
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

    final payload = {
      'id': msgId,
      'fromPin': myPin,
      'toPin': cleanToPin,
      'msgType': type,
      'content': content,
      'status': 'sent',
      'createdAt': now,
    };

    try {
      await _db.child('outbox/$myPin/$msgId').set(payload);
      await _db.child('inbox/$cleanToPin/$msgId').set(payload);
      await LocalDb.instance.updateMessageStatus(msgId, 'sent');
      _statusCtrl.add({'messageId': msgId, 'status': 'sent'});
    } catch (_) {
      // Tetap tersimpan di SQLite lokal jika sedang tidak ada jaringan
    }
  }

  Future<void> markMessagesAsRead({
    required String senderPin,
    required List<String> messageIds,
  }) async {
    final cleanSenderPin = senderPin.trim().toUpperCase();
    if (cleanSenderPin.isEmpty || messageIds.isEmpty) return;

    for (final msgId in messageIds) {
      await LocalDb.instance.updateMessageStatus(msgId, 'read');
      try {
        await _db.child('outbox/$cleanSenderPin/$msgId/status').set('read');
      } catch (_) {}
      _statusCtrl.add({'messageId': msgId, 'status': 'read'});
    }
  }

  String _generateMsgId() {
    final rand = Random();
    final suffix = rand.nextInt(999999).toString().padLeft(6, '0');
    return '${DateTime.now().millisecondsSinceEpoch}_$suffix';
  }
}
