import 'dart:async';
import 'package:firebase_database/firebase_database.dart';
import 'firebase_chat_service.dart';
import 'local_store_service.dart';

class OfflineSyncService {
  final FirebaseChatService _chatService;
  final LocalStoreService _local = LocalStoreService.instance;
  final FirebaseDatabase _db = FirebaseDatabase.instance;

  StreamSubscription? _connSub;
  Timer? _pollTimer;
  bool _isSyncing = false;

  OfflineSyncService(this._chatService);

  Future<bool> isOnline() async {
    try {
      final connectedSnap = await _db
          .ref('.info/connected')
          .get()
          .timeout(const Duration(seconds: 2));
      return connectedSnap.value == true;
    } catch (_) {
      return false;
    }
  }

  void startAutoSync() {
    _connSub?.cancel();
    _pollTimer?.cancel();

    _connSub = _db.ref('.info/connected').onValue.listen((event) async {
      if (event.snapshot.value == true) {
        await syncNow();
      }
    });

    _pollTimer = Timer.periodic(const Duration(seconds: 25), (_) async {
      if (await isOnline()) {
        await syncNow();
      }
    });
  }

  void dispose() {
    _connSub?.cancel();
    _pollTimer?.cancel();
  }

  Future<void> updateMasterContact({
    required String uid,
    required String name,
    String? photoBase64,
    String? statusMessage,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;

    final existing = await _local.findContact(uid: cleanUid) ?? <String, dynamic>{};
    final updated = <String, dynamic>{
      ...existing,
      'uid': cleanUid,
      'name': name.trim(),
      if (photoBase64 != null) 'photoBase64': photoBase64,
      if (statusMessage != null) 'statusMessage': statusMessage,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    await _local.upsertContacts([updated]);

    final payload = <String, dynamic>{
      'uid': cleanUid,
      'name': name.trim(),
      if (photoBase64 != null) 'photoBase64': photoBase64,
      if (statusMessage != null) 'statusMessage': statusMessage,
    };

    if (await isOnline() && _chatService.currentUid.isNotEmpty) {
      try {
        await _pushContactUpdateToFirebase(payload);
        return;
      } catch (_) {}
    }

    await _local.enqueuePendingOp({
      'type': 'update_contact',
      'payload': payload,
    });
  }

  Future<void> _pushContactUpdateToFirebase(Map<String, dynamic> payload) async {
    final myUid = _chatService.currentUid;
    final targetUid = (payload['uid'] ?? '').toString().trim();
    if (myUid.isEmpty || targetUid.isEmpty) return;

    final updates = <String, dynamic>{};
    if (targetUid == myUid) {
      updates['users/$myUid/name'] = payload['name'];
      if (payload.containsKey('photoBase64')) updates['users/$myUid/photoBase64'] = payload['photoBase64'];
      if (payload.containsKey('statusMessage')) updates['users/$myUid/statusMessage'] = payload['statusMessage'];
    }
    updates['contacts/$myUid/$targetUid/name'] = payload['name'];
    if (payload.containsKey('photoBase64')) {
      updates['contacts/$myUid/$targetUid/photoBase64'] = payload['photoBase64'];
    }
    if (payload.containsKey('statusMessage')) {
      updates['contacts/$myUid/$targetUid/statusMessage'] = payload['statusMessage'];
    }
    await _db.ref().update(updates);
  }

  Future<void> syncNow() async {
    if (_isSyncing) return;
    if (_chatService.currentUid.isEmpty) return;
    if (!await isOnline()) return;

    _isSyncing = true;
    try {
      final ops = await _local.getPendingOps();
      for (final op in ops) {
        final opId = (op['id'] ?? '').toString();
        final type = (op['type'] ?? '').toString();
        final payload = op['payload'] is Map
            ? Map<String, dynamic>.from(op['payload'] as Map)
            : <String, dynamic>{};
        try {
          if (type == 'update_contact') {
            await _pushContactUpdateToFirebase(payload);
          } else if (type == 'send_message') {
            await _chatService.sendMessage(
              peerUid: (payload['peerUid'] ?? '').toString(),
              text: (payload['text'] ?? '').toString(),
              isPing: payload['isPing'] == true,
              audioBase64: payload['audioBase64']?.toString(),
              audioDurationSec: payload['audioDurationSec'] is int ? payload['audioDurationSec'] as int : null,
              mediaType: payload['mediaType']?.toString(),
              mediaBase64: payload['mediaBase64']?.toString(),
              mediaName: payload['mediaName']?.toString(),
            );
          } else if (type == 'send_group_message') {
            final groupId = (payload['groupId'] ?? '').toString();
            final localMsgId = (payload['localMsgId'] ?? '').toString();
            final remoteId = await _chatService.sendGroupMessage(
              groupId: groupId,
              text: (payload['text'] ?? '').toString(),
              senderName: payload['senderName']?.toString(),
              senderPin: payload['senderPin']?.toString(),
              isPing: payload['isPing'] == true,
              audioBase64: payload['audioBase64']?.toString(),
              audioDurationSec: payload['audioDurationSec'] is int ? payload['audioDurationSec'] as int : null,
              mediaType: payload['mediaType']?.toString(),
              mediaBase64: payload['mediaBase64']?.toString(),
              mediaName: payload['mediaName']?.toString(),
              fromSyncQueue: true,
            );
            if (localMsgId.isNotEmpty) {
              await _local.markGroupMessageSynced(groupId, localMsgId, remoteId);
            }
          } else if (type == 'create_group') {
            await _chatService.createGroup(
              name: (payload['name'] ?? '').toString(),
              description: (payload['description'] ?? '').toString(),
              fromSyncQueue: true,
            );
          } else if (type == 'update_group_info') {
            await _chatService.updateGroupInfo(
              groupId: (payload['groupId'] ?? '').toString(),
              name: payload['name']?.toString(),
              description: payload['description']?.toString(),
              photoBase64: payload['photoBase64']?.toString(),
              fromSyncQueue: true,
            );
          } else if (type == 'delete_group') {
            await _chatService.deleteGroup(
              (payload['groupId'] ?? '').toString(),
              fromSyncQueue: true,
            );
          } else if (type == 'create_status') {
            await _chatService.createStatus(payload);
          } else if (type == 'delete_status') {
            await _chatService.deleteStatus((payload['statusId'] ?? '').toString());
          }
          await _local.removePendingOp(opId);
        } catch (_) {}
      }

      final contactsSnap = await _db.ref('contacts/${_chatService.currentUid}').get();
      if (contactsSnap.exists && contactsSnap.value is Map) {
        final raw = Map<dynamic, dynamic>.from(contactsSnap.value as Map);
        final list = <Map<String, dynamic>>[];
        raw.forEach((k, v) {
          if (v is Map) {
            final item = Map<String, dynamic>.from(v);
            item['uid'] = (item['uid'] ?? k).toString();
            list.add(item);
          }
        });
        await _local.upsertContacts(list);
        await _local.saveChats(list);
      }

      final groupsSnap = await _db.ref('groups').get();
      if (groupsSnap.exists && groupsSnap.value is Map) {
        final raw = Map<dynamic, dynamic>.from(groupsSnap.value as Map);
        final list = <Map<String, dynamic>>[];
        raw.forEach((k, v) {
          if (v is Map) {
            final item = Map<String, dynamic>.from(v);
            item['id'] = k.toString();
            list.add(item);
          }
        });
        await _local.saveGroups(list);
      }

      final statusesSnap = await _db.ref('statuses').get();
      if (statusesSnap.exists && statusesSnap.value is Map) {
        final raw = Map<dynamic, dynamic>.from(statusesSnap.value as Map);
        final list = <Map<String, dynamic>>[];
        raw.forEach((k, v) {
          if (v is Map) {
            final item = Map<String, dynamic>.from(v);
            item['id'] = k.toString();
            list.add(item);
          }
        });
        await _local.saveStatuses(list);
      }

      await _local.setLastSyncMs(DateTime.now().millisecondsSinceEpoch);
    } finally {
      _isSyncing = false;
    }
  }
}
