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
    if (currentUid.isEmpty) {
      throw Exception('Anda belum login ke akun tau.');
    }
    final cleanPin = _normalizePin(pin);
    final target = await findUserByPin(cleanPin);
    if (target == null) {
      throw Exception('PIN $cleanPin tidak ditemukan di server.');
    }
    final targetUid = target['uid'].toString();
    if (targetUid.isEmpty) {
      throw Exception('Data UID target tidak valid.');
    }
    if (targetUid == currentUid) {
      throw Exception('Tidak dapat menambahkan PIN sendiri.');
    }

    await unhideChatPeer(targetUid);

    final existingSnap = await _contactsRef.child(targetUid).get();
    if (existingSnap.exists && existingSnap.value is Map) {
      final existing = Map<dynamic, dynamic>.from(existingSnap.value as Map);
      final currentStatus = (existing['friendStatus'] ?? existing['status'] ?? 'accepted')
          .toString()
          .toLowerCase();
      if (currentStatus == 'pending') {
        return 'pending';
      }
      return 'accepted';
    }

    final me = await _getCurrentUserProfile();
    final myName = (me?['name'] ?? _auth.currentUser?.displayName ?? _auth.currentUser?.email ?? 'Pengguna tau')
        .toString()
        .trim();
    final myPin = _normalizePin((me?['pin'] ?? '').toString());
    final myStatusMsg = (me?['statusMessage'] ?? 'Tersedia di tau').toString();
    final myPhoto = (me?['photoBase64'] ?? '').toString();

    final targetName = (target['name'] ?? 'Pengguna tau').toString();
    final targetPin = _normalizePin((target['pin'] ?? cleanPin).toString());
    final targetStatusMsg = (target['statusMessage'] ?? 'Tersedia di tau').toString();
    final targetPhoto = (target['photoBase64'] ?? '').toString();

    if (myPin.isNotEmpty) {
      await syncPinIndex(myPin, currentUid);
    }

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
      'contacts/$currentUid/$targetUid': {
        ...contactPayload,
        'addedAt': ServerValue.timestamp,
      },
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
      list.sort((a, b) {
        final ta = (a['requestedAt'] is int) ? a['requestedAt'] as int : 0;
        final tb = (b['requestedAt'] is int) ? b['requestedAt'] as int : 0;
        return tb.compareTo(ta);
      });
      return list;
    });
  }

  Future<void> skipContactRequest(String requesterUid) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanReqUid = requesterUid.trim();
    if (cleanReqUid.isEmpty) {
      throw Exception('UID pengirim permintaan tidak valid.');
    }

    try {
      final reqSnap = await _contactRequestsRef.child(currentUid).child(cleanReqUid).get();
      Map<dynamic, dynamic> reqData = {};
      if (reqSnap.exists && reqSnap.value is Map) {
        reqData = Map<dynamic, dynamic>.from(reqSnap.value as Map);
      }

      final reqPin = _normalizePin((reqData['requesterPin'] ?? '').toString());
      final reqName = (reqData['requesterName'] ?? 'Pengguna tau').toString();
      final reqStatusMsg = (reqData['requesterStatusMessage'] ?? 'Tersedia di tau').toString();
      final reqPhoto = (reqData['requesterPhotoBase64'] ?? '').toString();

      await _local.upsertContacts([
        {
          'uid': cleanReqUid,
          'pin': reqPin,
          'name': reqName,
          'statusMessage': reqStatusMsg,
          'photoBase64': reqPhoto,
          'friendStatus': 'pending',
          'status': 'pending',
          'isPending': true,
          'isSkipped': true,
        },
      ]);

      await _db.ref().update({
        'contact_requests/$currentUid/$cleanReqUid': null,
        'contacts/$currentUid/$cleanReqUid': {
          'uid': cleanReqUid,
          'pin': reqPin,
          'name': reqName,
          'statusMessage': reqStatusMsg,
          'photoBase64': reqPhoto,
          'friendStatus': 'pending',
          'status': 'pending',
          'isPending': true,
          'isSkipped': true,
          'skippedAt': ServerValue.timestamp,
          'addedAt': ServerValue.timestamp,
        },
      });
    } catch (e) {
      throw Exception(_formatConnectionError(e, 'Gagal melewatkan permintaan'));
    }
  }

  Future<void> respondContactRequest({
    required String requesterUid,
    required bool accept,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanReqUid = requesterUid.trim();
    if (cleanReqUid.isEmpty) {
      throw Exception('UID pengirim permintaan tidak valid.');
    }

    final reqSnap = await _contactRequestsRef.child(currentUid).child(cleanReqUid).get();
    Map<dynamic, dynamic> reqData = {};
    if (reqSnap.exists && reqSnap.value is Map) {
      reqData = Map<dynamic, dynamic>.from(reqSnap.value as Map);
    }

    if (!accept) {
      await _local.removeContact(cleanReqUid);
      await _db.ref().update({
        'contact_requests/$currentUid/$cleanReqUid': null,
        'contacts/$cleanReqUid/$currentUid': null,
      });
      return;
    }

    final me = await _getCurrentUserProfile();
    final myPin = _normalizePin((me?['pin'] ?? reqData['targetPin'] ?? '').toString());
    final myName = (me?['name'] ?? reqData['targetName'] ?? _auth.currentUser?.email ?? 'Pengguna tau').toString();
    final myStatusMsg = (me?['statusMessage'] ?? reqData['targetStatusMessage'] ?? 'Tersedia di tau').toString();
    final myPhoto = (me?['photoBase64'] ?? reqData['targetPhotoBase64'] ?? '').toString();

    final reqPin = _normalizePin((reqData['requesterPin'] ?? '').toString());
    final reqName = (reqData['requesterName'] ?? 'Pengguna tau').toString();
    final reqStatusMsg = (reqData['requesterStatusMessage'] ?? 'Tersedia di tau').toString();
    final reqPhoto = (reqData['requesterPhotoBase64'] ?? '').toString();

    await _local.upsertContacts([
      {
        'uid': cleanReqUid,
        'pin': reqPin,
        'name': reqName,
        'statusMessage': reqStatusMsg,
        'photoBase64': reqPhoto,
        'friendStatus': 'accepted',
        'status': 'accepted',
        'isPending': false,
      },
    ]);

    await _db.ref().update({
      'contacts/$currentUid/$cleanReqUid': {
        'uid': cleanReqUid,
        'pin': reqPin,
        'name': reqName,
        'statusMessage': reqStatusMsg,
        'photoBase64': reqPhoto,
        'friendStatus': 'accepted',
        'status': 'accepted',
        'isPending': false,
        'addedAt': ServerValue.timestamp,
      },
      'contact_requests/$currentUid/$cleanReqUid': null,
    });

    try {
      await _db.ref('contacts/$cleanReqUid/$currentUid').set({
        'uid': currentUid,
        'pin': myPin,
        'name': myName,
        'statusMessage': myStatusMsg,
        'photoBase64': myPhoto,
        'friendStatus': 'accepted',
        'status': 'accepted',
        'isPending': false,
        'addedAt': ServerValue.timestamp,
      });
    } catch (_) {}
  }

  Future<void> updateProfilePhoto(String photoBase64) async {
    if (currentUid.isEmpty) return;
    await _local.upsertContacts([
      {'uid': currentUid, 'photoBase64': photoBase64},
    ]);
    await _usersRef.child(currentUid).update({
      'photoBase64': photoBase64,
    });
  }

  Stream<List<Map<String, dynamic>>> streamContacts() {
    if (currentUid.isEmpty) return const Stream.empty();
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _local.getContacts();
      if (cached.isNotEmpty && !controller.isClosed) {
        controller.add(cached);
      }

      final sub = _contactsRef.onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            final fallback = await _local.getContacts();
            if (!controller.isClosed) controller.add(fallback);
            return;
          }
          final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          final list = raw.entries.where((e) => e.value is Map).map<Map<String, dynamic>>((e) {
            final item = Map<String, dynamic>.from(e.value as Map);
            item['uid'] = e.key.toString();
            final rawFriendStatus = (item['friendStatus'] ?? item['status'] ?? 'accepted')
                .toString()
                .trim()
                .toLowerCase();
            final isPending = rawFriendStatus == 'pending' || item['isPending'] == true;
            item['friendStatus'] = isPending ? 'pending' : 'accepted';
            item['isPending'] = isPending;
            return item;
          }).toList();
          await _local.upsertContacts(list);
          final resolved = await _local.getContacts();
          if (!controller.isClosed) controller.add(resolved);
        },
        onError: (err) async {
          final fallback = await _local.getContacts();
          if (fallback.isNotEmpty && !controller.isClosed) {
            controller.add(fallback);
          } else if (!controller.isClosed) {
            controller.addError(err);
          }
        },
      );

      controller.onCancel = () => sub.cancel();
    });
  }

  Stream<List<Map<String, dynamic>>> streamChatList() {
    if (currentUid.isEmpty) return const Stream.empty();
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      Set<String> hiddenPeers = await getHiddenChatPeers();
      List<Map<String, dynamic>> latestContacts = const <Map<String, dynamic>>[];

      Future<void> emitFiltered() async {
        if (controller.isClosed) return;
        hiddenPeers = await getHiddenChatPeers();
        final resolved = await _local.getChatsResolved();
        final source = latestContacts.isNotEmpty ? latestContacts : resolved;
        final filtered = source.where((c) {
          final uid = (c['uid'] ?? '').toString().trim();
          return uid.isNotEmpty && !hiddenPeers.contains(uid);
        }).toList();
        controller.add(filtered);
      }

      await emitFiltered();

      final localSub = _local.changes.listen((_) => emitFiltered());

      final sub = _contactsRef.onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null || event.snapshot.value is! Map) {
            latestContacts = const <Map<String, dynamic>>[];
            await emitFiltered();
            return;
          }
          final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          latestContacts = raw.entries.where((e) => e.value is Map).map<Map<String, dynamic>>((e) {
            final item = Map<String, dynamic>.from(e.value as Map);
            item['uid'] = e.key.toString();
            final rawFriendStatus = (item['friendStatus'] ?? item['status'] ?? 'accepted')
                .toString()
                .trim()
                .toLowerCase();
            final isPending = rawFriendStatus == 'pending' || item['isPending'] == true;
            item['friendStatus'] = isPending ? 'pending' : 'accepted';
            item['isPending'] = isPending;
            return item;
          }).toList();
          await _local.upsertContacts(latestContacts);
          await _local.saveChats(latestContacts);
          await emitFiltered();
        },
        onError: (_) => emitFiltered(),
      );

      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Stream<Map<String, dynamic>?> streamChatSummary(String peerUid) {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) {
      return Stream.value(null);
    }
    final chatId = buildChatId(currentUid, peerUid.trim());
    return _chatsRef.child(chatId).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null || event.snapshot.value is! Map) {
        return null;
      }
      final root = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final metaMap = root['meta'] is Map
          ? Map<dynamic, dynamic>.from(root['meta'] as Map)
          : <dynamic, dynamic>{};

      String lastMessage = (metaMap['lastMessage'] ?? '').toString();
      String lastSenderUid = (metaMap['lastSenderUid'] ?? '').toString();
      String readStatus = (metaMap['lastStatus'] ?? '').toString();
      int updatedAt = (metaMap['updatedAt'] is int) ? metaMap['updatedAt'] as int : 0;

      if (root['messages'] is Map) {
        final msgsRaw = Map<dynamic, dynamic>.from(root['messages'] as Map);
        Map<String, dynamic>? latestMsg;
        int latestTs = -1;
        for (final entry in msgsRaw.entries) {
          if (entry.value is! Map) continue;
          final msg = Map<String, dynamic>.from(entry.value as Map);
          final ts = (msg['timestamp'] is int) ? msg['timestamp'] as int : 0;
          if (ts >= latestTs) {
            latestTs = ts;
            latestMsg = msg;
          }
        }
        if (latestMsg != null) {
          final msgText = (latestMsg['text'] ?? '').toString();
          if (msgText.isNotEmpty) lastMessage = msgText;
          lastSenderUid = (latestMsg['senderUid'] ?? lastSenderUid).toString();
          readStatus = (latestMsg['status'] ?? (readStatus.isEmpty ? 'D' : readStatus)).toString();
          if (latestTs > 0) updatedAt = latestTs;
        }
      }

      if (lastMessage.isEmpty && lastSenderUid.isEmpty && readStatus.isEmpty) {
        return null;
      }

      return {
        'lastMessage': lastMessage,
        'lastSenderUid': lastSenderUid,
        'isSentByMe': lastSenderUid == currentUid,
        'status': readStatus.isEmpty ? 'D' : readStatus,
        'isRead': readStatus.toUpperCase() == 'R',
        'updatedAt': updatedAt,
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
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    if (peerUid.trim().isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    await unhideChatPeer(peerUid);
    final chatId = buildChatId(currentUid, peerUid.trim());
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final isVoice = audioBase64 != null && audioBase64.isNotEmpty;
    final resolvedType = isVoice
        ? 'voice'
        : (isPing
            ? 'ping'
            : ((mediaType != null && mediaType.trim().isNotEmpty) ? mediaType.trim() : 'text'));
    final bodyText = isPing
        ? 'PING!!!'
        : (isVoice ? 'Pesan suara (${audioDurationSec ?? 1}s)' : text.trim());

    final payload = <String, dynamic>{
      'senderUid': currentUid,
      'receiverUid': peerUid,
      'type': resolvedType,
      'text': bodyText,
      'audioBase64': audioBase64 ?? '',
      'audioDurationSec': audioDurationSec ?? 0,
      'mediaBase64': mediaBase64 ?? '',
      'mediaName': mediaName ?? '',
      'isPing': isPing,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    };

    try {
      await msgRef.set(payload);
      await _chatsRef.child(chatId).child('meta').set({
        'lastMessage': bodyText,
        'lastSenderUid': currentUid,
        'lastStatus': 'D',
        'updatedAt': ServerValue.timestamp,
      });
    } catch (_) {
      await _local.enqueuePendingOp({
        'type': 'send_message',
        'payload': {
          'peerUid': peerUid,
          'text': text,
          'isPing': isPing,
          'audioBase64': audioBase64,
          'audioDurationSec': audioDurationSec,
          'mediaType': mediaType,
          'mediaBase64': mediaBase64,
          'mediaName': mediaName,
        },
      });
    }
  }

  String _messagesPrefKey(String chatId) => 'tau_local_messages_v1_$chatId';

  Future<List<Map<String, dynamic>>> _readCachedMessages(String chatId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_messagesPrefKey(chatId));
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

  Future<void> _writeCachedMessages(String chatId, List<Map<String, dynamic>> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final trimmed = list.length > 200 ? list.sublist(list.length - 200) : list;
      await prefs.setString(_messagesPrefKey(chatId), jsonEncode(trimmed));
    } catch (_) {}
  }

  Stream<List<Map<String, dynamic>>> streamMessages(String peerUid) {
    final cleanPeer = peerUid.trim();
    if (currentUid.isEmpty || cleanPeer.isEmpty) return const Stream.empty();
    final chatId = buildChatId(currentUid, cleanPeer);

    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _readCachedMessages(chatId);
      if (cached.isNotEmpty && !controller.isClosed) {
        controller.add(cached);
      }

      final sub = _chatsRef.child(chatId).child('messages').onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            final fallback = await _readCachedMessages(chatId);
            if (!controller.isClosed) controller.add(fallback);
            return;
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
            return ta.compareTo(tb);
          });
          await _writeCachedMessages(chatId, list);
          if (!controller.isClosed) controller.add(list);
        },
        onError: (err) async {
          final fallback = await _readCachedMessages(chatId);
          if (fallback.isNotEmpty && !controller.isClosed) {
            controller.add(fallback);
          } else if (!controller.isClosed) {
            controller.addError(err);
          }
        },
      );

      controller.onCancel = () => sub.cancel();
    });
  }

  Future<void> deleteMessages(String peerUid, Iterable<String> messageIds) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    if (peerUid.trim().isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final cleanIds = messageIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (cleanIds.isEmpty) return;

    final chatId = buildChatId(currentUid, peerUid.trim());
    final updates = <String, dynamic>{};
    for (final msgId in cleanIds) {
      updates['chats/$chatId/messages/$msgId'] = null;
    }
    await _db.ref().update(updates);
  }

  Future<void> markMessageRead(String peerUid, String messageId) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    if (peerUid.trim().isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final chatId = buildChatId(currentUid, peerUid.trim());
    await _chatsRef.child(chatId).child('messages').child(messageId).update({
      'status': 'R',
    });
    await _chatsRef.child(chatId).child('meta').update({
      'lastStatus': 'R',
    });
  }

  Future<String> startCall({
    required String peerUid,
    required String peerName,
    required String callType,
  }) async {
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
    await _callsRef.child(callId).update({
      'status': status,
      'updatedAt': ServerValue.timestamp,
    });
  }

  DatabaseReference callRef(String callId) => _callsRef.child(callId);

  Future<void> createGroup({
    required String name,
    required String description,
    List<String> memberUids = const [],
  }) async {
    if (currentUid.isEmpty) return;
    final me = await _getCurrentUserProfile();
    final myPin = _normalizePin((me?['pin'] ?? '').toString());
    final groupRef = _groupsRef.push();
    final membersMap = <String, bool>{currentUid: true};
    for (final uid in memberUids) {
      if (uid.trim().isNotEmpty) membersMap[uid.trim()] = true;
    }
    final adminPinsMap = <String, bool>{};
    if (myPin.isNotEmpty) {
      adminPinsMap[myPin] = true;
    }
    await groupRef.set({
      'name': name.trim(),
      'description': description.trim().isEmpty ? 'Grup diskusi tau' : description.trim(),
      'ownerUid': currentUid,
      'admins': {currentUid: true},
      'adminPins': adminPinsMap,
      'members': membersMap,
      'photoBase64': '',
      'lastMessage': 'Grup dibuat',
      'updatedAt': ServerValue.timestamp,
    });
  }

  bool isGroupAdminMap(Map<dynamic, dynamic>? groupData, String uid) {
    if (groupData == null || uid.trim().isEmpty) return false;
    final cleanUid = uid.trim();
    if ((groupData['ownerUid'] ?? '').toString().trim() == cleanUid) {
      return true;
    }
    final admins = groupData['admins'];
    if (admins is Map && admins[cleanUid] == true) {
      return true;
    }
    return false;
  }

  bool isGroupMemberMap(Map<dynamic, dynamic>? groupData, String uid) {
    if (groupData == null || uid.trim().isEmpty) return false;
    final cleanUid = uid.trim();
    if (isGroupAdminMap(groupData, cleanUid)) return true;
    final members = groupData['members'];
    if (members is Map && members[cleanUid] == true) {
      return true;
    }
    return false;
  }

  Stream<List<Map<String, dynamic>>> streamGroups() {
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _local.getGroupsResolved();
      if (cached.isNotEmpty && !controller.isClosed) {
        controller.add(cached);
      }

      final localSub = _local.changes.listen((_) async {
        if (!controller.isClosed) {
          controller.add(await _local.getGroupsResolved());
        }
      });

      final sub = _groupsRef.onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            if (!controller.isClosed) controller.add(await _local.getGroupsResolved());
            return;
          }
          final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          final list = <Map<String, dynamic>>[];
          for (final e in raw.entries) {
            if (e.value is! Map) continue;
            final item = Map<String, dynamic>.from(e.value as Map);
            item['id'] = e.key.toString();
            list.add(item);
          }
          await _local.saveGroups(list);
          if (!controller.isClosed) controller.add(await _local.getGroupsResolved());
        },
        onError: (_) async {
          if (!controller.isClosed) controller.add(await _local.getGroupsResolved());
        },
      );

      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Future<void> updateGroupName(String groupId, String newName) async {
    final cleanId = groupId.trim();
    final cleanName = newName.trim();
    if (cleanId.isEmpty || cleanName.isEmpty) return;
    await _groupsRef.child(cleanId).update({
      'name': cleanName,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> updateGroupPhoto(String groupId, String photoBase64) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return;
    await _groupsRef.child(cleanId).update({
      'photoBase64': photoBase64,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> addGroupMember(String groupId, String pinOrUid) async {
    final cleanId = groupId.trim();
    final rawVal = pinOrUid.trim();
    if (cleanId.isEmpty || rawVal.isEmpty) return;

    final cleanPin = _normalizePin(rawVal);
    final user = await findUserByPin(cleanPin);
    final targetUid = (user?['uid'] ?? rawVal).toString().trim();
    if (targetUid.isEmpty) return;

    final updates = <String, dynamic>{
      'groups/$cleanId/members/$targetUid': true,
      'groups/$cleanId/updatedAt': ServerValue.timestamp,
    };
    if (cleanPin.isNotEmpty) {
      updates['groups/$cleanId/memberPins/$cleanPin'] = targetUid;
    }
    await _db.ref().update(updates);
  }

  Future<void> removeGroupMember(String groupId, String pinOrUid) async {
    final cleanId = groupId.trim();
    final rawVal = pinOrUid.trim();
    if (cleanId.isEmpty || rawVal.isEmpty) return;

    final cleanPin = _normalizePin(rawVal);
    final user = await findUserByPin(cleanPin);
    final targetUid = (user?['uid'] ?? '').toString().trim();

    final updates = <String, dynamic>{
      'groups/$cleanId/updatedAt': ServerValue.timestamp,
    };
    if (targetUid.isNotEmpty) {
      updates['groups/$cleanId/members/$targetUid'] = null;
      updates['groups/$cleanId/admins/$targetUid'] = null;
    } else {
      updates['groups/$cleanId/members/$rawVal'] = null;
      updates['groups/$cleanId/admins/$rawVal'] = null;
    }
    if (cleanPin.isNotEmpty) {
      updates['groups/$cleanId/memberPins/$cleanPin'] = null;
      updates['groups/$cleanId/adminPins/$cleanPin'] = null;
    }
    await _db.ref().update(updates);
  }

  Future<void> promoteGroupAdmin(String groupId, String pinOrUid) async {
    final cleanId = groupId.trim();
    final rawVal = pinOrUid.trim();
    if (cleanId.isEmpty || rawVal.isEmpty) return;

    final cleanPin = _normalizePin(rawVal);
    final user = await findUserByPin(cleanPin);
    final targetUid = (user?['uid'] ?? '').toString().trim();

    final updates = <String, dynamic>{
      'groups/$cleanId/updatedAt': ServerValue.timestamp,
    };
    if (targetUid.isNotEmpty) {
      updates['groups/$cleanId/members/$targetUid'] = true;
      updates['groups/$cleanId/admins/$targetUid'] = true;
    } else if (rawVal.isNotEmpty) {
      updates['groups/$cleanId/admins/$rawVal'] = true;
    }
    if (cleanPin.isNotEmpty) {
      updates['groups/$cleanId/adminPins/$cleanPin'] = true;
    }
    await _db.ref().update(updates);
  }

  Future<void> deleteGroup(String groupId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return;
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }

    final snap = await _groupsRef.child(cleanId).get();
    if (snap.exists && snap.value is Map) {
      final groupMap = Map<dynamic, dynamic>.from(snap.value as Map);
      final me = await _getCurrentUserProfile();
      final myPin = _normalizePin((me?['pin'] ?? '').toString());
      final isAdminByUid = isGroupAdminMap(groupMap, currentUid);
      final adminPinsMap = groupMap['adminPins'];
      final isAdminByPin = myPin.isNotEmpty &&
          adminPinsMap is Map &&
          (adminPinsMap[myPin] == true ||
              adminPinsMap.keys.any((k) => _normalizePin(k.toString()) == myPin && adminPinsMap[k] == true));

      if (!isAdminByUid && !isAdminByPin) {
        throw Exception('Hanya admin group yang dapat menghapus group.');
      }
    }

    await _db.ref().update({
      'groups/$cleanId': null,
      'group_messages/$cleanId': null,
    });
  }

  Future<void> sendGroupMessage({
    required String groupId,
    required String senderName,
    required String text,
    bool isPing = false,
    String? mediaType,
    String? mediaBase64,
  }) async {
    if (currentUid.isEmpty) return;
    final body = isPing ? 'PING!!!' : text.trim();
    final resolvedType = isPing
        ? 'ping'
        : ((mediaType != null && mediaType.trim().isNotEmpty) ? mediaType.trim() : 'text');
    final msgRef = _groupMessagesRef.child(groupId).push();
    await msgRef.set({
      'senderUid': currentUid,
      'senderName': senderName,
      'type': resolvedType,
      'text': body,
      'mediaBase64': mediaBase64 ?? '',
      'isPing': isPing,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    });
    await _groupsRef.child(groupId).update({
      'lastMessage': '$senderName: $body',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Stream<List<Map<String, dynamic>>> streamGroupMessages(String groupId) {
    return _groupMessagesRef.child(groupId).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return <Map<String, dynamic>>[];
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
        return ta.compareTo(tb);
      });
      return list;
    });
  }

  Future<void> postStatus({
    required String authorName,
    required String authorPin,
    required String content,
    String mood = 'Online',
  }) async {
    if (currentUid.isEmpty) return;
    final stRef = _statusesRef.push();
    await stRef.set({
      'uid': currentUid,
      'authorName': authorName,
      'authorPin': authorPin,
      'content': content.trim(),
      'text': content.trim(),
      'mood': mood,
      'mediaType': 'none',
      'mediaBase64': '',
      'mediaName': '',
      'timestamp': ServerValue.timestamp,
    });
    await _usersRef.child(currentUid).update({
      'statusMessage': content.trim(),
    });
  }

  Future<void> createStatus(Map<String, dynamic> statusData) async {
    if (currentUid.isEmpty) return;
    final text = (statusData['text'] ?? statusData['content'] ?? '').toString().trim();
    final authorName = (statusData['authorName'] ?? _auth.currentUser?.displayName ?? 'Pengguna tau').toString();
    final authorPin = _normalizePin((statusData['authorPin'] ?? '').toString());
    final mediaType = (statusData['mediaType'] ?? 'none').toString();
    final mediaBase64 = (statusData['mediaBase64'] ?? '').toString();
    final mediaName = (statusData['mediaName'] ?? '').toString();
    final authorPhotoBase64 = (statusData['authorPhotoBase64'] ?? '').toString();

    final rawId = (statusData['id'] ?? '').toString().trim();
    final stRef = rawId.isNotEmpty ? _statusesRef.child(rawId) : _statusesRef.push();

    final payload = <String, dynamic>{
      'id': stRef.key,
      'uid': currentUid,
      'authorUid': currentUid,
      'authorName': authorName,
      'authorPin': authorPin,
      'authorPhotoBase64': authorPhotoBase64,
      'text': text,
      'content': text,
      'mediaType': mediaType,
      'mediaBase64': mediaBase64,
      'mediaName': mediaName,
      'mood': (statusData['mood'] ?? 'Online').toString(),
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    try {
      await stRef.set({
        ...payload,
        'timestamp': ServerValue.timestamp,
      });
      if (text.isNotEmpty) {
        await _usersRef.child(currentUid).update({
          'statusMessage': text,
        });
      }
    } catch (_) {
      await _local.saveStatuses([payload]);
      await _local.enqueuePendingOp({
        'type': 'create_status',
        'payload': payload,
      });
    }
  }

  Future<void> updateStatus(String statusId, Map<String, dynamic> updates) async {
    final cleanId = statusId.trim();
    if (cleanId.isEmpty) {
      throw Exception('ID status tidak valid.');
    }
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }

    final snap = await _statusesRef.child(cleanId).get();
    if (snap.exists && snap.value is Map) {
      final map = Map<dynamic, dynamic>.from(snap.value as Map);
      final ownerUid = (map['uid'] ?? map['authorUid'] ?? '').toString().trim();
      if (ownerUid.isNotEmpty && ownerUid != currentUid) {
        throw Exception('Anda hanya dapat mengedit status milik sendiri.');
      }
    }

    final text = (updates['text'] ?? updates['content'] ?? '').toString().trim();
    final mood = (updates['mood'] ?? '').toString().trim();
    final payload = <String, dynamic>{
      'text': text,
      'content': text,
      'updatedAt': ServerValue.timestamp,
    };
    if (mood.isNotEmpty) {
      payload['mood'] = mood;
    }

    await _statusesRef.child(cleanId).update(payload);
  }

  Future<void> toggleStatusLike(String statusId, String pinOrUid) async {
    final cleanId = statusId.trim();
    final cleanKey = _normalizePin(pinOrUid).isNotEmpty ? _normalizePin(pinOrUid) : pinOrUid.trim();
    if (cleanId.isEmpty || cleanKey.isEmpty) return;

    final likeRef = _statusesRef.child(cleanId).child('likes').child(cleanKey);
    final snap = await likeRef.get();
    if (snap.exists && snap.value == true) {
      await likeRef.remove();
    } else {
      await likeRef.set(true);
    }
  }

  Future<void> addStatusComment(String statusId, Map<String, dynamic> commentData) async {
    final cleanId = statusId.trim();
    if (cleanId.isEmpty) return;
    final commentRef = _statusesRef.child(cleanId).child('comments').push();
    await commentRef.set({
      'uid': currentUid,
      'authorName': (commentData['authorName'] ?? 'Pengguna tau').toString(),
      'authorPin': _normalizePin((commentData['authorPin'] ?? '').toString()),
      'text': (commentData['text'] ?? '').toString().trim(),
      'timeLabel': (commentData['timeLabel'] ?? '').toString(),
      'timestamp': ServerValue.timestamp,
    });
  }

  Future<void> deleteStatusComment(
    String statusId,
    int commentIndex, [
    Map<String, dynamic>? comment,
  ]) async {
    final cleanId = statusId.trim();
    if (cleanId.isEmpty) {
      throw Exception('ID status tidak valid.');
    }
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }

    final commentId = (comment?['id'] ?? '').toString().trim();
    if (commentId.isNotEmpty) {
      await _statusesRef.child(cleanId).child('comments').child(commentId).remove();
      return;
    }

    final snap = await _statusesRef.child(cleanId).child('comments').get();
    if (!snap.exists || snap.value == null) return;

    if (snap.value is List) {
      final list = List<dynamic>.from(snap.value as List);
      if (commentIndex >= 0 && commentIndex < list.length) {
        list.removeAt(commentIndex);
        await _statusesRef.child(cleanId).child('comments').set(list);
      }
    } else if (snap.value is Map) {
      final map = Map<dynamic, dynamic>.from(snap.value as Map);
      final keys = map.keys.toList();
      if (commentIndex >= 0 && commentIndex < keys.length) {
        await _statusesRef
            .child(cleanId)
            .child('comments')
            .child(keys[commentIndex].toString())
            .remove();
      }
    }
  }

  Future<void> deleteStatus(String statusId) async {
    final cleanId = statusId.trim();
    if (cleanId.isEmpty) {
      throw Exception('ID status tidak valid.');
    }
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }

    try {
      final snap = await _statusesRef.child(cleanId).get();
      if (snap.exists && snap.value is Map) {
        final map = Map<dynamic, dynamic>.from(snap.value as Map);
        final ownerUid = (map['uid'] ?? map['authorUid'] ?? '').toString().trim();
        if (ownerUid.isNotEmpty && ownerUid != currentUid) {
          throw Exception('Anda hanya dapat menghapus status milik sendiri.');
        }
      }
      await _statusesRef.child(cleanId).remove();
    } catch (_) {
      await _local.enqueuePendingOp({
        'type': 'delete_status',
        'payload': {'statusId': cleanId},
      });
    }
  }

  Stream<List<Map<String, dynamic>>> streamStatuses() {
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      final cached = await _local.getStatusesResolved();
      if (cached.isNotEmpty && !controller.isClosed) {
        controller.add(cached);
      }

      final localSub = _local.changes.listen((_) async {
        if (!controller.isClosed) {
          controller.add(await _local.getStatusesResolved());
        }
      });

      final sub = _statusesRef.onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            if (!controller.isClosed) controller.add(await _local.getStatusesResolved());
            return;
          }
          final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          final list = <Map<String, dynamic>>[];
          for (final e in raw.entries) {
            if (e.value is! Map) continue;
            final item = Map<String, dynamic>.from(e.value as Map);
            item['id'] = e.key.toString();

            final likesRaw = item['likes'];
            final likesList = <String>[];
            if (likesRaw is Map) {
              for (final lEntry in likesRaw.entries) {
                if (lEntry.value == true) {
                  likesList.add(lEntry.key.toString());
                }
              }
            } else if (likesRaw is List) {
              for (final lVal in likesRaw) {
                if (lVal != null && lVal.toString().trim().isNotEmpty) {
                  likesList.add(lVal.toString().trim());
                }
              }
            }
            item['likes'] = likesList;

            final commentsRaw = item['comments'];
            final commentsList = <Map<String, dynamic>>[];
            if (commentsRaw is Map) {
              for (final cEntry in commentsRaw.entries) {
                if (cEntry.value is Map) {
                  final cMap = Map<String, dynamic>.from(cEntry.value as Map);
                  cMap['id'] = cEntry.key.toString();
                  commentsList.add(cMap);
                }
              }
            } else if (commentsRaw is List) {
              for (final cVal in commentsRaw) {
                if (cVal is Map) {
                  commentsList.add(Map<String, dynamic>.from(cVal));
                }
              }
            }
            item['comments'] = commentsList;

            if ((item['text'] ?? '').toString().trim().isEmpty && (item['content'] ?? '').toString().trim().isNotEmpty) {
              item['text'] = item['content'].toString();
            }
            if ((item['createdAtMs'] == null) && item['timestamp'] != null) {
              item['createdAtMs'] = item['timestamp'];
            }

            list.add(item);
          }
          await _local.saveStatuses(list);
          if (!controller.isClosed) controller.add(await _local.getStatusesResolved());
        },
        onError: (_) async {
          if (!controller.isClosed) controller.add(await _local.getStatusesResolved());
        },
      );

      controller.onCancel = () {
        localSub.cancel();
        sub.cancel();
      };
    });
  }

  Stream<Map<String, dynamic>?> streamServerNotice() {
    return _db.ref('server_notice').onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return null;
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final isActive = raw['active'] == true;
      if (!isActive) return null;
      return {
        'active': isActive,
        'badge': (raw['badge'] ?? 'SERVER').toString(),
        'title': (raw['title'] ?? 'Pemberitahuan Server').toString(),
        'message': (raw['message'] ?? '').toString(),
        'updatedAt': (raw['updatedAt'] ?? '').toString(),
      };
    });
  }

  Future<void> updateServerNotice({
    required String title,
    required String message,
    String badge = 'SERVER',
    bool active = true,
  }) async {
    if (!canManageServerNotice) {
      throw Exception('Hanya akun pemilik yang diizinkan mengubah pemberitahuan server.');
    }
    await _db.ref('server_notice').set({
      'active': active,
      'badge': badge.trim().isEmpty ? 'SERVER' : badge.trim(),
      'title': title.trim(),
      'message': message.trim(),
      'updatedAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> updateProfileName(String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) {
      throw Exception('Nama profil tidak boleh kosong.');
    }
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    try {
      await _auth.currentUser?.updateDisplayName(cleanName);
    } catch (_) {}
    await _local.upsertContacts([
      {'uid': currentUid, 'name': cleanName},
    ]);
    await _usersRef.child(currentUid).update({
      'name': cleanName,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> deleteContact(String contactUid) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanUid = contactUid.trim();
    if (cleanUid.isEmpty) {
      throw Exception('UID kontak tidak valid.');
    }
    await _local.removeContact(cleanUid);
    await _contactsRef.child(cleanUid).remove();
    await unhideChatPeer(cleanUid);
  }

  Future<void> deleteMultipleChats(Iterable<String> peerUids) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final uniquePeers = peerUids
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (uniquePeers.isEmpty) return;

    await hideChatPeers(uniquePeers);
    final updates = <String, dynamic>{};
    for (final peerUid in uniquePeers) {
      final chatId = buildChatId(currentUid, peerUid);
      updates['chats/$chatId'] = null;
    }
    await _db.ref().update(updates);
  }

  Future<void> deleteChat(String peerUid) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanPeerUid = peerUid.trim();
    if (cleanPeerUid.isEmpty) {
      throw Exception('UID tujuan chat tidak valid.');
    }
    await hideChatPeers([cleanPeerUid]);
    final chatId = buildChatId(currentUid, cleanPeerUid);
    await _chatsRef.child(chatId).remove();
  }
}
