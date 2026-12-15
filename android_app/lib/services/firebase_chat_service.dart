import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

class FirebaseChatService {
  final FirebaseDatabase _db = FirebaseDatabase.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

// Ganti nilai di bawah ini dengan UID atau Email akun khusus Anda (pemilik pemberitahuan server).
  // Jika masih kosong (''), seluruh akun login sementara diizinkan hingga Anda mengisi UID/Email Anda.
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
  DatabaseReference get _chatsRef => _db.ref('chats');
  DatabaseReference get _groupsRef => _db.ref('groups');
  DatabaseReference get _groupMessagesRef => _db.ref('group_messages');
  DatabaseReference get _statusesRef => _db.ref('statuses');
  DatabaseReference get _callsRef => _db.ref('calls');

  String buildChatId(String uidA, String uidB) {
    final sorted = [uidA, uidB]..sort();
    return '${sorted[0]}_${sorted[1]}';
  }

  Future<Map<String, dynamic>?> findUserByPin(String pin) async {
    final cleanPin = pin.trim().toUpperCase();
    final snap = await _usersRef.orderByChild('pin').equalTo(cleanPin).get();
    if (!snap.exists || snap.value == null) return null;
    final raw = Map<dynamic, dynamic>.from(snap.value as Map);
    final firstEntry = raw.entries.first;
    final data = Map<String, dynamic>.from(firstEntry.value as Map);
    data['uid'] = firstEntry.key.toString();
    return data;
  }

  Future<void> addContactByPin(String pin) async {
    if (currentUid.isEmpty) {
      throw Exception('Anda belum login ke akun tau.');
    }
    final cleanPin = pin.trim().toUpperCase();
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
    await _contactsRef.child(targetUid).set({
      'uid': targetUid,
      'pin': target['pin'] ?? cleanPin,
      'name': target['name'] ?? 'Pengguna tau',
      'statusMessage': target['statusMessage'] ?? 'Tersedia di tau',
      'photoBase64': target['photoBase64'] ?? '',
      'addedAt': ServerValue.timestamp,
    });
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

  Future<void> sendMessage({
    required String peerUid,
    required String text,
    bool isPing = false,
    String? audioBase64,
    int? audioDurationSec,
  }) async {
    if (currentUid.isEmpty) {
      throw Exception('Sesi login tidak aktif. Silakan login ulang.');
    }
    if (peerUid.trim().isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final chatId = buildChatId(currentUid, peerUid.trim());
    final msgRef = _chatsRef.child(chatId).child('messages').push();
    final isVoice = audioBase64 != null && audioBase64.isNotEmpty;
    final bodyText = isPing
        ? 'PING!!!'
        : (isVoice ? 'Pesan suara (${audioDurationSec ?? 1}s)' : text.trim());

    await msgRef.set({
      'senderUid': currentUid,
      'receiverUid': peerUid,
      'type': isVoice ? 'voice' : (isPing ? 'ping' : 'text'),
      'text': bodyText,
      'audioBase64': audioBase64 ?? '',
      'audioDurationSec': audioDurationSec ?? 0,
      'isPing': isPing,
      'status': 'D',
      'timestamp': ServerValue.timestamp,
    });
    await _chatsRef.child(chatId).child('meta').set({
      'lastMessage': bodyText,
      'lastSenderUid': currentUid,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Stream<List<Map<String, dynamic>>> streamMessages(String peerUid) {
    if (currentUid.isEmpty) return const Stream.empty();
    final chatId = buildChatId(currentUid, peerUid);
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
    if (peerUid.trim().isEmpty) {
      throw Exception('UID tujuan chat kosong.');
    }
    final chatId = buildChatId(currentUid, peerUid.trim());
    await _chatsRef.child(chatId).child('messages').child(messageId).update({
      'status': 'R',
    });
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
  }) async {
    if (currentUid.isEmpty) return;
    final groupRef = _groupsRef.push();
    final membersMap = <String, bool>{currentUid: true};
    for (final uid in memberUids) {
      if (uid.isNotEmpty) membersMap[uid] = true;
    }
    await groupRef.set({
      'name': name.trim(),
      'description': description.trim().isEmpty ? 'Grup diskusi tau' : description.trim(),
      'ownerUid': currentUid,
      'members': membersMap,
      'lastMessage': 'Grup dibuat',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Stream<List<Map<String, dynamic>>> streamGroups() {
    return _groupsRef.onValue.map((event) {
      if (!event.snapshot.exists || event.snapshot.value == null) return [];
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      return raw.entries.map((e) {
        final item = Map<String, dynamic>.from(e.value as Map);
        item['id'] = e.key.toString();
        return item;
      }).toList();
    });
  }

  Future<void> sendGroupMessage({
    required String groupId,
    required String senderName,
    required String text,
    bool isPing = false,
  }) async {
    if (currentUid.isEmpty) return;
    final body = isPing ? 'PING!!!' : text.trim();
    final msgRef = _groupMessagesRef.child(groupId).push();
    await msgRef.set({
      'senderUid': currentUid,
      'senderName': senderName,
      'text': body,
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

  // --- FITUR STATUS ---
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
      'mood': mood,
      'timestamp': ServerValue.timestamp,
    });
    await _usersRef.child(currentUid).update({
      'statusMessage': content.trim(),
    });
  }

  Stream<List<Map<String, dynamic>>> streamStatuses() {
    return _statusesRef.onValue.map((event) {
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
