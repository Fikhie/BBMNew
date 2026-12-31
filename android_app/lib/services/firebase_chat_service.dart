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
    if (_notifiedSoundMsgIds.contains(cleanKey)) return false;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final prevForKey = _lastSoundPlayedMsByKey[cleanKey] ?? 0;
    if (nowMs - prevForKey < 2000) return false;
    if (nowMs - _globalLastSoundMs < 450) return false;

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

  String _normalizePin(String rawPin) => _local.normalizePin(rawPin);

  String _formatConnectionError(Object error, String prefix) {
    final raw = error.toString().trim();
    return raw.isEmpty ? prefix : '$prefix: $raw';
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
      if (!controller.isClosed) controller.add(await getHiddenMessageIds(peerUid));
      final sub = _local.changes.listen((_) async {
        if (!controller.isClosed) controller.add(await getHiddenMessageIds(peerUid));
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
      await _local.enqueuePendingOp({
        'type': 'hide_messages',
        'payload': {'chatId': chatId, 'ids': cleanIds.toList()},
      });
    } catch (_) {}
  }

  Future<void> deleteMessageForEveryone({required String peerUid, required String messageId}) async {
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

<<<<<<< HEAD
  Future<void> editMessage({required String peerUid, required String messageId, required String newText}) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    final cleanPeer = peerUid.trim();
    final cleanId = messageId.trim();
    final cleanText = newText.trim();
    if (cleanPeer.isEmpty || cleanId.isEmpty || cleanText.isEmpty) return;
    final chatId = buildChatId(currentUid, cleanPeer);
    await _chatsRef.child(chatId).child('messages').child(cleanId).update({
      'text': cleanText,
      'edited': true,
      'editedAt': ServerValue.timestamp,
    });
  }

  Future<void> sendLocationMessage({
    required String peerUid,
    required double latitude,
    required double longitude,
    String label = 'Lokasi saat ini',
  }) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return;
    await unhideChatPeer(peerUid);
    final chatId = buildChatId(currentUid, peerUid.trim());
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final mapsUrl = 'https://maps.google.com/?q=$latitude,$longitude';
    final text = '$label: $latitude, $longitude ($mapsUrl)';
    await msgRef.set({
      'senderUid': currentUid,
      'receiverUid': peerUid.trim(),
      'type': 'location',
      'text': text,
      'latitude': latitude,
      'longitude': longitude,
      'mapsUrl': mapsUrl,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    });
    await _chatsRef.child(chatId).child('meta').set({
      'lastMessage': '📍 $label',
      'lastSenderUid': currentUid,
      'lastStatus': 'D',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> sendContactCardMessage({
    required String peerUid,
    required Map<String, dynamic> sharedContact,
  }) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return;
    await unhideChatPeer(peerUid);
    final chatId = buildChatId(currentUid, peerUid.trim());
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final cName = (sharedContact['name'] ?? 'Kontak tau').toString();
    final cPin = (sharedContact['pin'] ?? '').toString();
    final cUid = (sharedContact['uid'] ?? '').toString();
    await msgRef.set({
      'senderUid': currentUid,
      'receiverUid': peerUid.trim(),
      'type': 'contact',
      'text': 'Kontak: $cName${cPin.isNotEmpty ? ' (PIN: $cPin)' : ''}',
      'contactUid': cUid,
      'contactName': cName,
      'contactPin': cPin,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    });
    await _chatsRef.child(chatId).child('meta').set({
      'lastMessage': '👤 Kontak: $cName',
      'lastSenderUid': currentUid,
      'lastStatus': 'D',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> recordCallLog({
    required String peerUid,
    required String callType,
    required String direction,
    int durationSec = 0,
  }) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return;
    final chatId = buildChatId(currentUid, peerUid.trim());
    final ref = _callLogsRef.child(chatId).push();
    await ref.set({
      'type': 'call_log',
      'callType': callType,
      'direction': direction,
      'callerUid': direction == 'outgoing' ? currentUid : peerUid.trim(),
      'calleeUid': direction == 'outgoing' ? peerUid.trim() : currentUid,
      'durationSec': durationSec,
      'timestamp': ServerValue.timestamp,
    });
  }

  Stream<List<Map<String, dynamic>>> streamCallLogs(String peerUid) {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) {
      return Stream.value(const <Map<String, dynamic>>[]);
    }
    final chatId = buildChatId(currentUid, peerUid.trim());
    return _callLogsRef.child(chatId).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value is! Map) {
        return const <Map<String, dynamic>>[];
      }
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = <Map<String, dynamic>>[];
      for (final e in raw.entries) {
        if (e.value is! Map) continue;
        final item = Map<String, dynamic>.from(e.value as Map);
        item['id'] = e.key.toString();
        item['type'] = 'call_log';
        list.add(item);
      }
      list.sort((a, b) {
        final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
        final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
        return ta.compareTo(tb);
      });
      return list;
    });
  }

  Future<Map<String, dynamic>?> _getCurrentUserProfile() async {
    if (currentUid.isEmpty) return null;
    try {
      final snap = await _usersRef.child(currentUid).get();
      if (snap.exists && snap.value is Map) {
        final data = Map<String, dynamic>.from(snap.value as Map);
        data['uid'] = currentUid;
        return data;
      }
    } catch (_) {}
    final localMe = await _local.findContact(uid: currentUid);
    if (localMe != null) return localMe;
    final user = _auth.currentUser;
    if (user == null) return null;
    return {
      'uid': currentUid,
      'pin': '',
      'name': (user.displayName ?? user.email ?? 'Pengguna tau').toString(),
      'statusMessage': 'Tersedia di tau',
      'photoBase64': '',
    };
  }

  Future<Map<String, dynamic>?> findUserByPin(String pin) async {
    final cleanPin = _normalizePin(pin);
    if (cleanPin.isEmpty) return null;
    final localContact = await _local.findContact(pin: cleanPin);
    try {
      final idxSnap = await _pinIndexRef.child(cleanPin).get();
      if (idxSnap.exists && idxSnap.value != null) {
        final uid = idxSnap.value.toString().trim();
        if (uid.isNotEmpty) {
          final userSnap = await _usersRef.child(uid).get();
          if (userSnap.exists && userSnap.value is Map) {
            final data = Map<String, dynamic>.from(userSnap.value as Map);
            data['uid'] = uid;
            await _local.upsertContacts([data]);
            return data;
          }
        }
      }
    } catch (_) {}
    try {
      final snap = await _usersRef.orderByChild('pin').equalTo(cleanPin).get();
      if (snap.exists && snap.value != null) {
        final raw = Map<dynamic, dynamic>.from(snap.value as Map);
        final firstEntry = raw.entries.first;
        final data = Map<String, dynamic>.from(firstEntry.value as Map);
        data['uid'] = firstEntry.key.toString();
        await _local.upsertContacts([data]);
        return data;
      }
    } catch (_) {
      if (localContact != null) return localContact;
      rethrow;
    }
    return localContact;
  }

  Future<String> addContactByPin(String pin) async {
    if (currentUid.isEmpty) throw Exception('Anda belum login ke akun tau.');
    final cleanPin = _normalizePin(pin);
    final target = await findUserByPin(cleanPin);
    if (target == null) throw Exception('PIN $cleanPin tidak ditemukan di server.');
    final targetUid = target['uid'].toString();
    if (targetUid.isEmpty) throw Exception('Data UID target tidak valid.');
    if (targetUid == currentUid) throw Exception('Tidak dapat menambahkan PIN sendiri.');
    await unhideChatPeer(targetUid);
    final existingSnap = await _contactsRef.child(targetUid).get();
    if (existingSnap.exists && existingSnap.value is Map) {
      final existing = Map<dynamic, dynamic>.from(existingSnap.value as Map);
      final currentStatus = (existing['friendStatus'] ?? existing['status'] ?? 'accepted').toString().toLowerCase();
      return currentStatus == 'pending' ? 'pending' : 'accepted';
    }
    final me = await _getCurrentUserProfile();
    final myName = (me?['name'] ?? _auth.currentUser?.displayName ?? _auth.currentUser?.email ?? 'Pengguna tau').toString().trim();
    final myPin = _normalizePin((me?['pin'] ?? '').toString());
    final myStatusMsg = (me?['statusMessage'] ?? 'Tersedia di tau').toString();
    final myPhoto = (me?['photoBase64'] ?? '').toString();
    final targetName = (target['name'] ?? 'Pengguna tau').toString();
    final targetPin = _normalizePin((target['pin'] ?? cleanPin).toString());
    final targetStatusMsg = (target['statusMessage'] ?? 'Tersedia di tau').toString();
    final targetPhoto = (target['photoBase64'] ?? '').toString();
    if (myPin.isNotEmpty) await syncPinIndex(myPin, currentUid);
    final contactPayload = <String, dynamic>{
      'uid': targetUid,
      'pin': targetPin,
      'name': targetName,
      'statusMessage': targetStatusMsg,
      'photoBase64': targetPhoto,
      'friendStatus': 'pending',
      'status': 'pending',
      'isPending': true,
      'addedAt': DateTime.now().millisecondsSinceEpoch,
    };
    await _local.upsertContacts([contactPayload]);
    await _db.ref().update({
      'contacts/$currentUid/$targetUid': {...contactPayload, 'addedAt': ServerValue.timestamp},
      'contact_requests/$targetUid/$currentUid': {
        'requesterUid': currentUid,
        'requesterPin': myPin,
        'requesterName': myName.isEmpty ? 'Pengguna tau' : myName,
        'requesterStatusMessage': myStatusMsg,
        'requesterPhotoBase64': myPhoto,
        'targetUid': targetUid,
        'targetPin': targetPin,
        'targetName': targetName,
        'targetStatusMessage': targetStatusMsg,
        'targetPhotoBase64': targetPhoto,
        'status': 'pending',
        'requestedAt': ServerValue.timestamp,
      },
    });
    return 'pending';
  }

  Stream<List<Map<String, dynamic>>> streamIncomingContactRequests() {
    if (currentUid.isEmpty) return const Stream.empty();
    return _contactRequestsRef.child(currentUid).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return <Map<String, dynamic>>[];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = <Map<String, dynamic>>[];
      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final item = Map<String, dynamic>.from(entry.value as Map);
        final status = (item['status'] ?? 'pending').toString().toLowerCase();
        if (status != 'pending') continue;
        final reqUid = (item['requesterUid'] ?? entry.key).toString().trim();
        if (reqUid.isEmpty || reqUid == currentUid) continue;
        item['requesterUid'] = reqUid;
        list.add(item);
      }
      return list;
    });
  }

  Future<void> skipContactRequest(String requesterUid) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    final cleanReqUid = requesterUid.trim();
    if (cleanReqUid.isEmpty) throw Exception('UID pengirim permintaan tidak valid.');
    try {
      final reqSnap = await _contactRequestsRef.child(currentUid).child(cleanReqUid).get();
      Map<dynamic, dynamic> reqData = reqSnap.exists && reqSnap.value is Map ? Map<dynamic, dynamic>.from(reqSnap.value as Map) : {};
      await _db.ref().update({
        'contact_requests/$currentUid/$cleanReqUid': null,
        'contacts/$currentUid/$cleanReqUid': {
          'uid': cleanReqUid,
          'pin': _normalizePin((reqData['requesterPin'] ?? '').toString()),
          'name': (reqData['requesterName'] ?? 'Pengguna tau').toString(),
          'friendStatus': 'pending',
          'status': 'pending',
          'isPending': true,
          'isSkipped': true,
          'addedAt': ServerValue.timestamp,
        },
      });
    } catch (e) {
      throw Exception(_formatConnectionError(e, 'Gagal melewatkan permintaan'));
    }
  }

  Future<void> respondContactRequest({required String requesterUid, required bool accept}) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    final cleanReqUid = requesterUid.trim();
    if (cleanReqUid.isEmpty) throw Exception('UID pengirim permintaan tidak valid.');
    final reqSnap = await _contactRequestsRef.child(currentUid).child(cleanReqUid).get();
    Map<dynamic, dynamic> reqData = reqSnap.exists && reqSnap.value is Map ? Map<dynamic, dynamic>.from(reqSnap.value as Map) : {};
    if (!accept) {
      await _local.removeContact(cleanReqUid);
      await _db.ref().update({'contact_requests/$currentUid/$cleanReqUid': null, 'contacts/$cleanReqUid/$currentUid': null});
      return;
    }
    final me = await _getCurrentUserProfile();
    final myPin = _normalizePin((me?['pin'] ?? reqData['targetPin'] ?? '').toString());
    final myName = (me?['name'] ?? reqData['targetName'] ?? _auth.currentUser?.email ?? 'Pengguna tau').toString();
    final reqPin = _normalizePin((reqData['requesterPin'] ?? '').toString());
    final reqName = (reqData['requesterName'] ?? 'Pengguna tau').toString();
    await _local.upsertContacts([{'uid': cleanReqUid, 'pin': reqPin, 'name': reqName, 'friendStatus': 'accepted', 'status': 'accepted', 'isPending': false}]);
    await _db.ref().update({
      'contacts/$currentUid/$cleanReqUid': {'uid': cleanReqUid, 'pin': reqPin, 'name': reqName, 'friendStatus': 'accepted', 'status': 'accepted', 'isPending': false, 'addedAt': ServerValue.timestamp},
      'contact_requests/$currentUid/$cleanReqUid': null,
    });
    try {
      await _db.ref('contacts/$cleanReqUid/$currentUid').set({'uid': currentUid, 'pin': myPin, 'name': myName, 'friendStatus': 'accepted', 'status': 'accepted', 'isPending': false, 'addedAt': ServerValue.timestamp});
    } catch (_) {}
  }

  Future<void> updateProfilePhoto(String photoBase64) async {
    if (currentUid.isEmpty) return;
    await _local.upsertContacts([{'uid': currentUid, 'photoBase64': photoBase64}]);
    await _usersRef.child(currentUid).update({'photoBase64': photoBase64});
  }

  Stream<List<Map<String, dynamic>>> streamContacts() {
    if (currentUid.isEmpty) return const Stream.empty();
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _local.getContacts();
      if (cached.isNotEmpty && !controller.isClosed) controller.add(cached);
      final localSub = _local.changes.listen((_) async {
        if (!controller.isClosed) controller.add(await _local.getContacts());
      });
      final sub = _contactsRef.onValue.listen((event) async {
        if (!event.snapshot.exists || event.snapshot.value is! Map) {
          if (!controller.isClosed) controller.add(await _local.getContacts());
          return;
        }
        final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        final list = raw.entries.where((e) => e.value is Map).map<Map<String, dynamic>>((e) {
          final item = Map<String, dynamic>.from(e.value as Map);
          item['uid'] = e.key.toString();
          return item;
        }).toList();
        await _local.upsertContacts(list);
        if (!controller.isClosed) controller.add(await _local.getContacts());
      });
      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Stream<List<Map<String, dynamic>>> streamChatList() {
    if (currentUid.isEmpty) return const Stream.empty();
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      List<Map<String, dynamic>> latestContacts = const <Map<String, dynamic>>[];
      Future<void> emitFiltered() async {
        if (controller.isClosed) return;
        final hiddenPeers = await getHiddenChatPeers();
        final resolved = await _local.getChatsResolved();
        final idx = await _local.contactIndexes();
        final source = latestContacts.isNotEmpty
            ? latestContacts.map((c) => _local.applyMasterContact(c, idx['byUid']!, idx['byPin']!)).toList()
            : resolved;
        controller.add(source.where((c) {
          final uid = (c['uid'] ?? '').toString().trim();
          return uid.isNotEmpty && !hiddenPeers.contains(uid);
        }).toList());
      }
      await emitFiltered();
      final localSub = _local.changes.listen((_) => emitFiltered());
      final sub = _contactsRef.onValue.listen((event) async {
        if (!event.snapshot.exists || event.snapshot.value is! Map) {
          latestContacts = const <Map<String, dynamic>>[];
          await emitFiltered();
          return;
        }
        final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        latestContacts = raw.entries.where((e) => e.value is Map).map<Map<String, dynamic>>((e) {
          final item = Map<String, dynamic>.from(e.value as Map);
          item['uid'] = e.key.toString();
          return item;
        }).toList();
        await _local.upsertContacts(latestContacts);
        await _local.saveChats(latestContacts);
        await emitFiltered();
      });
      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Stream<Map<String, dynamic>?> streamChatSummary(String peerUid) {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return Stream.value(null);
    final chatId = buildChatId(currentUid, peerUid.trim());
    return _chatsRef.child(chatId).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value is! Map) return null;
      final root = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final metaMap = root['meta'] is Map ? Map<dynamic, dynamic>.from(root['meta'] as Map) : <dynamic, dynamic>{};
      return {
        'lastMessage': (metaMap['lastMessage'] ?? '').toString(),
        'lastSenderUid': (metaMap['lastSenderUid'] ?? '').toString(),
        'isSentByMe': (metaMap['lastSenderUid'] ?? '').toString() == currentUid,
        'status': (metaMap['lastStatus'] ?? 'D').toString(),
        'isRead': (metaMap['lastStatus'] ?? '').toString().toUpperCase() == 'R',
      };
    });
  }

  Future<void> sendMessage({
    required String peerUid,
    required String text,
    bool isPing = false,
    String? audioBase64,
    int? audioDurationSec,
    String? mediaType,
    String? mediaBase64,
    String? mediaName,
  }) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return;
    await unhideChatPeer(peerUid);
    final chatId = buildChatId(currentUid, peerUid.trim());
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final bodyText = isPing ? 'PING!!!' : text.trim();
    final payload = <String, dynamic>{
      'senderUid': currentUid,
      'receiverUid': peerUid,
      'type': isPing ? 'ping' : ((mediaType ?? '').isNotEmpty ? mediaType : 'text'),
      'text': bodyText,
      'audioBase64': audioBase64 ?? '',
      'audioDurationSec': audioDurationSec ?? 0,
      'mediaBase64': mediaBase64 ?? '',
      'mediaName': mediaName ?? '',
      'isPing': isPing,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    };
    await msgRef.set(payload);
    await _chatsRef.child(chatId).child('meta').set({
      'lastMessage': bodyText,
      'lastSenderUid': currentUid,
      'lastStatus': 'D',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Stream<List<Map<String, dynamic>>> streamMessages(String peerUid) {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return const Stream.empty();
    final chatId = buildChatId(currentUid, peerUid.trim());
    return _chatsRef.child(chatId).child('messages').onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value is! Map) return <Map<String, dynamic>>[];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = <Map<String, dynamic>>[];
      for (final e in raw.entries) {
        if (e.value is! Map) continue;
        final item = Map<String, dynamic>.from(e.value as Map);
        item['id'] = e.key.toString();
        list.add(item);
      }
      list.sort((a, b) => ((a['timestamp'] is int ? a['timestamp'] as int : 0)).compareTo(b['timestamp'] is int ? b['timestamp'] as int : 0));
      return list;
    });
  }

  Future<String> startCall({required String peerUid, required String peerName, required String callType}) async {
    final callId = buildChatId(currentUid, peerUid);
    await _callsRef.child(callId).set({
      'callId': callId,
      'callerUid': currentUid,
      'calleeUid': peerUid,
      'peerName': peerName,
      'callType': callType,
      'status': 'calling',
      'updatedAt': ServerValue.timestamp,
    });
    return callId;
  }

  Future<void> updateCallStatus(String callId, String status) async {
    await _callsRef.child(callId).update({'status': status, 'updatedAt': ServerValue.timestamp});
  }

  DatabaseReference callRef(String callId) => _callsRef.child(callId);

  bool isGroupAdminMap(Map<dynamic, dynamic>? groupData, String uid) {
    if (groupData == null || uid.trim().isEmpty) return false;
    if ((groupData['ownerUid'] ?? '').toString().trim() == uid.trim()) return true;
    final admins = groupData['admins'];
    return admins is Map && admins[uid.trim()] == true;
  }

  Stream<List<Map<String, dynamic>>> streamGroups() {
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _local.getGroupsResolved();
      if (!controller.isClosed) controller.add(cached);
      final localSub = _local.changes.listen((_) async {
        if (!controller.isClosed) controller.add(await _local.getGroupsResolved());
      });
      final sub = _groupsRef.onValue.listen((event) async {
        if (!event.snapshot.exists || event.snapshot.value is! Map) {
          if (!controller.isClosed) controller.add(await _local.getGroupsResolved());
          return;
        }
        final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        final list = raw.entries.where((e) => e.value is Map).map((e) {
          final m = Map<String, dynamic>.from(e.value as Map);
          m['id'] = e.key.toString();
          return m;
        }).toList();
        await _local.saveGroups(list);
        if (!controller.isClosed) controller.add(await _local.getGroupsResolved());
      });
      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Future<void> createGroup({
    required String name,
    required String description,
    bool fromSyncQueue = false,
  }) async {
    if (currentUid.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final localId = 'local_grp_$nowMs';
    final payload = {
      'id': localId,
      'name': name.trim(),
      'description': description.trim(),
      'ownerUid': currentUid,
      'admins': {currentUid: true},
      'members': {currentUid: true},
      'lastMessage': 'Grup dibuat',
      'updatedAt': nowMs,
      'pendingSync': !fromSyncQueue,
    };
    await _local.upsertGroup(payload);

    try {
      await _groupsRef.push().set({
        'name': name.trim(),
        'description': description.trim(),
        'ownerUid': currentUid,
        'admins': {currentUid: true},
        'members': {currentUid: true},
        'lastMessage': 'Grup dibuat',
        'updatedAt': ServerValue.timestamp,
      });
      await _local.removeGroupLocal(localId);
    } catch (_) {
      if (!fromSyncQueue) {
        await _local.enqueuePendingOp({
          'type': 'create_group',
          'payload': {'name': name.trim(), 'description': description.trim()},
        });
      }
    }
  }

  Future<void> deleteGroup(String groupId, {bool fromSyncQueue = false}) async {
    final cleanId = groupId.trim();
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    if (cleanId.isEmpty) throw Exception('ID group tidak valid.');
    await _local.removeGroupLocal(cleanId);
    try {
      await _groupsRef.child(cleanId).remove();
      try {
        await _groupMessagesRef.child(cleanId).remove();
      } catch (_) {}
    } catch (_) {
      if (!fromSyncQueue) {
        await _local.enqueuePendingOp({
          'type': 'delete_group',
          'payload': {'groupId': cleanId},
        });
      }
    }
  }

  Future<void> postStatus({required String authorName, required String authorPin, required String content, String mood = 'Online'}) async {
    if (currentUid.isEmpty) return;
    await _statusesRef.push().set({
      'uid': currentUid,
      'authorName': authorName,
      'authorPin': authorPin,
      'content': content.trim(),
      'text': content.trim(),
      'mood': mood,
      'timestamp': ServerValue.timestamp,
    });
  }

  Stream<Map<String, dynamic>?> streamServerNotice() => _db.ref('server_notice').onValue.map((event) {
        if (!event.snapshot.exists || event.snapshot.value is! Map) return null;
        final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        if (raw['active'] != true) return null;
        return {
          'active': true,
          'badge': (raw['badge'] ?? 'SERVER').toString(),
          'title': (raw['title'] ?? 'Pemberitahuan Server').toString(),
          'message': (raw['message'] ?? '').toString(),
          'updatedAt': (raw['updatedAt'] ?? '').toString(),
        };
      });

  Future<void> updateServerNotice({required String title, required String message, String badge = 'SERVER', bool active = true}) async {
    await _db.ref('server_notice').set({
      'active': active,
      'badge': badge.trim().isEmpty ? 'SERVER' : badge.trim(),
      'title': title.trim(),
      'message': message.trim(),
      'updatedAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> updateProfileName(String newName) async {
    if (currentUid.isEmpty || newName.trim().isEmpty) return;
    await _local.upsertContacts([{'uid': currentUid, 'name': newName.trim()}]);
    await _usersRef.child(currentUid).update({'name': newName.trim(), 'updatedAt': ServerValue.timestamp});
  }

  Future<void> deleteMultipleChats(Iterable<String> peerUids) async {
    await hideChatPeers(peerUids);
  }

  // --- Group Messages (Offline-first + Master Contact Dynamic Resolution) ---
  Stream<List<Map<String, dynamic>>> streamGroupMessages(String groupId) {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return Stream.value(const <Map<String, dynamic>>[]);
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _local.getGroupMessages(cleanId);
      if (!controller.isClosed) controller.add(cached);

      final localSub = _local.changes.listen((_) async {
        if (!controller.isClosed) {
          controller.add(await _local.getGroupMessages(cleanId));
        }
      });

      final sub = _groupMessagesRef.child(cleanId).onValue.listen((event) async {
        if (!event.snapshot.exists || event.snapshot.value is! Map) {
          if (!controller.isClosed) controller.add(await _local.getGroupMessages(cleanId));
          return;
        }
        final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        final list = <Map<String, dynamic>>[];
        for (final e in raw.entries) {
          if (e.value is! Map) continue;
          final item = Map<String, dynamic>.from(e.value as Map);
          item['id'] = e.key.toString();
          item['pendingSync'] = false;
          list.add(item);
        }
        await _local.upsertGroupMessages(cleanId, list);
        if (!controller.isClosed) {
          controller.add(await _local.getGroupMessages(cleanId));
        }
      }, onError: (_) async {
        if (!controller.isClosed) {
          controller.add(await _local.getGroupMessages(cleanId));
        }
      });

      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Future<String> sendGroupMessage({
    required String groupId,
    required String text,
    String? senderName,
    String? senderPin,
    bool isPing = false,
    String? audioBase64,
    int? audioDurationSec,
    String? mediaType,
    String? mediaBase64,
    String? mediaName,
    bool fromSyncQueue = false,
  }) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return '';

    final me = await _getCurrentUserProfile();
    final resolvedName = (senderName ?? '').trim().isNotEmpty
        ? senderName!.trim()
        : (me?['name'] ?? _auth.currentUser?.displayName ?? 'Anggota').toString();
    final resolvedPin = (senderPin ?? '').trim().isNotEmpty
        ? _normalizePin(senderPin!)
        : _normalizePin((me?['pin'] ?? '').toString());
    final bodyText = isPing ? 'PING!!!' : text.trim();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final localMsgId = 'local_gmsg_$nowMs';

    final localPayload = <String, dynamic>{
      'id': localMsgId,
      'senderUid': currentUid,
      'senderName': resolvedName,
      'senderPin': resolvedPin,
      'type': isPing ? 'ping' : ((mediaType ?? '').isNotEmpty ? mediaType : 'text'),
      'text': bodyText,
      'audioBase64': audioBase64 ?? '',
      'audioDurationSec': audioDurationSec ?? 0,
      'mediaBase64': mediaBase64 ?? '',
      'mediaName': mediaName ?? '',
      'isPing': isPing,
      'status': fromSyncQueue ? 'D' : 'PENDING',
      'pendingSync': !fromSyncQueue,
      'timestamp': nowMs,
    };
    await _local.upsertGroupMessages(cleanId, [localPayload]);
    await _local.upsertGroup({
      'id': cleanId,
      'lastMessage': bodyText,
      'lastSenderUid': currentUid,
      'updatedAt': nowMs,
    });

    try {
      final msgRef = _groupMessagesRef.child(cleanId).push();
      await msgRef.set({
        'senderUid': currentUid,
        'senderName': resolvedName,
        'senderPin': resolvedPin,
        'type': isPing ? 'ping' : ((mediaType ?? '').isNotEmpty ? mediaType : 'text'),
        'text': bodyText,
        'audioBase64': audioBase64 ?? '',
        'audioDurationSec': audioDurationSec ?? 0,
        'mediaBase64': mediaBase64 ?? '',
        'mediaName': mediaName ?? '',
        'isPing': isPing,
        'status': 'D',
        'timestamp': ServerValue.timestamp,
      });
      await _groupsRef.child(cleanId).update({
        'lastMessage': bodyText,
        'lastSenderUid': currentUid,
        'updatedAt': ServerValue.timestamp,
      });
      final remoteId = msgRef.key ?? localMsgId;
      await _local.markGroupMessageSynced(cleanId, localMsgId, remoteId);
      return remoteId;
    } catch (_) {
      if (!fromSyncQueue) {
        await _local.enqueuePendingOp({
          'type': 'send_group_message',
          'payload': {
            'groupId': cleanId,
            'localMsgId': localMsgId,
            'text': bodyText,
            'senderName': resolvedName,
            'senderPin': resolvedPin,
            'isPing': isPing,
            'audioBase64': audioBase64 ?? '',
            'audioDurationSec': audioDurationSec ?? 0,
            'mediaType': mediaType ?? '',
            'mediaBase64': mediaBase64 ?? '',
            'mediaName': mediaName ?? '',
          },
        });
      }
      return localMsgId;
    }
  }

  Future<void> deleteContact(String uid) async {
    final cleanUid = uid.trim();
    if (currentUid.isEmpty || cleanUid.isEmpty) return;
    await _local.removeContact(cleanUid);
    await hideChatPeers([cleanUid]);
    try {
      await _contactsRef.child(cleanUid).remove();
    } catch (_) {}
  }

  Stream<List<Map<String, dynamic>>> streamStatuses() => _statusesRef.onValue.map((event) {
        if (!event.snapshot.exists || event.snapshot.value is! Map) {
          return const <Map<String, dynamic>>[];
        }
        final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        final list = <Map<String, dynamic>>[];
        for (final e in raw.entries) {
          if (e.value is! Map) continue;
          final item = Map<String, dynamic>.from(e.value as Map);
          item['id'] = e.key.toString();
          list.add(item);
        }
        list.sort((a, b) {
          final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
          final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
          return tb.compareTo(ta);
        });
        return list;
      });

  Future<void> createStatus(Map<String, dynamic> payload) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
    final me = await _getCurrentUserProfile();
    await _statusesRef.push().set({
      'uid': currentUid,
      'authorUid': currentUid,
      'authorName': (payload['authorName'] ?? me?['name'] ?? 'Pengguna tau').toString(),
      'authorPin': _normalizePin((payload['authorPin'] ?? me?['pin'] ?? '').toString()),
      'content': (payload['content'] ?? payload['text'] ?? '').toString(),
      'text': (payload['text'] ?? payload['content'] ?? '').toString(),
      'mood': (payload['mood'] ?? 'Online').toString(),
      'mediaType': (payload['mediaType'] ?? '').toString(),
      'mediaBase64': (payload['mediaBase64'] ?? '').toString(),
      'likes': <String, dynamic>{},
      'comments': <String, dynamic>{},
      'timestamp': ServerValue.timestamp,
    });
  }

  Future<void> deleteStatus(String statusId) async {
    if (statusId.trim().isNotEmpty) {
      await _statusesRef.child(statusId.trim()).remove();
    }
  }

  Future<void> addStatusComment(String statusId, Map<String, dynamic> comment) async {
    if (currentUid.isEmpty || statusId.trim().isEmpty) return;
    final me = await _getCurrentUserProfile();
    await _statusesRef.child(statusId.trim()).child('comments').push().set({
      'uid': currentUid,
      'authorUid': currentUid,
      'authorName': (comment['authorName'] ?? me?['name'] ?? 'Pengguna tau').toString(),
      'authorPin': _normalizePin((comment['authorPin'] ?? me?['pin'] ?? '').toString()),
      'text': (comment['text'] ?? '').toString(),
      'timestamp': ServerValue.timestamp,
    });
  }

  Future<void> toggleStatusLike(String statusId, String userKey) async {
    final cleanId = statusId.trim();
    final cleanKey = userKey.trim().isEmpty ? currentUid : userKey.trim();
    if (cleanId.isEmpty || cleanKey.isEmpty) return;
    final ref = _statusesRef.child(cleanId).child('likes').child(cleanKey);
    final snap = await ref.get();
    if (snap.exists && snap.value == true) {
      await ref.remove();
    } else {
      await ref.set(true);
    }
  }

  Future<void> deleteMessages(String peerUid, Iterable<String> messageIds) async =>
      deleteMessagesForMeOnly(peerUid, messageIds);

  Future<void> deleteChat(String peerUid) async => hideChatPeers([peerUid]);

  Future<void> markMessageRead(String peerUid, String messageId) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty || messageId.trim().isEmpty) return;
    final chatId = buildChatId(currentUid, peerUid.trim());
    try {
      await _chatsRef.child(chatId).child('messages').child(messageId.trim()).update({
        'status': 'R',
        'readAt': ServerValue.timestamp,
      });
      await _chatsRef.child(chatId).child('meta').update({'lastStatus': 'R'});
    } catch (_) {}
  }

  Stream<Map<String, dynamic>?> streamGroupById(String groupId) {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return Stream.value(null);
    return Stream<Map<String, dynamic>?>.multi((controller) async {
      final cached = await _local.getGroupById(cleanId);
      if (cached != null && !controller.isClosed) controller.add(cached);

      final localSub = _local.changes.listen((_) async {
        final latest = await _local.getGroupById(cleanId);
        if (latest != null && !controller.isClosed) controller.add(latest);
      });

      final sub = _groupsRef.child(cleanId).onValue.listen((event) async {
        if (!event.snapshot.exists || event.snapshot.value is! Map) {
          final fallback = await _local.getGroupById(cleanId);
          if (!controller.isClosed) controller.add(fallback);
          return;
        }
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        data['id'] = cleanId;
        await _local.upsertGroup(data);
        if (!controller.isClosed) controller.add(data);
      });

      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Future<void> updateGroupInfo({
    required String groupId,
    String? name,
    String? description,
    String? photoBase64,
    bool fromSyncQueue = false,
  }) async {
    final cleanId = groupId.trim();
    if (currentUid.isEmpty || cleanId.isEmpty) return;

    final localPatch = <String, dynamic>{
      'id': cleanId,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    if (name != null && name.trim().isNotEmpty) localPatch['name'] = name.trim();
    if (description != null) localPatch['description'] = description.trim();
    if (photoBase64 != null) localPatch['photoBase64'] = photoBase64;
    await _local.upsertGroup(localPatch);

    final updates = <String, dynamic>{'updatedAt': ServerValue.timestamp};
    if (name != null && name.trim().isNotEmpty) updates['name'] = name.trim();
    if (description != null) updates['description'] = description.trim();
    if (photoBase64 != null) updates['photoBase64'] = photoBase64;

    try {
      await _groupsRef.child(cleanId).update(updates);
    } catch (_) {
      if (!fromSyncQueue) {
        await _local.enqueuePendingOp({
          'type': 'update_group_info',
          'payload': {
            'groupId': cleanId,
            if (name != null) 'name': name.trim(),
            if (description != null) 'description': description.trim(),
            if (photoBase64 != null) 'photoBase64': photoBase64,
          },
        });
      }
    }
  }

  Future<void> addGroupMemberByPin({required String groupId, required String pin}) async {
    final cleanId = groupId.trim();
    if (currentUid.isEmpty || cleanId.isEmpty) throw Exception('Sesi atau ID grup tidak valid.');
    final user = await findUserByPin(pin);
    if (user == null) throw Exception('Pengguna dengan PIN $pin tidak ditemukan.');
    final targetUid = (user['uid'] ?? '').toString().trim();
    if (targetUid.isEmpty) throw Exception('UID pengguna tidak valid.');
    await _groupsRef.child(cleanId).child('members').child(targetUid).set(true);
    await _groupsRef.child(cleanId).update({'updatedAt': ServerValue.timestamp});
  }

  Future<void> addGroupMemberByUid({required String groupId, required String memberUid}) async {
    final cleanId = groupId.trim();
    final cleanUid = memberUid.trim();
    if (currentUid.isEmpty || cleanId.isEmpty || cleanUid.isEmpty) {
      throw Exception('Sesi atau data anggota tidak valid.');
    }
    await _groupsRef.child(cleanId).child('members').child(cleanUid).set(true);
    await _groupsRef.child(cleanId).update({'updatedAt': ServerValue.timestamp});
  }

  Future<void> removeGroupMember({required String groupId, required String memberUid}) async {
    final cleanId = groupId.trim();
    final cleanUid = memberUid.trim();
    if (currentUid.isEmpty || cleanId.isEmpty || cleanUid.isEmpty) {
      throw Exception('Sesi atau data anggota tidak valid.');
    }
    await _groupsRef.child(cleanId).child('members').child(cleanUid).remove();
    try {
      await _groupsRef.child(cleanId).child('admins').child(cleanUid).remove();
    } catch (_) {}
    await _groupsRef.child(cleanId).update({'updatedAt': ServerValue.timestamp});
  }

  Future<void> setGroupMemberAdmin({
    required String groupId,
    required String memberUid,
    required bool isAdmin,
  }) async {
    final cleanId = groupId.trim();
    final cleanUid = memberUid.trim();
    if (currentUid.isEmpty || cleanId.isEmpty || cleanUid.isEmpty) {
      throw Exception('Sesi atau data anggota tidak valid.');
    }
    final adminRef = _groupsRef.child(cleanId).child('admins').child(cleanUid);
    if (isAdmin) {
      await adminRef.set(true);
    } else {
      await adminRef.remove();
    }
    await _groupsRef.child(cleanId).update({'updatedAt': ServerValue.timestamp});
  }

  Future<Map<String, dynamic>?> getUserByUid(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return null;
    final local = await _local.findContact(uid: cleanUid);
    try {
      final snap = await _usersRef.child(cleanUid).get();
      if (snap.exists && snap.value is Map) {
        final data = Map<String, dynamic>.from(snap.value as Map);
        data['uid'] = cleanUid;
        await _local.upsertContacts([data]);
        return data;
      }
    } catch (_) {}
    return local;
  }
}
=======
  Future<void> editMessage({
    required String peerUid,
    required String messageId,
    required String newText,
  }) async {
    if (currentUid.isEmpty) throw Exception('Sesi login tidak aktif.');
>>>>>>> cd88bd5105b4265b8eaf34d05b5f95a7fc5d77f2
