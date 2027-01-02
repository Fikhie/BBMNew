import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_store_service.dart';

class LocalSyncService {
  LocalSyncService._();
  static final LocalSyncService instance = LocalSyncService._();

  static const String _meProfileKey = 'tau_me_profile_v1';
  static const String _outboxKey = 'tau_sync_outbox_v1';
  static const String _statusesLocalKey = 'tau_statuses_local_v1';

  final LocalStoreService _local = LocalStoreService.instance;
  bool _isFlushing = false;

  Future<Map<String, dynamic>?> getMeProfileLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_meProfileKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> saveMeProfileLocal(
    Map<String, dynamic> profile, {
    bool markDirty = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await getMeProfileLocal() ?? <String, dynamic>{};
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final merged = <String, dynamic>{
      ...existing,
      ...profile,
      'updatedAt': profile['updatedAt'] ?? nowMs,
      'dirty': markDirty ? true : (profile['dirty'] ?? existing['dirty'] ?? false),
    };
    await prefs.setString(_meProfileKey, jsonEncode(merged));
    if (markDirty) {
      await enqueueOutbox('me_profile', merged);
    }
  }

  Future<List<Map<String, dynamic>>> getOutbox() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_outboxKey);
    if (raw == null || raw.isEmpty) return const <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> enqueueOutbox(String type, Map<String, dynamic> payload) async {
    final prefs = await SharedPreferences.getInstance();
    final list = List<Map<String, dynamic>>.from(await getOutbox());
    list.add({
      'id': '${type}_${DateTime.now().microsecondsSinceEpoch}',
      'type': type,
      'payload': payload,
      'updatedAt': payload['updatedAt'] ?? DateTime.now().millisecondsSinceEpoch,
    });
    await prefs.setString(_outboxKey, jsonEncode(list));
  }

  Future<void> saveStatusesLocal(List<Map<String, dynamic>> statuses) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusesLocalKey, jsonEncode(statuses));
  }

  Future<List<Map<String, dynamic>>> getStatusesLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_statusesLocalKey);
    if (raw == null || raw.isEmpty) return const <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> flushOutbox() async {
    if (_isFlushing) return;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (uid.isEmpty) return;

    _isFlushing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final queue = List<Map<String, dynamic>>.from(await getOutbox());
      if (queue.isEmpty) return;

      final remaining = <Map<String, dynamic>>[];
      final db = FirebaseDatabase.instance;

      for (final item in queue) {
        final type = (item['type'] ?? '').toString();
        final payload = item['payload'] is Map
            ? Map<String, dynamic>.from(item['payload'] as Map)
            : <String, dynamic>{};
        try {
          if (type == 'me_profile') {
            final remoteSnap = await db.ref('users/$uid').get();
            final remoteTs = (remoteSnap.exists && remoteSnap.value is Map)
                ? ((remoteSnap.value as Map)['updatedAt'] is int
                    ? (remoteSnap.value as Map)['updatedAt'] as int
                    : 0)
                : 0;
            final localTs = (payload['updatedAt'] is int) ? payload['updatedAt'] as int : 0;
            if (localTs >= remoteTs) {
              await db.ref('users/$uid').update({
                if (payload['name'] != null) 'name': payload['name'],
                if (payload['statusMessage'] != null) 'statusMessage': payload['statusMessage'],
                if (payload['photoBase64'] != null) 'photoBase64': payload['photoBase64'],
                'updatedAt': localTs > 0 ? localTs : ServerValue.timestamp,
              });
            }
            await saveMeProfileLocal({...payload, 'dirty': false}, markDirty: false);
          } else if (type == 'status_create') {
            await db.ref('statuses').push().set({
              ...payload,
              'uid': uid,
              'authorUid': uid,
              'timestamp': payload['timestamp'] ?? ServerValue.timestamp,
            });
          } else if (type == 'chat_message') {
            final chatId = (payload['chatId'] ?? '').toString();
            if (chatId.isNotEmpty) {
              await db.ref('chats/$chatId/messages').push().set({
                'senderUid': uid,
                'receiverUid': payload['receiverUid'] ?? '',
                'type': payload['type'] ?? 'text',
                'text': payload['text'] ?? '',
                'audioBase64': payload['audioBase64'] ?? '',
                'audioDurationSec': payload['audioDurationSec'] ?? 0,
                'mediaBase64': payload['mediaBase64'] ?? '',
                'mediaName': payload['mediaName'] ?? '',
                'isPing': payload['isPing'] == true,
                'status': 'D',
                'timestamp': payload['timestamp'] ?? ServerValue.timestamp,
              });
            }
          } else if (type == 'contact_upsert') {
            final targetUid = (payload['uid'] ?? '').toString();
            if (targetUid.isNotEmpty) {
              await db.ref('contacts/$uid/$targetUid').update({
                ...payload,
                'updatedAt': payload['updatedAt'] ?? ServerValue.timestamp,
              });
            }
          }
        } catch (_) {
          remaining.add(item);
        }
      }

      await prefs.setString(_outboxKey, jsonEncode(remaining));
      await _local.enqueuePendingOp({'type': 'local_sync_tick', 'payload': {'remaining': remaining.length}});
    } finally {
      _isFlushing = false;
    }
  }
}
