import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'local_chat_history_service.dart';

class FirebaseChatService {
  final FirebaseDatabase _db = FirebaseDatabase.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final LocalChatHistoryService _localHistory = LocalChatHistoryService.instance;

  static const int statusTtlMs = 24 * 60 * 60 * 1000; // 24 jam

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

  DatabaseReference get _usersRef => _db.ref('users');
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

  String _formatConnectionError(Object error, String fallbackMessage) {
    final raw = error.toString().toLowerCase();
    if (raw.contains('permission_denied') ||
        raw.contains('permission-denied') ||
        raw.contains('permission denied')) {
      return 'Akses ditolak aturan server (permission_denied). Pastikan Realtime Database Rules mengizinkan baca/tulis pada users, contacts, dan contact_requests.';
    }
    if (raw.contains('index not defined') || raw.contains('indexnotdefined')) {
      return 'Indeks query PIN belum aktif di server. Pencarian otomatis dialihkan ke mode scan users.';
    }
    if (raw.contains('network') ||
        raw.contains('socket') ||
        raw.contains('timed out') ||
        raw.contains('timeout') ||
        raw.contains('unavailable') ||
        raw.contains('failed host lookup') ||
        raw.contains('connection')) {
      return 'Koneksi ke server terputus atau gagal terhubung. Periksa jaringan internet lalu coba lagi.';
    }
    return fallbackMessage.isNotEmpty ? '$fallbackMessage ($error)' : error.toString();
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

  String _normalizePin(String rawPin) {
    return rawPin.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
  }

  Map<String, dynamic>? _matchPinFromMap(Map<dynamic, dynamic> rawMap, String cleanPin) {
    for (final entry in rawMap.entries) {
      if (entry.value is! Map) continue;
      final data = Map<String, dynamic>.from(entry.value as Map);
      final candidatePin = _normalizePin((data['pin'] ?? '').toString());
      if (candidatePin == cleanPin) {
        data['uid'] = entry.key.toString();
        return data;
      }
    }
    return null;
  }

  Future<Map<String, dynamic>?> findUserByPin(String pin) async {
    final cleanPin = _normalizePin(pin);
    if (cleanPin.isEmpty) return null;

    Object? queryError;
    try {
      final snap = await _usersRef.orderByChild('pin').equalTo(cleanPin).get();
      if (snap.exists && snap.value != null) {
        if (snap.value is Map) {
          final raw = Map<dynamic, dynamic>.from(snap.value as Map);
          final matched = _matchPinFromMap(raw, cleanPin);
          if (matched != null) return matched;
          if (raw.isNotEmpty) {
            final firstEntry = raw.entries.first;
            final data = Map<String, dynamic>.from(firstEntry.value as Map);
            data['uid'] = firstEntry.key.toString();
            return data;
          }
        }
      }
    } catch (e) {
      queryError = e;
    }

    try {
      final allSnap = await _usersRef.get();
      if (allSnap.exists && allSnap.value is Map) {
        final rawAll = Map<dynamic, dynamic>.from(allSnap.value as Map);
        final matched = _matchPinFromMap(rawAll, cleanPin);
        if (matched != null) return matched;
      }
      return null;
    } catch (fallbackError) {
      throw fallbackError is Exception
          ? fallbackError
          : Exception((queryError ?? fallbackError).toString());
    }
  }

  Future<String> addContactByPin(String pin) async {
    if (currentUid.isEmpty) {
      throw Exception('Anda belum login ke akun tau.');
    }
    final cleanPin = _normalizePin(pin);
    if (cleanPin.isEmpty) {
      throw Exception('PIN tidak boleh kosong.');
    }

    Map<String, dynamic>? target;
    try {
      target = await findUserByPin(cleanPin);
    } catch (e) {
      throw Exception(_formatConnectionError(e, 'Gagal mencari PIN di server'));
    }

    if (target == null) {
      throw Exception('PIN $cleanPin tidak ditemukan di server.');
    }
    final targetUid = target['uid'].toString().trim();
    if (targetUid.isEmpty) {
      throw Exception('Data UID target tidak valid.');
    }
    if (targetUid == currentUid) {
      throw Exception('Tidak dapat menambahkan PIN sendiri.');
    }

    try {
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

      await _db.ref().update({
        'contacts/$currentUid/$targetUid': {
          'uid': targetUid,
          'pin': targetPin.isEmpty ? cleanPin : targetPin,
          'name': targetName,
          'statusMessage': targetStatusMsg,
          'photoBase64': targetPhoto,
          'friendStatus': 'pending',
          'status': 'pending',
          'isPending': true,
          'isSkipped': false,
          'addedAt': ServerValue.timestamp,
        },
        'contact_requests/$targetUid/$currentUid': {
          'requesterUid': currentUid,
          'requesterPin': myPin,
          'requesterName': myName.isEmpty ? 'Pengguna tau' : myName,
          'requesterStatusMessage': myStatusMsg,
          'requesterPhotoBase64': myPhoto,
          'targetUid': targetUid,
          'targetPin': targetPin.isEmpty ? cleanPin : targetPin,
          'targetName': targetName,
          'targetStatusMessage': targetStatusMsg,
          'targetPhotoBase64': targetPhoto,
          'status': 'pending',
          'requestedAt': ServerValue.timestamp,
        },
      });

      return 'pending';
    } catch (e) {
      throw Exception(_formatConnectionError(e, 'Gagal mengirim permintaan PIN'));
    }
  }

  Stream<List<Map<String, dynamic>>> streamIncomingContactRequests() {
    if (currentUid.isEmpty) return const Stream.empty();
    return _contactRequestsRef.child(currentUid).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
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

    try {
      final reqSnap = await _contactRequestsRef.child(currentUid).child(cleanReqUid).get();
      Map<dynamic, dynamic> reqData = {};
      if (reqSnap.exists && reqSnap.value is Map) {
        reqData = Map<dynamic, dynamic>.from(reqSnap.value as Map);
      }

      if (!accept) {
        await _db.ref().update({
          'contact_requests/$currentUid/$cleanReqUid': null,
          'contacts/$currentUid/$cleanReqUid': null,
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
          'isSkipped': false,
          'addedAt': ServerValue.timestamp,
        },
        'contacts/$cleanReqUid/$currentUid': {
          'uid': currentUid,
          'pin': myPin,
          'name': myName,
          'statusMessage': myStatusMsg,
          'photoBase64': myPhoto,
          'friendStatus': 'accepted',
          'status': 'accepted',
          'isPending': false,
          'isSkipped': false,
          'addedAt': ServerValue.timestamp,
        },
        'contact_requests/$currentUid/$cleanReqUid': null,
      });
    } catch (e) {
      throw Exception(_formatConnectionError(e, 'Gagal memproses permintaan kontak'));
    }
  }

  Future<void> updateProfilePhoto(String photoBase64) async {
    if (currentUid.isEmpty) return;
    await _usersRef.child(currentUid).update({
      'photoBase64': photoBase64,
    });
  }

  Stream<List<Map<String, dynamic>>> streamContacts() {
    if (currentUid.isEmpty) return const Stream.empty();
    return _contactsRef.onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = raw.entries.map((e) {
        final item = Map<String, dynamic>.from(e.value as Map);
        item['uid'] = e.key.toString();
        final rawFriendStatus = (item['friendStatus'] ?? item['status'] ?? 'accepted')
            .toString()
            .trim()
            .toLowerCase();
        final isPending = rawFriendStatus == 'pending' || item['isPending'] == true;
        final isSkipped = item['isSkipped'] == true;
        item['friendStatus'] = isPending ? 'pending' : 'accepted';
        item['isPending'] = isPending;
        item['isSkipped'] = isSkipped;
        return item;
      }).toList();

      list.sort((a, b) {
        final aPending = a['isPending'] == true ? 1 : 0;
        final bPending = b['isPending'] == true ? 1 : 0;
        if (aPending != bPending) return aPending.compareTo(bPending);

        final aSkipped = a['isSkipped'] == true ? 1 : 0;
        final bSkipped = b['isSkipped'] == true ? 1 : 0;
        if (aSkipped != bSkipped) return aSkipped.compareTo(bSkipped);

        final ta = (a['addedAt'] is int) ? a['addedAt'] as int : 0;
        final tb = (b['addedAt'] is int) ? b['addedAt'] as int : 0;
        return ta.compareTo(tb);
      });

      // Simpan daftar kontak ke shortcut chat lokal agar saat kontak dihapus, shortcut chat tetap ada
      _localHistory.upsertChatShortcuts(list);
      return list;
    });
  }

  // Stream daftar shortcut chat yang tetap mempertahankan akun meski kontaknya sudah dihapus
  Stream<List<Map<String, dynamic>>> streamChatShortcuts() {
    if (currentUid.isEmpty) return const Stream.empty();
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      await _localHistory.ensureLoaded();
      controller.add(_localHistory.getChatShortcuts());

      final sub = _contactsRef.onValue.listen(
        (event) async {
          if (event.snapshot.exists && event.snapshot.value != null && event.snapshot.value is Map) {
            final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
            final peers = <Map<String, dynamic>>[];
            for (final e in raw.entries) {
              if (e.value is! Map) continue;
              final item = Map<String, dynamic>.from(e.value as Map);
              item['uid'] = e.key.toString();
              peers.add(item);
            }
            await _localHistory.upsertChatShortcuts(peers);
          }
          controller.add(_localHistory.getChatShortcuts());
        },
        onError: (_) {
          controller.add(_localHistory.getChatShortcuts());
        },
      );

      controller.onCancel = () => sub.cancel();
    });
  }

  Stream<Map<String, dynamic>?> streamChatSummary(String peerUid) {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) {
      return Stream.value(null);
    }
    final chatId = buildChatId(currentUid, peerUid.trim());

    Map<String, dynamic>? buildSummaryFromLocal() {
      final localMsgs = _localHistory.getDirectMessages(chatId);
      if (localMsgs.isEmpty) return null;
      final latest = localMsgs.last;
      final lastMessage = (latest['text'] ?? '').toString();
      final lastSenderUid = (latest['senderUid'] ?? '').toString();
      final readStatus = (latest['status'] ?? 'D').toString();
      final updatedAt = (latest['timestamp'] is int) ? latest['timestamp'] as int : 0;
      return {
        'lastMessage': lastMessage,
        'lastSenderUid': lastSenderUid,
        'isSentByMe': lastSenderUid == currentUid,
        'status': readStatus.isEmpty ? 'D' : readStatus,
        'isRead': readStatus.toUpperCase() == 'R',
        'updatedAt': updatedAt,
      };
    }

    return Stream<Map<String, dynamic>?>.multi((controller) async {
      await _localHistory.ensureLoaded();
      controller.add(buildSummaryFromLocal());

      final sub = _chatsRef.child(chatId).onValue.listen(
        (event) {
          if (!event.snapshot.exists || event.snapshot.value == null || event.snapshot.value is! Map) {
            controller.add(buildSummaryFromLocal());
            return;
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
            final parsed = <Map<String, dynamic>>[];
            Map<String, dynamic>? latestMsg;
            int latestTs = -1;
            for (final entry in msgsRaw.entries) {
              if (entry.value is! Map) continue;
              final msg = Map<String, dynamic>.from(entry.value as Map);
              msg['id'] = entry.key.toString();
              parsed.add(msg);
              final ts = (msg['timestamp'] is int) ? msg['timestamp'] as int : 0;
              if (ts >= latestTs) {
                latestTs = ts;
                latestMsg = msg;
              }
            }
            _localHistory.upsertDirectMessages(chatId, parsed);
            if (latestMsg != null) {
              final msgText = (latestMsg['text'] ?? '').toString();
              if (msgText.isNotEmpty) lastMessage = msgText;
              lastSenderUid = (latestMsg['senderUid'] ?? lastSenderUid).toString();
              readStatus = (latestMsg['status'] ?? (readStatus.isEmpty ? 'D' : readStatus)).toString();
              if (latestTs > 0) updatedAt = latestTs;
            }
          }

          if (lastMessage.isEmpty && lastSenderUid.isEmpty && readStatus.isEmpty) {
            controller.add(buildSummaryFromLocal());
            return;
          }

          controller.add({
            'lastMessage': lastMessage,
            'lastSenderUid': lastSenderUid,
            'isSentByMe': lastSenderUid == currentUid,
            'status': readStatus.isEmpty ? 'D' : readStatus,
            'isRead': readStatus.toUpperCase() == 'R',
            'updatedAt': updatedAt,
          });
        },
        onError: (_) {
          controller.add(buildSummaryFromLocal());
        },
      );

      controller.onCancel = () => sub.cancel();
    });
  }

  Future<void> sendMessage({
    required String peerUid,
    required String text,
    bool isPing = false,
    String? audioBase64,
    int? audioDurationSec,
    String? mediaType,
    String? localMediaPath,
    String? mediaCaption,
    int? mediaSizeKb,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    if (peerUid.trim().isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final chatId = buildChatId(currentUid, peerUid.trim());
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final msgId = msgRef.key ?? DateTime.now().millisecondsSinceEpoch.toString();
    final isVoice = audioBase64 != null && audioBase64.isNotEmpty;
    final cleanMediaType = (mediaType ?? '').trim().toLowerCase();
    final isMedia = cleanMediaType == 'photo' || cleanMediaType == 'video';

    String bodyText;
    if (isPing) {
      bodyText = 'PING!!!';
    } else if (isVoice) {
      bodyText = 'Pesan suara (${audioDurationSec ?? 1}s)';
    } else if (isMedia) {
      final label = cleanMediaType == 'video' ? 'Video' : 'Foto';
      final cap = (mediaCaption ?? text).trim();
      final sizeInfo = (mediaSizeKb != null && mediaSizeKb > 0) ? ' • ${mediaSizeKb}KB' : '';
      bodyText = cap.isNotEmpty ? '$label ($sizeInfo): $cap' : 'Lampiran $label$sizeInfo';
    } else {
      bodyText = text.trim();
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final localPayload = <String, dynamic>{
      'id': msgId,
      'senderUid': currentUid,
      'receiverUid': peerUid,
      'type': isMedia
          ? cleanMediaType
          : (isVoice ? 'voice' : (isPing ? 'ping' : 'text')),
      'text': bodyText,
      'mediaType': isMedia ? cleanMediaType : '',
      'localMediaPath': isMedia ? (localMediaPath ?? '') : '',
      'mediaSizeKb': isMedia ? (mediaSizeKb ?? 0) : 0,
      'directPeerOnly': isMedia ? true : false,
      'audioBase64': audioBase64 ?? '',
      'audioDurationSec': audioDurationSec ?? 0,
      'isPing': isPing,
      'status': 'D',
      'timestamp': nowMs,
    };

    await _localHistory.upsertChatShortcuts([
      {'uid': peerUid.trim(), 'addedAt': nowMs},
    ]);
    await _localHistory.appendDirectMessageLocal(chatId, localPayload);

    try {
      await msgRef.set({
        'senderUid': currentUid,
        'receiverUid': peerUid,
        'type': isMedia
            ? cleanMediaType
            : (isVoice ? 'voice' : (isPing ? 'ping' : 'text')),
        'text': bodyText,
        'mediaType': isMedia ? cleanMediaType : '',
        'localMediaPath': isMedia ? (localMediaPath ?? '') : '',
        'mediaSizeKb': isMedia ? (mediaSizeKb ?? 0) : 0,
        'directPeerOnly': isMedia ? true : false,
        'audioBase64': audioBase64 ?? '',
        'audioDurationSec': audioDurationSec ?? 0,
        'isPing': isPing,
        'status': 'D',
        'timestamp': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 6));

      await _chatsRef.child(chatId).child('meta').set({
        'lastMessage': bodyText,
        'lastSenderUid': currentUid,
        'lastStatus': 'D',
        'updatedAt': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Stream<List<Map<String, dynamic>>> streamMessages(String peerUid) {
    if (currentUid.isEmpty) return const Stream.empty();
    final chatId = buildChatId(currentUid, peerUid);

    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      await _localHistory.ensureLoaded();
      controller.add(_localHistory.getDirectMessages(chatId));

      final sub = _chatsRef.child(chatId).child('messages').onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            controller.add(_localHistory.getDirectMessages(chatId));
            return;
          }
          final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          final remoteList = <Map<String, dynamic>>[];
          for (final entry in raw.entries) {
            if (entry.value is! Map) continue;
            final item = Map<String, dynamic>.from(entry.value as Map);
            item['id'] = entry.key.toString();
            remoteList.add(item);
          }
          remoteList.sort((a, b) {
            final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
            final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
            return ta.compareTo(tb);
          });
          await _localHistory.upsertDirectMessages(chatId, remoteList);
          controller.add(_localHistory.getDirectMessages(chatId));
        },
        onError: (_) {
          controller.add(_localHistory.getDirectMessages(chatId));
        },
      );

      controller.onCancel = () => sub.cancel();
    });
  }

  Future<void> markMessageRead(String peerUid, String messageId) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty) return;
    final chatId = buildChatId(currentUid, peerUid.trim());
    try {
      await _chatsRef.child(chatId).child('messages').child(messageId).update({
        'status': 'R',
      }).timeout(const Duration(seconds: 5));
      await _chatsRef.child(chatId).child('meta').update({
        'lastStatus': 'R',
      }).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<String> startCall({
    required String peerUid,
    required String peerName,
    required String callType,
  }) async {
    final callId = buildChatId(currentUid, peerUid);
    final me = await _getCurrentUserProfile();
    final callerName = (me?['name'] ?? _auth.currentUser?.displayName ?? _auth.currentUser?.email ?? 'Pengguna tau')
        .toString()
        .trim();

    await _callsRef.child(callId).set({
      'callId': callId,
      'callerUid': currentUid,
      'callerName': callerName.isEmpty ? 'Pengguna tau' : callerName,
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

  Stream<Map<String, dynamic>?> streamGroupDetail(String groupId) {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return Stream.value(null);
    return _groupsRef.child(cleanId).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null || event.snapshot.value is! Map) {
        return null;
      }
      final data = Map<String, dynamic>.from(event.snapshot.value as Map);
      data['id'] = cleanId;
      return data;
    });
  }

  Future<void> createGroup({
    required String name,
    required String description,
    List<String> memberUids = const [],
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('Nama grup tidak boleh kosong.');
    }
    final me = await _getCurrentUserProfile();
    final myName = (me?['name'] ?? _auth.currentUser?.displayName ?? _auth.currentUser?.email ?? 'Pengguna tau')
        .toString()
        .trim();
    final myPin = _normalizePin((me?['pin'] ?? '').toString());
    final myPhoto = (me?['photoBase64'] ?? '').toString();

    final groupRef = _groupsRef.push();
    final membersMap = <String, bool>{currentUid: true};
    final adminsMap = <String, bool>{currentUid: true};
    final memberProfilesMap = <String, dynamic>{
      currentUid: {
        'uid': currentUid,
        'name': myName.isEmpty ? 'Pengguna tau' : myName,
        'pin': myPin,
        'photoBase64': myPhoto,
        'role': 'admin',
      },
    };

    for (final uid in memberUids) {
      final cleanUid = uid.trim();
      if (cleanUid.isNotEmpty) {
        membersMap[cleanUid] = true;
      }
    }

    await groupRef.set({
      'name': cleanName,
      'description': description.trim().isEmpty ? 'Grup diskusi tau' : description.trim(),
      'photoBase64': '',
      'ownerUid': currentUid,
      'admins': adminsMap,
      'members': membersMap,
      'memberProfiles': memberProfilesMap,
      'lastMessage': 'Grup dibuat',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Stream<List<Map<String, dynamic>>> streamGroups() {
    if (currentUid.isEmpty) return const Stream.empty();
    return _groupsRef.onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = <Map<String, dynamic>>[];
      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final item = Map<String, dynamic>.from(entry.value as Map);
        if (!isGroupMemberMap(item, currentUid)) continue;
        item['id'] = entry.key.toString();
        list.add(item);
      }
      list.sort((a, b) {
        final ta = (a['updatedAt'] is int) ? a['updatedAt'] as int : 0;
        final tb = (b['updatedAt'] is int) ? b['updatedAt'] as int : 0;
        return tb.compareTo(ta);
      });
      return list;
    });
  }

  Future<void> _assertCurrentUserIsGroupAdmin(String groupId) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final snap = await _groupsRef.child(groupId).get();
    if (!snap.exists || snap.value is! Map) {
      throw Exception('Grup tidak ditemukan.');
    }
    final groupData = Map<dynamic, dynamic>.from(snap.value as Map);
    if (!isGroupAdminMap(groupData, currentUid)) {
      throw Exception('Hanya admin grup yang dapat melakukan tindakan ini.');
    }
  }

  Future<void> updateGroupPhoto({
    required String groupId,
    required String photoBase64,
  }) async {
    await _assertCurrentUserIsGroupAdmin(groupId);
    await _groupsRef.child(groupId).update({
      'photoBase64': photoBase64,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> updateGroupName({
    required String groupId,
    required String newName,
  }) async {
    await _assertCurrentUserIsGroupAdmin(groupId);
    final cleanName = newName.trim();
    if (cleanName.isEmpty) {
      throw Exception('Nama grup tidak boleh kosong.');
    }
    await _groupsRef.child(groupId).update({
      'name': cleanName,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> addMemberToGroup({
    required String groupId,
    required String memberUid,
    required String memberName,
    String memberPin = '',
    String memberPhotoBase64 = '',
  }) async {
    await _assertCurrentUserIsGroupAdmin(groupId);
    final cleanMemberUid = memberUid.trim();
    if (cleanMemberUid.isEmpty) {
      throw Exception('UID anggota tidak valid.');
    }
    final cleanName = memberName.trim().isEmpty ? 'Anggota tau' : memberName.trim();
    final cleanPin = _normalizePin(memberPin);

    final groupSnap = await _groupsRef.child(groupId).get();
    bool isAlreadyAdmin = false;
    if (groupSnap.exists && groupSnap.value is Map) {
      final gData = Map<dynamic, dynamic>.from(groupSnap.value as Map);
      isAlreadyAdmin = isGroupAdminMap(gData, cleanMemberUid);
    }

    await _groupsRef.child(groupId).update({
      'members/$cleanMemberUid': true,
      'memberProfiles/$cleanMemberUid': {
        'uid': cleanMemberUid,
        'name': cleanName,
        'pin': cleanPin,
        'photoBase64': memberPhotoBase64,
        'role': isAlreadyAdmin ? 'admin' : 'member',
      },
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> removeMemberFromGroup({
    required String groupId,
    required String targetUid,
  }) async {
    await _assertCurrentUserIsGroupAdmin(groupId);
    final cleanTargetUid = targetUid.trim();
    if (cleanTargetUid.isEmpty) {
      throw Exception('UID anggota tidak valid.');
    }

    final snap = await _groupsRef.child(groupId).get();
    if (snap.exists && snap.value is Map) {
      final gData = Map<dynamic, dynamic>.from(snap.value as Map);
      final ownerUid = (gData['ownerUid'] ?? '').toString().trim();
      if (ownerUid == cleanTargetUid) {
        throw Exception('Pembuat utama grup tidak dapat dikeluarkan.');
      }
    }

    await _groupsRef.child(groupId).update({
      'members/$cleanTargetUid': null,
      'admins/$cleanTargetUid': null,
      'memberProfiles/$cleanTargetUid': null,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> promoteMemberToAdmin({
    required String groupId,
    required String targetUid,
  }) async {
    await _assertCurrentUserIsGroupAdmin(groupId);
    final cleanTargetUid = targetUid.trim();
    if (cleanTargetUid.isEmpty) {
      throw Exception('UID anggota tidak valid.');
    }
    await _groupsRef.child(groupId).update({
      'members/$cleanTargetUid': true,
      'admins/$cleanTargetUid': true,
      'memberProfiles/$cleanTargetUid/role': 'admin',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> deleteGroup(String groupId) async {
    await _assertCurrentUserIsGroupAdmin(groupId);
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) {
      throw Exception('ID grup tidak valid.');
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
    String? localMediaPath,
    int? mediaSizeKb,
  }) async {
    if (currentUid.isEmpty) return;
    final msgRef = _groupMessagesRef.child(groupId).push();
    final msgId = msgRef.key ?? DateTime.now().millisecondsSinceEpoch.toString();
    final cleanMediaType = (mediaType ?? '').trim().toLowerCase();
    final isMedia = cleanMediaType == 'photo' || cleanMediaType == 'video';

    String body;
    if (isPing) {
      body = 'PING!!!';
    } else if (isMedia) {
      final label = cleanMediaType == 'video' ? 'Video' : 'Foto';
      final cap = text.trim();
      final sizeInfo = (mediaSizeKb != null && mediaSizeKb > 0) ? ' • ${mediaSizeKb}KB' : '';
      body = cap.isNotEmpty ? '$label ($sizeInfo): $cap' : 'Lampiran $label$sizeInfo';
    } else {
      body = text.trim();
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final localPayload = <String, dynamic>{
      'id': msgId,
      'senderUid': currentUid,
      'senderName': senderName,
      'text': body,
      'mediaType': isMedia ? cleanMediaType : '',
      'localMediaPath': isMedia ? (localMediaPath ?? '') : '',
      'mediaSizeKb': isMedia ? (mediaSizeKb ?? 0) : 0,
      'directPeerOnly': isMedia ? true : false,
      'isPing': isPing,
      'status': 'D',
      'timestamp': nowMs,
    };

    await _localHistory.appendGroupMessageLocal(groupId, localPayload);

    try {
      await msgRef.set({
        'senderUid': currentUid,
        'senderName': senderName,
        'text': body,
        'mediaType': isMedia ? cleanMediaType : '',
        'localMediaPath': isMedia ? (localMediaPath ?? '') : '',
        'mediaSizeKb': isMedia ? (mediaSizeKb ?? 0) : 0,
        'directPeerOnly': isMedia ? true : false,
        'isPing': isPing,
        'status': 'D',
        'timestamp': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 6));

      await _groupsRef.child(groupId).update({
        'lastMessage': '$senderName: $body',
        'updatedAt': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Stream<List<Map<String, dynamic>>> streamGroupMessages(String groupId) {
    return Stream<List<Map<String, dynamic>>>.multi((controller) async {
      await _localHistory.ensureLoaded();
      controller.add(_localHistory.getGroupMessages(groupId));

      final sub = _groupMessagesRef.child(groupId).onValue.listen(
        (event) async {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            controller.add(_localHistory.getGroupMessages(groupId));
            return;
          }
          final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          final remoteList = <Map<String, dynamic>>[];
          for (final entry in raw.entries) {
            if (entry.value is! Map) continue;
            final item = Map<String, dynamic>.from(entry.value as Map);
            item['id'] = entry.key.toString();
            remoteList.add(item);
          }
          remoteList.sort((a, b) {
            final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
            final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
            return ta.compareTo(tb);
          });
          await _localHistory.upsertGroupMessages(groupId, remoteList);
          controller.add(_localHistory.getGroupMessages(groupId));
        },
        onError: (_) {
          controller.add(_localHistory.getGroupMessages(groupId));
        },
      );

      controller.onCancel = () => sub.cancel();
    });
  }

  bool isStatusExpired(Map<dynamic, dynamic> st, {int? nowMs}) {
    final currentTime = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final rawTs = st['timestamp'];
    final ts = rawTs is int ? rawTs : (rawTs is num ? rawTs.toInt() : 0);
    if (ts <= 0) return false;
    final expiresAt = st['expiresAt'] is int
        ? st['expiresAt'] as int
        : (st['expiresAt'] is num ? (st['expiresAt'] as num).toInt() : ts + statusTtlMs);
    return currentTime >= expiresAt;
  }

  Future<void> cleanupExpiredStatuses() async {
    try {
      final snap = await _statusesRef.get();
      if (!snap.exists || snap.value == null || snap.value is! Map) return;
      final raw = Map<dynamic, dynamic>.from(snap.value as Map);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final updates = <String, dynamic>{};
      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final item = Map<dynamic, dynamic>.from(entry.value as Map);
        if (isStatusExpired(item, nowMs: nowMs)) {
          updates['statuses/${entry.key}'] = null;
        }
      }
      if (updates.isNotEmpty) {
        await _db.ref().update(updates);
      }
    } catch (_) {}
  }

  Future<void> postStatus({
    required String authorName,
    required String authorPin,
    required String content,
    String mood = 'Online',
  }) async {
    if (currentUid.isEmpty) return;
    await cleanupExpiredStatuses();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final stRef = _statusesRef.push();
    await stRef.set({
      'uid': currentUid,
      'authorName': authorName,
      'authorPin': authorPin,
      'content': content.trim(),
      'mood': mood.trim().isEmpty ? 'Online' : mood.trim(),
      'timestamp': nowMs,
      'expiresAt': nowMs + statusTtlMs,
    });
    await _usersRef.child(currentUid).update({
      'statusMessage': content.trim(),
    });
  }

  Future<void> addStatusComment({
    required String statusId,
    required String commentText,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanStatusId = statusId.trim();
    final cleanText = commentText.trim();
    if (cleanStatusId.isEmpty) {
      throw Exception('ID status tidak valid.');
    }
    if (cleanText.isEmpty) {
      throw Exception('Komentar tidak boleh kosong.');
    }

    final me = await _getCurrentUserProfile();
    final authorName = (me?['name'] ?? _auth.currentUser?.displayName ?? _auth.currentUser?.email ?? 'Teman tau')
        .toString()
        .trim();
    final authorPin = _normalizePin((me?['pin'] ?? '').toString());

    final commentRef = _statusesRef.child(cleanStatusId).child('comments').push();
    await commentRef.set({
      'uid': currentUid,
      'authorName': authorName.isEmpty ? 'Teman tau' : authorName,
      'authorPin': authorPin,
      'text': cleanText,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Stream<List<Map<String, dynamic>>> streamStatuses() {
    return _statusesRef.onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final expiredKeys = <String>[];
      final list = <Map<String, dynamic>>[];

      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final item = Map<String, dynamic>.from(entry.value as Map);
        final key = entry.key.toString();
        if (isStatusExpired(item, nowMs: nowMs)) {
          expiredKeys.add(key);
          continue;
        }
        item['id'] = key;

        final parsedComments = <Map<String, dynamic>>[];
        if (item['comments'] is Map) {
          final cMap = Map<dynamic, dynamic>.from(item['comments'] as Map);
          for (final cEntry in cMap.entries) {
            if (cEntry.value is! Map) continue;
            final cItem = Map<String, dynamic>.from(cEntry.value as Map);
            cItem['id'] = cEntry.key.toString();
            parsedComments.add(cItem);
          }
          parsedComments.sort((a, b) {
            final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
            final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
            return ta.compareTo(tb);
          });
        }
        item['commentsList'] = parsedComments;
        list.add(item);
      }

      if (expiredKeys.isNotEmpty) {
        final cleanupMap = <String, dynamic>{};
        for (final k in expiredKeys) {
          cleanupMap['statuses/$k'] = null;
        }
        _db.ref().update(cleanupMap).catchError((_) {});
      }

      list.sort((a, b) {
        final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
        final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
        return tb.compareTo(ta);
      });
      return list;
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
    await _usersRef.child(currentUid).update({
      'name': cleanName,
      'updatedAt': ServerValue.timestamp,
    });
  }

  // Menghapus kontak HANYA dari daftar kontak; shortcut chat dan histori tetap dipertahankan
  Future<void> deleteContact(String contactUid) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanUid = contactUid.trim();
    if (cleanUid.isEmpty) {
      throw Exception('UID kontak tidak valid.');
    }
    await _contactsRef.child(cleanUid).remove();
  }

  // Menghapus shortcut chat & histori lokal untuk akun terpilih tanpa menyentuh daftar kontak
  Future<void> deleteMultipleChats(Iterable<String> peerUids) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final uniquePeers = peerUids
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (uniquePeers.isEmpty) return;

    await _localHistory.removeChatShortcuts(uniquePeers);
    for (final peerUid in uniquePeers) {
      final chatId = buildChatId(currentUid, peerUid);
      await _localHistory.clearDirectChatLocalOnly(chatId);
    }
  }

  // Menghapus shortcut chat & histori lokal untuk satu peer tanpa menghapus kontak
  Future<void> deleteChat(String peerUid) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanPeerUid = peerUid.trim();
    if (cleanPeerUid.isEmpty) {
      throw Exception('UID tujuan chat tidak valid.');
    }
    await _localHistory.removeChatShortcuts([cleanPeerUid]);
    final chatId = buildChatId(currentUid, cleanPeerUid);
    await _localHistory.clearDirectChatLocalOnly(chatId);
  }

  Future<void> clearGroupHistoryLocalOnly(String groupId) async {
    final cleanId = groupId.trim();
    if (cleanId.isEmpty) return;
    await _localHistory.clearGroupChatLocalOnly(cleanId);
  }

  Future<void> deleteDirectMessageLocalOnly(String peerUid, String messageId) async {
    if (currentUid.isEmpty || peerUid.trim().isEmpty || messageId.trim().isEmpty) return;
    final chatId = buildChatId(currentUid, peerUid.trim());
    await _localHistory.deleteSingleDirectMessageLocalOnly(chatId, messageId.trim());
  }

  Future<void> deleteGroupMessageLocalOnly(String groupId, String messageId) async {
    if (groupId.trim().isEmpty || messageId.trim().isEmpty) return;
    await _localHistory.deleteSingleGroupMessageLocalOnly(groupId.trim(), messageId.trim());
  }
}
