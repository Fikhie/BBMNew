import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class LocalStoreService {
  static const String _contactsKey = 'tau_local_contacts_v1';
  static const String _chatsKey = 'tau_local_chats_v1';
  static const String _groupsKey = 'tau_local_groups_v1';
  static const String _groupMessagesKey = 'tau_local_group_messages_v1';
  static const String _statusesKey = 'tau_local_statuses_v1';
  static const String _pendingOpsKey = 'tau_local_pending_ops_v1';
  static const String _lastSyncKey = 'tau_local_last_sync_ms_v1';

  static final LocalStoreService instance = LocalStoreService._();
  LocalStoreService._();

  final StreamController<void> _changesController = StreamController<void>.broadcast();
  Stream<void> get changes => _changesController.stream;

  void _notifyChanged() {
    if (!_changesController.isClosed) {
      _changesController.add(null);
    }
  }

  String normalizePin(String rawPin) {
    return rawPin.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  Future<Map<String, Map<String, dynamic>>> _readMapOfMaps(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.trim().isEmpty) return <String, Map<String, dynamic>>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, Map<String, dynamic>>{};
      final result = <String, Map<String, dynamic>>{};
      decoded.forEach((k, v) {
        if (v is Map) {
          result[k.toString()] = Map<String, dynamic>.from(v);
        }
      });
      return result;
    } catch (_) {
      return <String, Map<String, dynamic>>{};
    }
  }

  Future<void> _writeMapOfMaps(String key, Map<String, Map<String, dynamic>> data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(data));
    _notifyChanged();
  }

  Future<List<Map<String, dynamic>>> _readListOfMaps(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.trim().isEmpty) return <Map<String, dynamic>>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _writeListOfMaps(String key, List<Map<String, dynamic>> data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(data));
    _notifyChanged();
  }

  Future<void> upsertContacts(Iterable<Map<String, dynamic>> contacts) async {
    final current = await _readMapOfMaps(_contactsKey);
    for (final c in contacts) {
      final uid = (c['uid'] ?? '').toString().trim();
      final pin = normalizePin((c['pin'] ?? '').toString());
      final key = uid.isNotEmpty ? uid : pin;
      if (key.isEmpty) continue;

      final existing = current[key] ?? <String, dynamic>{};
      final merged = <String, dynamic>{
        ...existing,
        ...c,
        'uid': uid.isNotEmpty ? uid : (existing['uid'] ?? ''),
        'pin': pin.isNotEmpty ? pin : (existing['pin'] ?? ''),
        'name': ((c['name'] ?? existing['name'] ?? 'Pengguna tau').toString().trim().isEmpty)
            ? 'Pengguna tau'
            : (c['name'] ?? existing['name']).toString().trim(),
        'statusMessage': (c['statusMessage'] ?? existing['statusMessage'] ?? 'Tersedia di tau').toString(),
        'photoBase64': (c['photoBase64'] ?? existing['photoBase64'] ?? '').toString(),
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
      current[key] = merged;
    }
    await _writeMapOfMaps(_contactsKey, current);
  }

  Future<List<Map<String, dynamic>>> getContacts() async {
    final map = await _readMapOfMaps(_contactsKey);
    final list = map.values.map((e) => Map<String, dynamic>.from(e)).toList();
    list.sort((a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo((b['name'] ?? '').toString().toLowerCase()));
    return list;
  }

  Stream<List<Map<String, dynamic>>> streamContactsMaster() {
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      if (!controller.isClosed) {
        controller.add(await getContacts());
      }
      final sub = changes.listen((_) async {
        if (!controller.isClosed) {
          controller.add(await getContacts());
        }
      });
      controller.onCancel = () => sub.cancel();
    });
  }

  Future<Map<String, dynamic>?> findContact({String? uid, String? pin}) async {
    final map = await _readMapOfMaps(_contactsKey);
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isNotEmpty && map.containsKey(cleanUid)) {
      return Map<String, dynamic>.from(map[cleanUid]!);
    }
    final cleanPin = normalizePin(pin ?? '');
    if (cleanPin.isNotEmpty) {
      for (final entry in map.values) {
        if (normalizePin((entry['pin'] ?? '').toString()) == cleanPin) {
          return Map<String, dynamic>.from(entry);
        }
      }
    }
    return null;
  }

  Future<void> removeContact(String uidOrPin) async {
    final map = await _readMapOfMaps(_contactsKey);
    final clean = uidOrPin.trim();
    final cleanPin = normalizePin(uidOrPin);
    map.removeWhere((k, v) {
      final vUid = (v['uid'] ?? '').toString().trim();
      final vPin = normalizePin((v['pin'] ?? '').toString());
      return k == clean || vUid == clean || (cleanPin.isNotEmpty && vPin == cleanPin);
    });
    await _writeMapOfMaps(_contactsKey, map);
  }

  Future<Map<String, Map<String, Map<String, dynamic>>>> contactIndexes() async {
    final raw = await _readMapOfMaps(_contactsKey);
    final byUid = <String, Map<String, dynamic>>{};
    final byPin = <String, Map<String, dynamic>>{};
    for (final entry in raw.entries) {
      final v = entry.value;
      final uid = (v['uid'] ?? entry.key).toString().trim();
      final pin = normalizePin((v['pin'] ?? '').toString());
      if (uid.isNotEmpty) byUid[uid] = v;
      if (pin.isNotEmpty) byPin[pin] = v;
    }
    return {'byUid': byUid, 'byPin': byPin};
  }

  Map<String, dynamic> applyMasterContact(
    Map<String, dynamic> item,
    Map<String, Map<String, dynamic>> contactsByUid,
    Map<String, Map<String, dynamic>> contactsByPin, {
    List<String> uidFields = const ['uid', 'peerUid', 'senderUid', 'authorUid'],
    String pinField = 'pin',
    String altPinField = 'authorPin',
    String nameField = 'name',
    String altNameField = 'authorName',
    String photoField = 'photoBase64',
    String altPhotoField = 'authorPhotoBase64',
  }) {
    Map<String, dynamic>? master;
    for (final f in uidFields) {
      final candidate = (item[f] ?? '').toString().trim();
      if (candidate.isNotEmpty && contactsByUid.containsKey(candidate)) {
        master = contactsByUid[candidate];
        break;
      }
    }
    if (master == null) {
      for (final pf in [pinField, altPinField]) {
        final p = normalizePin((item[pf] ?? '').toString());
        if (p.isNotEmpty && contactsByPin.containsKey(p)) {
          master = contactsByPin[p];
          break;
        }
      }
    }
    if (master == null) return Map<String, dynamic>.from(item);

    final copy = Map<String, dynamic>.from(item);
    final masterName = (master['name'] ?? '').toString().trim();
    final masterPhoto = (master['photoBase64'] ?? '').toString();
    final masterPin = normalizePin((master['pin'] ?? '').toString());
    final masterUid = (master['uid'] ?? '').toString().trim();

    if (masterName.isNotEmpty) {
      if (copy.containsKey(nameField) || !copy.containsKey(altNameField)) {
        copy[nameField] = masterName;
      }
      if (copy.containsKey(altNameField)) {
        copy[altNameField] = masterName;
      }
    }
    if (masterPhoto.isNotEmpty) {
      if (copy.containsKey(photoField) || !copy.containsKey(altPhotoField)) {
        copy[photoField] = masterPhoto;
      }
      if (copy.containsKey(altPhotoField)) {
        copy[altPhotoField] = masterPhoto;
      }
    }
    if (masterPin.isNotEmpty) {
      if (copy.containsKey(pinField)) copy[pinField] = masterPin;
      if (copy.containsKey(altPinField)) copy[altPinField] = masterPin;
    }
    if (masterUid.isNotEmpty && (copy['uid'] == null || copy['uid'].toString().isEmpty)) {
      copy['uid'] = masterUid;
    }
    return copy;
  }

  Future<void> saveChats(Iterable<Map<String, dynamic>> chats) async {
    final map = <String, Map<String, dynamic>>{};
    for (final c in chats) {
      final id = (c['uid'] ?? c['peerUid'] ?? c['chatId'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      map[id] = Map<String, dynamic>.from(c);
    }
    await _writeMapOfMaps(_chatsKey, map);
  }

  Future<List<Map<String, dynamic>>> getChatsResolved() async {
    final idx = await contactIndexes();
    final byUid = idx['byUid']!;
    final byPin = idx['byPin']!;
    final raw = await _readMapOfMaps(_chatsKey);
    return raw.values.map((c) => applyMasterContact(c, byUid, byPin)).toList();
  }

  Future<void> saveGroups(Iterable<Map<String, dynamic>> groups) async {
    final current = await _readMapOfMaps(_groupsKey);
    for (final g in groups) {
      final id = (g['id'] ?? g['groupId'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      final existing = current[id] ?? <String, dynamic>{};
      current[id] = {
        ...existing,
        ...g,
        'id': id,
        'updatedAt': g['updatedAt'] ?? existing['updatedAt'] ?? DateTime.now().millisecondsSinceEpoch,
      };
    }
    await _writeMapOfMaps(_groupsKey, current);
  }

  Future<void> upsertGroup(Map<String, dynamic> group) async {
    final id = (group['id'] ?? group['groupId'] ?? '').toString().trim();
    if (id.isEmpty) return;
    await saveGroups([{...group, 'id': id}]);
  }

  Future<void> removeGroupLocal(String groupId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return;
    final current = await _readMapOfMaps(_groupsKey);
    current.remove(cleanId);
    await _writeMapOfMaps(_groupsKey, current);

    final msgsMap = await _readMapOfMaps(_groupMessagesKey);
    msgsMap.remove(cleanId);
    await _writeMapOfMaps(_groupMessagesKey, msgsMap);
  }

  Future<Map<String, dynamic>?> getGroupById(String groupId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return null;
    final current = await _readMapOfMaps(_groupsKey);
    final found = current[cleanId];
    return found != null ? Map<String, dynamic>.from(found) : null;
  }

  Future<List<Map<String, dynamic>>> getGroupsResolved() async {
    final idx = await contactIndexes();
    final byUid = idx['byUid']!;
    final byPin = idx['byPin']!;
    final raw = await _readMapOfMaps(_groupsKey);
    final list = raw.values.map((g) {
      final copy = Map<String, dynamic>.from(g);
      final originalGroupName = (copy['name'] ?? '').toString().trim();
      final originalGroupPhoto = (copy['photoBase64'] ?? '').toString();
      final ownerUid = (copy['ownerUid'] ?? '').toString().trim();
      final ownerPin = normalizePin((copy['ownerPin'] ?? '').toString());
      Map<String, dynamic>? ownerMaster;
      if (ownerUid.isNotEmpty && byUid.containsKey(ownerUid)) {
        ownerMaster = byUid[ownerUid];
      } else if (ownerPin.isNotEmpty && byPin.containsKey(ownerPin)) {
        ownerMaster = byPin[ownerPin];
      }
      if (ownerMaster != null) {
        copy['ownerName'] = (ownerMaster['name'] ?? copy['ownerName'] ?? '').toString();
        copy['ownerPhotoBase64'] = (ownerMaster['photoBase64'] ?? copy['ownerPhotoBase64'] ?? '').toString();
      }
      if (originalGroupName.isNotEmpty) {
        copy['name'] = originalGroupName;
      }
      copy['photoBase64'] = originalGroupPhoto;
      return copy;
    }).toList();
    list.sort((a, b) {
      final ta = (a['updatedAt'] is int) ? a['updatedAt'] as int : 0;
      final tb = (b['updatedAt'] is int) ? b['updatedAt'] as int : 0;
      return tb.compareTo(ta);
    });
    return list;
  }

  Future<List<Map<String, dynamic>>> getGroupMessages(String groupId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return const <Map<String, dynamic>>[];
    final map = await _readMapOfMaps(_groupMessagesKey);
    final rawGroup = map[cleanId] ?? <String, dynamic>{};
    final idx = await contactIndexes();
    final byUid = idx['byUid']!;
    final byPin = idx['byPin']!;

    final list = <Map<String, dynamic>>[];
    rawGroup.forEach((k, v) {
      if (v is Map) {
        final item = Map<String, dynamic>.from(v);
        item['id'] = (item['id'] ?? k).toString();
        final resolved = applyMasterContact(
          item,
          byUid,
          byPin,
          uidFields: const ['senderUid', 'uid'],
          pinField: 'senderPin',
          nameField: 'senderName',
          photoField: 'senderPhotoBase64',
        );
        list.add(resolved);
      }
    });
    list.sort((a, b) {
      final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
      final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
      return ta.compareTo(tb);
    });
    return list;
  }

  Future<void> upsertGroupMessages(String groupId, Iterable<Map<String, dynamic>> messages) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return;
    final map = await _readMapOfMaps(_groupMessagesKey);
    final groupMap = Map<String, dynamic>.from(map[cleanId] ?? <String, dynamic>{});
    for (final m in messages) {
      final id = (m['id'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      final existing = groupMap[id] is Map ? Map<String, dynamic>.from(groupMap[id] as Map) : <String, dynamic>{};
      final ts = (m['timestamp'] is int)
          ? m['timestamp'] as int
          : ((existing['timestamp'] is int) ? existing['timestamp'] as int : DateTime.now().millisecondsSinceEpoch);
      groupMap[id] = {
        ...existing,
        ...m,
        'id': id,
        'timestamp': ts,
        'pendingSync': m['pendingSync'] == true,
      };
    }
    map[cleanId] = groupMap;
    await _writeMapOfMaps(_groupMessagesKey, map);
  }

  Future<void> markGroupMessageSynced(String groupId, String localMsgId, String remoteMsgId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty || localMsgId.trim().isEmpty) return;
    final map = await _readMapOfMaps(_groupMessagesKey);
    final groupMap = Map<String, dynamic>.from(map[cleanId] ?? <String, dynamic>{});
    final existing = groupMap.remove(localMsgId);
    if (existing is Map) {
      final copy = Map<String, dynamic>.from(existing);
      copy['id'] = remoteMsgId.trim().isNotEmpty ? remoteMsgId.trim() : localMsgId;
      copy['pendingSync'] = false;
      copy['status'] = 'D';
      groupMap[copy['id'].toString()] = copy;
      map[cleanId] = groupMap;
      await _writeMapOfMaps(_groupMessagesKey, map);
    }
  }

  Future<void> saveStatuses(Iterable<Map<String, dynamic>> statuses) async {
    final map = <String, Map<String, dynamic>>{};
    for (final s in statuses) {
      final id = (s['id'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      map[id] = Map<String, dynamic>.from(s);
    }
    await _writeMapOfMaps(_statusesKey, map);
  }

  Future<List<Map<String, dynamic>>> getStatusesResolved() async {
    final idx = await contactIndexes();
    final byUid = idx['byUid']!;
    final byPin = idx['byPin']!;
    final raw = await _readMapOfMaps(_statusesKey);
    final list = raw.values.map((s) {
      final resolved = applyMasterContact(
        s,
        byUid,
        byPin,
        uidFields: const ['uid', 'authorUid'],
      );
      if (resolved['comments'] is List) {
        final comments = (resolved['comments'] as List)
            .whereType<Map>()
            .map((c) => applyMasterContact(
                  Map<String, dynamic>.from(c),
                  byUid,
                  byPin,
                  uidFields: const ['uid', 'authorUid'],
                ))
            .toList();
        resolved['comments'] = comments;
      }
      return resolved;
    }).toList();
    list.sort((a, b) {
      final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
      final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
      return tb.compareTo(ta);
    });
    return list;
  }

  Future<void> enqueuePendingOp(Map<String, dynamic> op) async {
    final ops = await _readListOfMaps(_pendingOpsKey);
    final entry = <String, dynamic>{
      'id': op['id'] ?? '${DateTime.now().microsecondsSinceEpoch}',
      'type': op['type'],
      'payload': op['payload'] ?? <String, dynamic>{},
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    };
    ops.add(entry);
    await _writeListOfMaps(_pendingOpsKey, ops);
  }

  Future<List<Map<String, dynamic>>> getPendingOps() => _readListOfMaps(_pendingOpsKey);

  Future<void> removePendingOp(String opId) async {
    final ops = await _readListOfMaps(_pendingOpsKey);
    ops.removeWhere((e) => (e['id'] ?? '').toString() == opId);
    await _writeListOfMaps(_pendingOpsKey, ops);
  }

  Future<void> setLastSyncMs(int ms) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastSyncKey, ms);
  }

  Future<int> getLastSyncMs() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_lastSyncKey) ?? 0;
  }
}
