import 'dart:convert';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_store_service.dart';

class FirebaseChatService {
  final FirebaseDatabase _db = FirebaseDatabase.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final LocalStoreService _local = LocalStoreService.instance;

  static const String serverNoticeOwnerUid = '';
  static const String serverNoticeOwnerEmail = '';

  String get currentUid => _auth.currentUser?.uid ?? '';
  String get currentEmail => (_auth.currentUser?.email ?? '').trim().toLowerCase();

  bool get canManageServerNotice {
    final user = _auth.currentUser;
    if (user == null) return false;
    final hasUidFilter = serverNoticeOwnerUid.trim().isNotEmpty;
    final hasEmailFilter = serverNoticeOwnerEmail.trim().isNotEmpty;
    if (!hasUidFilter && !hasEmailFilter) return true;
    final uidMatch = hasUidFilter && user.uid.trim() == serverNoticeOwnerUid.trim();
    final emailMatch = hasEmailFilter && (user.email ?? '').trim().toLowerCase() == serverNoticeOwnerEmail.trim().toLowerCase();
    return uidMatch || emailMatch;
  }

  static final Set<String> _notifiedSoundMsgIds = <String>{};
  static final Map<String, int> _lastSoundPlayedMsByKey = <String, int>{};
  static int _globalLastSoundMs = 0;

  static bool canPlayNotificationForMessage(String uniqueKey) {
    final cleanKey = uniqueKey.trim();
    if (cleanKey.isEmpty) return false;
    if (_notifiedSoundMsgIds.contains(cleanKey)) {
      return false;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final prevForKey = _lastSoundPlayedMsByKey[cleanKey] ?? 0;
    if (nowMs - prevForKey < 2000) {
      return false;
    }
    if (nowMs - _globalLastSoundMs < 450) {
      return false;
    }

    _notifiedSoundMsgIds.add(cleanKey);
    _lastSoundPlayedMsByKey[cleanKey] = nowMs;
    _globalLastSoundMs = nowMs;

    if (_notifiedSoundMsgIds.length > 500) {
      final oldest = _notifiedSoundMsgIds.take(200).toList();
      _notifiedSoundMsgIds.removeAll(oldest);
    }
    return true;
  }

  DatabaseReference get _usersRef => _db.ref('users');
  DatabaseReference get _pinIndexRef => _db.ref('pin_index');
  DatabaseReference get _contactsRef => _db.ref('contacts/$currentUid');
  DatabaseReference get _contactRequestsRef => _db.ref('contact_requests');
  DatabaseReference get _chatsRef => _db.ref('chats');
  DatabaseReference get _groupsRef => _db.ref('groups');
  DatabaseReference get _groupMessagesRef => _db.ref('group_messages');
  DatabaseReference get _statusesRef => _db.ref('statuses');
  DatabaseReference get _callsRef => _db.ref('calls');
  DatabaseReference get _callLogsRef => _db.ref('call_logs');

  String buildChatId(String uidA, String uidB) {
    final sorted = [uidA, uidB]..sort();
    return '${sorted[0]}_${sorted[1]}';
  }

  String _normalizePin(String rawPin) {
    return rawPin.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  String _formatConnectionError(Object error, String prefix) {
    final raw = error.toString().trim();
    if (raw.isEmpty) return prefix;
    return '$prefix: $raw';
  }

  String _hiddenPeersPrefKey(String uid) => 'tau_hidden_chat_peers_v1_$uid';
  String _hiddenMsgsPrefKey(String uid, String chatId) => 'tau_hidden_msgs_v1_${uid}_$chatId';

  Future<void> syncPinIndex(String pin, String uid) async {
    final cleanPin = _normalizePin(pin);
    final cleanUid = uid.trim();
    if (cleanPin.isEmpty || cleanUid.isEmpty) return;
    try {
      await _pinIndexRef.child(cleanPin).set(cleanUid);
    } catch (_) {}
  }

  Future<Set<String>> getHiddenChatPeers() async {
    if (currentUid.isEmpty) return <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_hiddenPeersPrefKey(currentUid)) ?? const <String>[];
      return rawList.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> hideChatPeers(Iterable<String> peerUids) async {
    if (currentUid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = await getHiddenChatPeers();
      current.addAll(peerUids.map((e) => e.trim()).where((e) => e.isNotEmpty));
      await prefs.setStringList(_hiddenPeersPrefKey(currentUid), current.toList());
    } catch (_) {}
  }

  Future<void> unhideChatPeer(String peerUid) async {
    final clean = peerUid.trim();
    if (currentUid.isEmpty || clean.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = await getHiddenChatPeers();
      if (current.remove(clean)) {
        await prefs.setStringList(_hiddenPeersPrefKey(currentUid), current.toList());
      }
    } catch (_) {}
  }

  Future<Set<String>> getHiddenMessageIds(String peerUid) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final chatId = buildChatId(currentUid, peerUid.trim());
      final rawList = prefs.getStringList(_hiddenMsgsPrefKey(currentUid, chatId)) ?? const <String>[];
      return rawList.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Stream<Set<String>> streamHiddenMessageIds(String peerUid) {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) {
      return Stream.value(const <String>{});
    }
    return Stream<Set<String>>.multi((controller) async {
      if (!controller.isClosed) {
        controller.add(await getHiddenMessageIds(peerUid));
      }
      final sub = _local.changes.listen((_) async {
        if (!controller.isClosed) {
          controller.add(await getHiddenMessageIds(peerUid));
        }
      });
      controller.onCancel = () => sub.cancel();
    });
  }

  Future<void> deleteMessagesForMeOnly(String peerUid, Iterable<String> messageIds) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return;
    final cleanIds = messageIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    if (cleanIds.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final chatId = buildChatId(currentUid, peerUid.trim());
      final key = _hiddenMsgsPrefKey(currentUid, chatId);
      final current = (prefs.getStringList(key) ?? const <String>[]).toSet();
      current.addAll(cleanIds);
      await prefs.setStringList(key, current.toList());
      await _local.enqueuePendingOp({'type': 'hide_messages', 'payload': {'chatId': chatId, 'ids': cleanIds.toList()}});
    } catch (_) {}
  }

  Future<void> deleteMessageForEveryone({
    required String peerUid,
    required String messageId,
  }) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    final cleanPeer = peerUid.trim();
    final cleanId = messageId.trim();
    if (cleanPeer.isEmpty || cleanId.isEmpty) return;
    final chatId = buildChatId(currentUid, cleanPeer);
    final msgRef = _chatsRef.child(chatId).child('messages').child(cleanId);
    final snap = await msgRef.get();
    if (snap.exists && snap.value is Map) {
      final map = Map<dynamic, dynamic>.from(snap.value as Map);
      final senderUid = (map['senderUid'] ?? '').toString().trim();
      if (senderUid.isNotEmpty && senderUid != currentUid) {
        throw Exception('Hanya pengirim yang dapat menghapus pesan untuk semua orang.');
      }
    }
    await msgRef.update({
      'type': 'deleted',
      'text': 'Pesan telah dihapus',
      'mediaBase64': '',
      'audioBase64': '',
      'deletedForEveryone': true,
      'deletedAt': ServerValue.timestamp,
    });
  }

  Future<void> editMessage({
    required String peerUid,
    required String messageId,
    required String newText,
  }) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');