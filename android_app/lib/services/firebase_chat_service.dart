import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'auth_service.dart';

class FirebaseChatService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  FirebaseDatabase get _db {
    final override = AuthService.customDatabaseUrl.trim();
    if (override.isNotEmpty) {
      return FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: override,
      );
    }
    return FirebaseDatabase.instance;
  }

  // Ganti nilai di bawah ini dengan UID atau Email akun khusus Anda (pemilik pemberitahuan server).
  // Jika masih kosong (''), seluruh akun login sementara diizinkan hingga Anda mengisi UID/Email Anda.
  static const String serverNoticeOwnerUid = '';
  static const String serverNoticeOwnerEmail = '';

  static const int statusTtlMs = 24 * 60 * 60 * 1000; // 24 jam dalam milidetik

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

  String _friendlyDbError(Object e) {
    final raw = e.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('not found') || lower.contains('404') || lower.contains('database')) {
      return 'Firebase Realtime Database tidak ditemukan/belum aktif. Pastikan Realtime Database sudah dibuat di Firebase Console & google-services.json memuat firebase_url yang sesuai.';
    }
    if (lower.contains('permission_denied') || lower.contains('permission denied')) {
      return 'Akses Firebase Database ditolak (Permission Denied). Periksa Rules Realtime Database Anda.';
    }
    return raw.replaceFirst('Exception: ', '');
  }

  String buildChatId(String uidA, String uidB) {
    final sorted = [uidA, uidB]..sort();
    return '${sorted[0]}_${sorted[1]}';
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

  Future<Map<String, dynamic>?> findUserByPin(String pin) async {
    final cleanPin = pin.trim().toUpperCase();
    if (cleanPin.isEmpty) return null;

    try {
      final snap = await _usersRef.orderByChild('pin').equalTo(cleanPin).get();
      if (snap.exists && snap.value != null) {
        final raw = Map<dynamic, dynamic>.from(snap.value as Map);
        final firstEntry = raw.entries.first;
        final data = Map<String, dynamic>.from(firstEntry.value as Map);
        data['uid'] = firstEntry.key.toString();
        return data;
      }
    } catch (_) {
      // Fallback jika .indexOn: ["pin"] belum diatur di Firebase Rules
    }

    try {
      final allSnap = await _usersRef.get();
      if (!allSnap.exists || allSnap.value == null) return null;
      final raw = Map<dynamic, dynamic>.from(allSnap.value as Map);
      for (final entry in raw.entries) {
        if (entry.value is Map) {
          final data = Map<String, dynamic>.from(entry.value as Map);
          final userPin = (data['pin'] ?? '').toString().trim().toUpperCase();
          if (userPin == cleanPin) {
            data['uid'] = entry.key.toString();
            return data;
          }
        }
      }
      return null;
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<String> addContactByPin(String pin) async {
    if (currentUid.isEmpty) {
      throw Exception('Anda belum login ke akun tau.');
    }
    final cleanPin = pin.trim().toUpperCase();
    if (cleanPin.isEmpty) {
      throw Exception('PIN tidak boleh kosong.');
    }
    try {
      final target = await findUserByPin(cleanPin);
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

      final existingSnap = await _contactsRef.child(targetUid).get();
      if (existingSnap.exists) {
        return 'already_friends';
      }

      final reqSnap = await _contactRequestsRef.child(targetUid).child(currentUid).get();
      if (reqSnap.exists && reqSnap.value is Map) {
        final reqData = Map<dynamic, dynamic>.from(reqSnap.value as Map);
        if ((reqData['status'] ?? 'pending').toString() == 'pending') {
          return 'already_sent';
        }
      }

      final me = await _getCurrentUserProfile();
      final myName = (me?['name'] ?? _auth.currentUser?.displayName ?? _auth.currentUser?.email ?? 'Pengguna tau').toString().trim();
      final myPin = (me?['pin'] ?? '').toString().trim().toUpperCase();
      final myStatus = (me?['statusMessage'] ?? 'Tersedia di tau').toString();
      final myPhoto = (me?['photoBase64'] ?? '').toString();

      await _contactRequestsRef.child(targetUid).child(currentUid).set({
        'requesterUid': currentUid,
        'requesterPin': myPin,
        'requesterName': myName.isEmpty ? 'Pengguna tau' : myName,
        'requesterStatus': myStatus,
        'requesterPhotoBase64': myPhoto,
        'targetUid': targetUid,
        'targetPin': (target['pin'] ?? cleanPin).toString().trim().toUpperCase(),
        'targetName': (target['name'] ?? 'Pengguna tau').toString(),
        'targetStatus': (target['statusMessage'] ?? 'Tersedia di tau').toString(),
        'targetPhotoBase64': (target['photoBase64'] ?? '').toString(),
        'status': 'pending',
        'requestedAt': ServerValue.timestamp,
      });

      return 'sent';
    } catch (e) {
      throw Exception(_friendlyDbError(e));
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
        final status = (item['status'] ?? 'pending').toString();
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
      if (!reqSnap.exists || reqSnap.value == null) {
        await _contactRequestsRef.child(currentUid).child(cleanReqUid).remove();
        return;
      }

      final reqData = Map<dynamic, dynamic>.from(reqSnap.value as Map);

      if (!accept) {
        await _contactRequestsRef.child(currentUid).child(cleanReqUid).remove();
        return;
      }

      final me = await _getCurrentUserProfile();
      final myPin = (me?['pin'] ?? reqData['targetPin'] ?? '').toString().trim().toUpperCase();
      final myName = (me?['name'] ?? reqData['targetName'] ?? _auth.currentUser?.email ?? 'Pengguna tau').toString();
      final myStatus = (me?['statusMessage'] ?? reqData['targetStatus'] ?? 'Tersedia di tau').toString();
      final myPhoto = (me?['photoBase64'] ?? reqData['targetPhotoBase64'] ?? '').toString();

      final reqPin = (reqData['requesterPin'] ?? '').toString().trim().toUpperCase();
      final reqName = (reqData['requesterName'] ?? 'Pengguna tau').toString();
      final reqStatus = (reqData['requesterStatus'] ?? 'Tersedia di tau').toString();
      final reqPhoto = (reqData['requesterPhotoBase64'] ?? '').toString();

      await _db.ref().update({
        'contacts/$currentUid/$cleanReqUid': {
          'uid': cleanReqUid,
          'pin': reqPin,
          'name': reqName,
          'statusMessage': reqStatus,
          'photoBase64': reqPhoto,
          'addedAt': ServerValue.timestamp,
        },
        'contacts/$cleanReqUid/$currentUid': {
          'uid': currentUid,
          'pin': myPin,
          'name': myName,
          'statusMessage': myStatus,
          'photoBase64': myPhoto,
          'addedAt': ServerValue.timestamp,
        },
        'contact_requests/$currentUid/$cleanReqUid': null,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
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
      return raw.entries.map((e) {
        final item = Map<String, dynamic>.from(e.value as Map);
        item['uid'] = e.key.toString();
        return item;
      }).toList();
    });
  }

  // Pesan media (foto/video) TIDAK mengunggah file ke server/cloud:
  // File tetap di HP pengirim (senderLocalPath) dan metadata/sinyal transfer dikirim ringan via Realtime DB,
  // lalu saat diunduh oleh penerima akan disimpan langsung ke penyimpanan lokal HP penerima.
  Future<void> sendMessage({
    required String peerUid,
    required String text,
    bool isPing = false,
    String? audioBase64,
    int? audioDurationSec,
    String? replyToStatusId,
    String? replyToStatusContent,
    String? replyToStatusAuthor,
    String? replyToStatusMood,
    String? mediaType, // 'image' atau 'video'
    String? mediaName,
    String? senderLocalPath,
    int? mediaSizeBytes,
    String? mediaThumbBase64,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    final cleanPeerUid = peerUid.trim();
    if (cleanPeerUid.isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final chatId = buildChatId(currentUid, cleanPeerUid);
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final isVoice = audioBase64 != null && audioBase64.isNotEmpty;
    final cleanMediaType = (mediaType ?? '').trim().toLowerCase();
    final isMedia = cleanMediaType == 'image' || cleanMediaType == 'video';
    final hasStatusRef = replyToStatusId != null && replyToStatusId.trim().isNotEmpty;

    final cleanFileName = (mediaName ?? '').trim();
    final defaultMediaLabel = cleanMediaType == 'video'
        ? (cleanFileName.isNotEmpty ? 'Video: $cleanFileName' : 'Video (lokal di HP pengirim)')
        : (cleanFileName.isNotEmpty ? 'Foto: $cleanFileName' : 'Foto (lokal di HP pengirim)');

    final bodyText = isPing
        ? 'PING!!!'
        : (isVoice
            ? 'Pesan suara (${audioDurationSec ?? 1}s)'
            : (isMedia
                ? (text.trim().isNotEmpty ? text.trim() : defaultMediaLabel)
                : text.trim()));

    if (bodyText.isEmpty) return;

    final payload = <String, dynamic>{
      'senderUid': currentUid,
      'receiverUid': cleanPeerUid,
      'participants': {
        currentUid: true,
        cleanPeerUid: true,
      },
      'type': isVoice
          ? 'voice'
          : (isPing
              ? 'ping'
              : (isMedia
                  ? cleanMediaType
                  : (hasStatusRef ? 'status_comment' : 'text'))),
      'text': bodyText,
      'audioBase64': audioBase64 ?? '',
      'audioDurationSec': audioDurationSec ?? 0,
      'isPing': isPing,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    };

    if (isMedia) {
      payload['mediaType'] = cleanMediaType;
      payload['mediaName'] = cleanFileName.isNotEmpty ? cleanFileName : 'media_${msgRef.key}';
      payload['senderLocalPath'] = (senderLocalPath ?? '').trim();
      payload['mediaSizeBytes'] = mediaSizeBytes ?? 0;
      payload['mediaThumbBase64'] = (mediaThumbBase64 ?? '').trim();
      payload['hostedOnServer'] = false;
      payload['directDeviceTransfer'] = true;
    }

    if (hasStatusRef) {
      payload['replyToStatusId'] = replyToStatusId.trim();
      payload['replyToStatusContent'] = (replyToStatusContent ?? '').trim();
      payload['replyToStatusAuthor'] = (replyToStatusAuthor ?? '').trim();
      payload['replyToStatusMood'] = (replyToStatusMood ?? '').trim();
    }

    try {
      await msgRef.set(payload);
      await _chatsRef.child(chatId).child('meta').set({
        'lastMessage': isMedia ? defaultMediaLabel : bodyText,
        'lastSenderUid': currentUid,
        'participants': {
          currentUid: true,
          cleanPeerUid: true,
        },
        'updatedAt': ServerValue.timestamp,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<void> commentOnStatus({
    required String targetUid,
    required String commentText,
    required String statusId,
    required String statusContent,
    required String statusAuthor,
    String statusMood = '',
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    final cleanPeerUid = targetUid.trim();
    final cleanComment = commentText.trim();
    if (cleanPeerUid.isEmpty) {
      throw Exception('UID pemilik status tidak valid.');
    }
    if (cleanPeerUid == currentUid) {
      throw Exception('Tidak dapat mengomentari status sendiri ke chat pribadi.');
    }
    if (cleanComment.isEmpty) {
      throw Exception('Komentar tidak boleh kosong.');
    }

    try {
      await sendMessage(
        peerUid: cleanPeerUid,
        text: cleanComment,
        replyToStatusId: statusId,
        replyToStatusContent: statusContent,
        replyToStatusAuthor: statusAuthor,
        replyToStatusMood: statusMood,
      );
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Stream<List<Map<String, dynamic>>> streamMessages(String peerUid) {
    if (currentUid.isEmpty) return const Stream.empty();
    final cleanPeerUid = peerUid.trim();
    if (cleanPeerUid.isEmpty) return const Stream.empty();
    final chatId = buildChatId(currentUid, cleanPeerUid);
    return _chatsRef.child(chatId).child('messages').onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = raw.entries.map((e) {
        final item = Map<String, dynamic>.from(e.value as Map);
        item['id'] = e.key.toString();
        return item;
      }).toList();
      list.sort((a, b) {
        final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
        final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
        return ta.compareTo(tb);
      });
      return list;
    });
  }

  Future<void> markMessageRead(String peerUid, String messageId) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    final cleanPeerUid = peerUid.trim();
    if (cleanPeerUid.isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final chatId = buildChatId(currentUid, cleanPeerUid);
    try {
      await _chatsRef.child(chatId).child('messages').child(messageId).update({
        'status': 'R',
      });
    } catch (_) {}
  }

  // --- CALL SIGNALING (VOICE CALL & VIDEO CALL) ---
  Future<String> startCall({
    required String peerUid,
    required String peerName,
    required String callType, // 'audio' atau 'video'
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

  // --- FITUR GROUP ---
  Future<void> createGroup({
    required String name,
    required String description,
    List<String> memberUids = const [],
    String photoBase64 = '',
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('Nama grup tidak boleh kosong.');
    }
    final groupRef = _groupsRef.push();
    final membersMap = <String, bool>{currentUid: true};
    for (final uid in memberUids) {
      final cleanUid = uid.trim();
      if (cleanUid.isNotEmpty) membersMap[cleanUid] = true;
    }
    try {
      await groupRef.set({
        'name': cleanName,
        'description': description.trim().isEmpty ? 'Grup diskusi tau' : description.trim(),
        'photoBase64': photoBase64,
        'ownerUid': currentUid,
        'members': membersMap,
        'lastMessage': 'Grup dibuat',
        'updatedAt': ServerValue.timestamp,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<void> updateGroupPhoto({
    required String groupId,
    required String photoBase64,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanGroupId = groupId.trim();
    if (cleanGroupId.isEmpty) {
      throw Exception('ID grup tidak valid.');
    }
    try {
      await _groupsRef.child(cleanGroupId).update({
        'photoBase64': photoBase64,
        'updatedAt': ServerValue.timestamp,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<void> updateGroupName({
    required String groupId,
    required String newName,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanGroupId = groupId.trim();
    final cleanName = newName.trim();
    if (cleanGroupId.isEmpty) {
      throw Exception('ID grup tidak valid.');
    }
    if (cleanName.isEmpty) {
      throw Exception('Nama grup tidak boleh kosong.');
    }
    try {
      await _groupsRef.child(cleanGroupId).update({
        'name': cleanName,
        'updatedAt': ServerValue.timestamp,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<void> deleteGroup(String groupId) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanGroupId = groupId.trim();
    if (cleanGroupId.isEmpty) {
      throw Exception('ID grup tidak valid.');
    }
    try {
      await _db.ref().update({
        'groups/$cleanGroupId': null,
        'group_messages/$cleanGroupId': null,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<void> addMembersToGroup({
    required String groupId,
    required List<String> memberUids,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanGroupId = groupId.trim();
    if (cleanGroupId.isEmpty) {
      throw Exception('ID grup tidak valid.');
    }
    final validUids = memberUids
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (validUids.isEmpty) return;

    try {
      final updates = <String, dynamic>{};
      for (final uid in validUids) {
        updates['groups/$cleanGroupId/members/$uid'] = true;
      }
      updates['groups/$cleanGroupId/updatedAt'] = ServerValue.timestamp;
      await _db.ref().update(updates);
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Stream<Set<String>> streamGroupMemberUids(String groupId) {
    if (groupId.trim().isEmpty) return Stream.value(<String>{});
    return _groupsRef.child(groupId.trim()).child('members').onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) {
        return <String>{};
      }
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final uids = <String>{};
      raw.forEach((key, val) {
        if (val == true) {
          final uid = key.toString().trim();
          if (uid.isNotEmpty) uids.add(uid);
        }
      });
      return uids;
    });
  }

  Stream<Map<String, dynamic>?> streamGroupDetail(String groupId) {
    if (groupId.trim().isEmpty) return Stream.value(null);
    return _groupsRef.child(groupId.trim()).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return null;
      if (event.snapshot.value is! Map) return null;
      final item = Map<String, dynamic>.from(event.snapshot.value as Map);
      item['id'] = groupId.trim();
      return item;
    });
  }

  Stream<List<Map<String, dynamic>>> streamGroups({bool onlyMyGroups = true}) {
    final myUid = currentUid;
    return _groupsRef.onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final result = <Map<String, dynamic>>[];

      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final item = Map<String, dynamic>.from(entry.value as Map);
        item['id'] = entry.key.toString();

        final membersRaw = item['members'];
        final memberUids = <String>{};
        if (membersRaw is Map) {
          membersRaw.forEach((k, v) {
            if (v == true) memberUids.add(k.toString().trim());
          });
        }

        if (onlyMyGroups && myUid.isNotEmpty) {
          final ownerUid = (item['ownerUid'] ?? '').toString().trim();
          if (!memberUids.contains(myUid) && ownerUid != myUid) {
            continue;
          }
        }

        result.add(item);
      }

      result.sort((a, b) {
        final ta = (a['updatedAt'] is int) ? a['updatedAt'] as int : 0;
        final tb = (b['updatedAt'] is int) ? b['updatedAt'] as int : 0;
        return tb.compareTo(ta);
      });
      return result;
    });
  }

  Future<void> sendGroupMessage({
    required String groupId,
    required String senderName,
    required String text,
    bool isPing = false,
    String? mediaType,
    String? mediaName,
    String? senderLocalPath,
    int? mediaSizeBytes,
    String? mediaThumbBase64,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanGroupId = groupId.trim();
    if (cleanGroupId.isEmpty) {
      throw Exception('ID grup tidak valid.');
    }
    final cleanMediaType = (mediaType ?? '').trim().toLowerCase();
    final isMedia = cleanMediaType == 'image' || cleanMediaType == 'video';
    final cleanFileName = (mediaName ?? '').trim();
    final defaultMediaLabel = cleanMediaType == 'video'
        ? (cleanFileName.isNotEmpty ? 'Video: $cleanFileName' : 'Video (lokal di HP pengirim)')
        : (cleanFileName.isNotEmpty ? 'Foto: $cleanFileName' : 'Foto (lokal di HP pengirim)');

    final body = isPing
        ? 'PING!!!'
        : (isMedia
            ? (text.trim().isNotEmpty ? text.trim() : defaultMediaLabel)
            : text.trim());
    if (body.isEmpty) return;

    try {
      final msgRef = _groupMessagesRef.child(cleanGroupId).push();
      final payload = <String, dynamic>{
        'senderUid': currentUid,
        'senderName': senderName,
        'type': isPing ? 'ping' : (isMedia ? cleanMediaType : 'text'),
        'text': body,
        'isPing': isPing,
        'status': 'D',
        'timestamp': ServerValue.timestamp,
      };
      if (isMedia) {
        payload['mediaType'] = cleanMediaType;
        payload['mediaName'] = cleanFileName.isNotEmpty ? cleanFileName : 'media_${msgRef.key}';
        payload['senderLocalPath'] = (senderLocalPath ?? '').trim();
        payload['mediaSizeBytes'] = mediaSizeBytes ?? 0;
        payload['mediaThumbBase64'] = (mediaThumbBase64 ?? '').trim();
        payload['hostedOnServer'] = false;
        payload['directDeviceTransfer'] = true;
      }
      await msgRef.set(payload);
      await _groupsRef.child(cleanGroupId).update({
        'lastMessage': '$senderName: ${isMedia ? defaultMediaLabel : body}',
        'updatedAt': ServerValue.timestamp,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Stream<List<Map<String, dynamic>>> streamGroupMessages(String groupId) {
    if (groupId.trim().isEmpty) return const Stream.empty();
    return _groupMessagesRef.child(groupId.trim()).onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final list = raw.entries.map((e) {
        final item = Map<String, dynamic>.from(e.value as Map);
        item['id'] = e.key.toString();
        return item;
      }).toList();
      list.sort((a, b) {
        final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
        final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
        return ta.compareTo(tb);
      });
      return list;
    });
  }

  // --- FITUR STATUS (HANYA TEMAN & AKTIF 24 JAM) ---
  Future<void> postStatus({
    required String authorName,
    required String authorPin,
    required String content,
    String mood = 'Online',
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanContent = content.trim();
    if (cleanContent.isEmpty) {
      throw Exception('Isi status tidak boleh kosong.');
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final stRef = _statusesRef.push();
    try {
      await stRef.set({
        'uid': currentUid,
        'authorName': authorName,
        'authorPin': authorPin,
        'content': cleanContent,
        'mood': mood,
        'timestamp': ServerValue.timestamp,
        'expiresAt': nowMs + statusTtlMs,
      });
      await _usersRef.child(currentUid).update({
        'statusMessage': cleanContent,
      });
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Future<void> deleteStatus(String statusId, {String? authorUid}) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanId = statusId.trim();
    if (cleanId.isEmpty) {
      throw Exception('ID status tidak valid.');
    }
    if (authorUid != null && authorUid.trim().isNotEmpty && authorUid.trim() != currentUid) {
      throw Exception('Hanya pemilik status yang dapat menghapus status ini.');
    }
    try {
      await _statusesRef.child(cleanId).remove();
    } catch (e) {
      throw Exception(_friendlyDbError(e));
    }
  }

  Stream<List<Map<String, dynamic>>> streamStatuses() {
    if (currentUid.isEmpty) return const Stream.empty();

    late StreamController<List<Map<String, dynamic>>> controller;
    StreamSubscription<DatabaseEvent>? contactsSub;
    StreamSubscription<DatabaseEvent>? statusSub;

    Set<String> allowedUids = {currentUid};
    Map<dynamic, dynamic>? latestRawStatuses;

    void emitFiltered() {
      if (controller.isClosed) return;
      if (latestRawStatuses == null || latestRawStatuses!.isEmpty) {
        controller.add([]);
        return;
      }

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final list = <Map<String, dynamic>>[];

      for (final entry in latestRawStatuses!.entries) {
        if (entry.value is! Map) continue;
        final item = Map<String, dynamic>.from(entry.value as Map);
        final statusId = entry.key.toString();
        item['id'] = statusId;

        final authorUid = (item['uid'] ?? '').toString().trim();
        final ts = (item['timestamp'] is int) ? item['timestamp'] as int : 0;
        final expiresAt = (item['expiresAt'] is int)
            ? item['expiresAt'] as int
            : (ts > 0 ? ts + statusTtlMs : 0);

        final isExpired = (expiresAt > 0 && nowMs >= expiresAt) ||
            (ts > 0 && (nowMs - ts) >= statusTtlMs);

        if (isExpired) {
          if (authorUid == currentUid) {
            _statusesRef.child(statusId).remove().catchError((_) {});
          }
          continue;
        }

        if (authorUid.isEmpty || !allowedUids.contains(authorUid)) {
          continue;
        }

        list.add(item);
      }

      list.sort((a, b) {
        final ta = (a['timestamp'] is int) ? a['timestamp'] as int : 0;
        final tb = (b['timestamp'] is int) ? b['timestamp'] as int : 0;
        return tb.compareTo(ta);
      });

      controller.add(list);
    }

    controller = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        contactsSub = _contactsRef.onValue.listen((event) {
          final nextSet = <String>{currentUid};
          if (event.snapshot.exists && event.snapshot.value is Map) {
            final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
            for (final key in raw.keys) {
              final uidStr = key.toString().trim();
              if (uidStr.isNotEmpty) nextSet.add(uidStr);
            }
          }
          allowedUids = nextSet;
          emitFiltered();
        }, onError: (_) {
          emitFiltered();
        });

        statusSub = _statusesRef.onValue.listen((event) {
          if (!event.snapshot.exists || event.snapshot.value == null) {
            latestRawStatuses = {};
          } else if (event.snapshot.value is Map) {
            latestRawStatuses = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          } else {
            latestRawStatuses = {};
          }
          emitFiltered();
        }, onError: (err) {
          if (!controller.isClosed) controller.addError(err);
        });
      },
      onCancel: () async {
        await contactsSub?.cancel();
        await statusSub?.cancel();
      },
    );

    return controller.stream;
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

  Future<void> deleteChat(String peerUid) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif.');
    }
    final cleanPeerUid = peerUid.trim();
    if (cleanPeerUid.isEmpty) {
      throw Exception('UID tujuan chat tidak valid.');
    }
    final chatId = buildChatId(currentUid, cleanPeerUid);
    await _chatsRef.child(chatId).remove();
  }
}
