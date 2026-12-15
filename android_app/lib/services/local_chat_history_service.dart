import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

class LocalChatHistoryService {
  LocalChatHistoryService._();
  static final LocalChatHistoryService instance = LocalChatHistoryService._();

  final Map<String, List<Map<String, dynamic>>> _directMemory = {};
  final Map<String, List<Map<String, dynamic>>> _groupMemory = {};
  final Map<String, Map<String, dynamic>> _chatShortcutPeers = {};
  final Map<String, Set<String>> _hiddenDirectIds = {};
  final Map<String, Set<String>> _hiddenGroupIds = {};
  final Set<String> _clearedDirectChats = {};
  final Set<String> _clearedGroupChats = {};

  Future<File> _storeFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/tau_local_history');
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return File('${folder.path}/history_cache_v1.json');
  }

  Future<void> _persistToDisk() async {
    try {
      final file = await _storeFile();
      final payload = {
        'direct': _directMemory,
        'group': _groupMemory,
        'chatShortcuts': _chatShortcutPeers,
        'hiddenDirect': _hiddenDirectIds.map((k, v) => MapEntry(k, v.toList())),
        'hiddenGroup': _hiddenGroupIds.map((k, v) => MapEntry(k, v.toList())),
        'clearedDirect': _clearedDirectChats.toList(),
        'clearedGroup': _clearedGroupChats.toList(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }

  Future<void> ensureLoaded() async {
    try {
      final file = await _storeFile();
      if (!await file.exists()) return;
      final rawStr = await file.readAsString();
      if (rawStr.trim().isEmpty) return;
      final decoded = jsonDecode(rawStr);
      if (decoded is! Map) return;

      if (decoded['direct'] is Map) {
        (decoded['direct'] as Map).forEach((chatId, listVal) {
          if (listVal is List) {
            _directMemory[chatId.toString()] = listVal
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          }
        });
      }
      if (decoded['group'] is Map) {
        (decoded['group'] as Map).forEach((groupId, listVal) {
          if (listVal is List) {
            _groupMemory[groupId.toString()] = listVal
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          }
        });
      }
      if (decoded['chatShortcuts'] is Map) {
        (decoded['chatShortcuts'] as Map).forEach((uidKey, val) {
          if (val is Map) {
            final item = Map<String, dynamic>.from(val);
            item['uid'] = uidKey.toString();
            _chatShortcutPeers[uidKey.toString()] = item;
          }
        });
      }
      if (decoded['hiddenDirect'] is Map) {
        (decoded['hiddenDirect'] as Map).forEach((k, v) {
          if (v is List) {
            _hiddenDirectIds[k.toString()] = v.map((e) => e.toString()).toSet();
          }
        });
      }
      if (decoded['hiddenGroup'] is Map) {
        (decoded['hiddenGroup'] as Map).forEach((k, v) {
          if (v is List) {
            _hiddenGroupIds[k.toString()] = v.map((e) => e.toString()).toSet();
          }
        });
      }
      if (decoded['clearedDirect'] is List) {
        _clearedDirectChats
          ..clear()
          ..addAll((decoded['clearedDirect'] as List).map((e) => e.toString()));
      }
      if (decoded['clearedGroup'] is List) {
        _clearedGroupChats
          ..clear()
          ..addAll((decoded['clearedGroup'] as List).map((e) => e.toString()));
      }
    } catch (_) {}
  }

  Future<void> upsertChatShortcuts(List<Map<String, dynamic>> peers) async {
    await ensureLoaded();
    bool changed = false;
    for (final p in peers) {
      final uid = (p['uid'] ?? '').toString().trim();
      if (uid.isEmpty) continue;
      final existing = _chatShortcutPeers[uid] ?? <String, dynamic>{};
      final nextName = (p['name'] ?? '').toString().trim();
      final nextPin = (p['pin'] ?? '').toString().trim();
      final nextPhoto = (p['photoBase64'] ?? '').toString();
      final nextStatus = (p['statusMessage'] ?? '').toString();
      final nextAddedAt = (p['addedAt'] is int)
          ? p['addedAt'] as int
          : ((existing['addedAt'] is int)
              ? existing['addedAt'] as int
              : DateTime.now().millisecondsSinceEpoch);

      final updated = <String, dynamic>{
        ...existing,
        'uid': uid,
        'name': nextName.isNotEmpty ? nextName : (existing['name'] ?? 'Kontak'),
        'pin': nextPin.isNotEmpty ? nextPin : (existing['pin'] ?? ''),
        'photoBase64': nextPhoto.isNotEmpty ? nextPhoto : (existing['photoBase64'] ?? ''),
        'statusMessage': nextStatus.isNotEmpty ? nextStatus : (existing['statusMessage'] ?? ''),
        'addedAt': nextAddedAt,
      };
      if (updated.toString() != existing.toString()) {
        _chatShortcutPeers[uid] = updated;
        changed = true;
      }
    }
    if (changed) {
      await _persistToDisk();
    }
  }

  List<Map<String, dynamic>> getChatShortcuts() {
    final list = _chatShortcutPeers.values
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    list.sort((a, b) {
      final ta = (a['addedAt'] is int) ? a['addedAt'] as int : 0;
      final tb = (b['addedAt'] is int) ? b['addedAt'] as int : 0;
      return ta.compareTo(tb);
    });
    return list;
  }

  Future<void> removeChatShortcuts(Iterable<String> uids) async {
    await ensureLoaded();
    bool changed = false;
    for (final rawUid in uids) {
      final uid = rawUid.trim();
      if (uid.isEmpty) continue;
      if (_chatShortcutPeers.remove(uid) != null) {
        changed = true;
      }
    }
    if (changed) {
      await _persistToDisk();
    }
  }

  List<Map<String, dynamic>> getDirectMessages(String chatId) {
    if (_clearedDirectChats.contains(chatId)) return const [];
    final hidden = _hiddenDirectIds[chatId] ?? const <String>{};
    final items = (_directMemory[chatId] ?? const <Map<String, dynamic>>[])
        .where((m) => !hidden.contains((m['id'] ?? '').toString()))
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    items.sort((a, b) {
      final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
      final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
      return ta.compareTo(tb);
    });
    return items;
  }

  List<Map<String, dynamic>> getGroupMessages(String groupId) {
    if (_clearedGroupChats.contains(groupId)) return const [];
    final hidden = _hiddenGroupIds[groupId] ?? const <String>{};
    final items = (_groupMemory[groupId] ?? const <Map<String, dynamic>>[])
        .where((m) => !hidden.contains((m['id'] ?? '').toString()))
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    items.sort((a, b) {
      final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
      final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
      return ta.compareTo(tb);
    });
    return items;
  }

  Future<void> upsertDirectMessages(String chatId, List<Map<String, dynamic>> incoming) async {
    await ensureLoaded();
    if (_clearedDirectChats.contains(chatId) && incoming.isNotEmpty) {
      final currentList = _directMemory[chatId] ?? <Map<String, dynamic>>[];
      final existingIds = {
        for (final m in currentList)
          if ((m['id'] ?? '').toString().isNotEmpty) (m['id'] ?? '').toString(): m
      };
      for (final msg in incoming) {
        final id = (msg['id'] ?? '').toString();
        final copy = Map<String, dynamic>.from(msg);
        if (copy['timestamp'] is! int) {
          copy['timestamp'] = DateTime.now().millisecondsSinceEpoch;
        }
        if (id.isNotEmpty) {
          existingIds[id] = {...?existingIds[id], ...copy};
        } else {
          currentList.add(copy);
        }
      }
      _directMemory[chatId] = [
        ...existingIds.values,
        ...currentList.where((m) => (m['id'] ?? '').toString().isEmpty),
      ];
      _clearedDirectChats.remove(chatId);
      await _persistToDisk();
      return;
    }

    final currentList = _directMemory[chatId] ?? <Map<String, dynamic>>[];
    final byId = <String, Map<String, dynamic>>{};
    final noIdList = <Map<String, dynamic>>[];

    for (final m in currentList) {
      final id = (m['id'] ?? '').toString();
      if (id.isNotEmpty) {
        byId[id] = Map<String, dynamic>.from(m);
      } else {
        noIdList.add(Map<String, dynamic>.from(m));
      }
    }

    for (final msg in incoming) {
      final id = (msg['id'] ?? '').toString();
      final copy = Map<String, dynamic>.from(msg);
      if (copy['timestamp'] is! int) {
        copy['timestamp'] = DateTime.now().millisecondsSinceEpoch;
      }
      if (id.isNotEmpty) {
        final prev = byId[id];
        byId[id] = {
          ...?prev,
          ...copy,
          'localMediaPath': ((copy['localMediaPath'] ?? '').toString().isNotEmpty)
              ? copy['localMediaPath']
              : (prev?['localMediaPath'] ?? ''),
        };
      } else {
        noIdList.add(copy);
      }
    }

    _directMemory[chatId] = [...byId.values, ...noIdList];
    await _persistToDisk();
  }

  Future<void> upsertGroupMessages(String groupId, List<Map<String, dynamic>> incoming) async {
    await ensureLoaded();
    final currentList = _groupMemory[groupId] ?? <Map<String, dynamic>>[];
    final byId = <String, Map<String, dynamic>>{};
    final noIdList = <Map<String, dynamic>>[];

    for (final m in currentList) {
      final id = (m['id'] ?? '').toString();
      if (id.isNotEmpty) {
        byId[id] = Map<String, dynamic>.from(m);
      } else {
        noIdList.add(Map<String, dynamic>.from(m));
      }
    }

    for (final msg in incoming) {
      final id = (msg['id'] ?? '').toString();
      final copy = Map<String, dynamic>.from(msg);
      if (copy['timestamp'] is! int) {
        copy['timestamp'] = DateTime.now().millisecondsSinceEpoch;
      }
      if (id.isNotEmpty) {
        final prev = byId[id];
        byId[id] = {
          ...?prev,
          ...copy,
          'localMediaPath': ((copy['localMediaPath'] ?? '').toString().isNotEmpty)
              ? copy['localMediaPath']
              : (prev?['localMediaPath'] ?? ''),
        };
      } else {
        noIdList.add(copy);
      }
    }

    _groupMemory[groupId] = [...byId.values, ...noIdList];
    if (incoming.isNotEmpty) {
      _clearedGroupChats.remove(groupId);
    }
    await _persistToDisk();
  }

  Future<void> appendDirectMessageLocal(String chatId, Map<String, dynamic> msg) async {
    await ensureLoaded();
    _clearedDirectChats.remove(chatId);
    final list = _directMemory[chatId] ?? <Map<String, dynamic>>[];
    final copy = Map<String, dynamic>.from(msg);
    if (copy['timestamp'] is! int) {
      copy['timestamp'] = DateTime.now().millisecondsSinceEpoch;
    }
    final id = (copy['id'] ?? '').toString();
    if (id.isNotEmpty) {
      final idx = list.indexWhere((e) => (e['id'] ?? '').toString() == id);
      if (idx >= 0) {
        list[idx] = {...list[idx], ...copy};
      } else {
        list.add(copy);
      }
    } else {
      list.add(copy);
    }
    _directMemory[chatId] = list;
    await _persistToDisk();
  }

  Future<void> appendGroupMessageLocal(String groupId, Map<String, dynamic> msg) async {
    await ensureLoaded();
    _clearedGroupChats.remove(groupId);
    final list = _groupMemory[groupId] ?? <Map<String, dynamic>>[];
    final copy = Map<String, dynamic>.from(msg);
    if (copy['timestamp'] is! int) {
      copy['timestamp'] = DateTime.now().millisecondsSinceEpoch;
    }
    final id = (copy['id'] ?? '').toString();
    if (id.isNotEmpty) {
      final idx = list.indexWhere((e) => (e['id'] ?? '').toString() == id);
      if (idx >= 0) {
        list[idx] = {...list[idx], ...copy};
      } else {
        list.add(copy);
      }
    } else {
      list.add(copy);
    }
    _groupMemory[groupId] = list;
    await _persistToDisk();
  }

  Future<void> clearDirectChatLocalOnly(String chatId) async {
    await ensureLoaded();
    _clearedDirectChats.add(chatId);
    _directMemory[chatId] = <Map<String, dynamic>>[];
    _hiddenDirectIds.remove(chatId);
    await _persistToDisk();
  }

  Future<void> clearGroupChatLocalOnly(String groupId) async {
    await ensureLoaded();
    _clearedGroupChats.add(groupId);
    _groupMemory[groupId] = <Map<String, dynamic>>[];
    _hiddenGroupIds.remove(groupId);
    await _persistToDisk();
  }

  Future<void> deleteSingleDirectMessageLocalOnly(String chatId, String messageId) async {
    await ensureLoaded();
    if (messageId.trim().isEmpty) return;
    final set = _hiddenDirectIds.putIfAbsent(chatId, () => <String>{});
    set.add(messageId.trim());
    _directMemory[chatId]?.removeWhere((m) => (m['id'] ?? '').toString() == messageId.trim());
    await _persistToDisk();
  }

  Future<void> deleteSingleGroupMessageLocalOnly(String groupId, String messageId) async {
    await ensureLoaded();
    if (messageId.trim().isEmpty) return;
    final set = _hiddenGroupIds.putIfAbsent(groupId, () => <String>{});
    set.add(messageId.trim());
    _groupMemory[groupId]?.removeWhere((m) => (m['id'] ?? '').toString() == messageId.trim());
    await _persistToDisk();
  }
}
