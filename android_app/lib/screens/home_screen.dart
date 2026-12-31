import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../services/firebase_chat_service.dart';
import '../services/local_store_service.dart';
import '../services/sound_service.dart';
import '../services/tau_notification_service.dart';
import '../widgets/chat_list_tab.dart';
import '../widgets/tau_bubble_avatar.dart';
import 'call_screen.dart';
import 'chat_detail_screen.dart';
import 'contact_request_confirm_helper.dart';
import 'group_chat_screen.dart';
import 'pin_barcode_screen.dart';
import 'tau_contact_list_screen.dart';
import 'tau_status_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final AuthService _authService = AuthService();
  final SoundService _soundService = SoundService();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _groupSearchCtrl = TextEditingController();
  String _groupSearchQuery = '';
  final TextEditingController _contactSearchCtrl = TextEditingController();
  String _contactSearchQuery = '';
  List<Map<String, dynamic>> _offlineContactsCache = const [];

  int _selectedIndex = 0;
  String _myName = 'Pengguna tau';
  String _myPin = 'TAU000001';
  String _myStatus = 'Aktif di tau';
  String _myPhotoBase64 = '';
  StreamSubscription<DatabaseEvent>? _callSub;
  StreamSubscription<List<Map<String, dynamic>>>? _reqNotifySub;
  StreamSubscription<String>? _notifTapSub;
  final Map<String, StreamSubscription<DatabaseEvent>> _peerChatSubs = {};
  final Map<String, Set<String>> _seenChatMsgIdsByPeer = {};
  final Set<String> _seededChatPeers = {};
  final Set<String> _seenIncomingRequestUids = {};
  bool _reqSeeded = false;
  String? _lastPromptedCallId;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _listenIncomingCalls();
    _initNotificationListeners();
  }

  void _initNotificationListeners() {
    unawaited(TauNotificationService.instance.init());

    _notifTapSub = tauNotificationTapCtrl.stream.listen((payload) {
      if (!mounted) return;
      if (payload.startsWith('request|')) {
        setState(() => _selectedIndex = 3);
      } else {
        setState(() => _selectedIndex = 0);
      }
    });

    _reqNotifySub = _chatService.streamIncomingContactRequests().listen((requests) {
      if (!mounted) return;
      final currentUids = requests
          .map((r) => (r['requesterUid'] ?? '').toString().trim())
          .where((u) => u.isNotEmpty)
          .toSet();

      if (!_reqSeeded) {
        _seenIncomingRequestUids.addAll(currentUids);
        _reqSeeded = true;
        return;
      }

      for (final req in requests) {
        final reqUid = (req['requesterUid'] ?? '').toString().trim();
        if (reqUid.isEmpty || _seenIncomingRequestUids.contains(reqUid)) continue;
        _seenIncomingRequestUids.add(reqUid);

        final reqName = (req['requesterName'] ?? 'Pengguna tau').toString();
        final reqPin = (req['requesterPin'] ?? '').toString();
        final uniqueKey = 'req:$reqUid';
        if (!FirebaseChatService.canPlayNotificationForMessage(uniqueKey)) continue;

        unawaited(_soundService.playChatNotification(isPing: false));
        unawaited(
          TauNotificationService.instance.showMessageNotification(
            senderName: 'Permintaan PIN • $reqName',
            messageText: reqPin.isNotEmpty
                ? '$reqName (PIN: $reqPin) ingin menambahkan Anda.'
                : '$reqName ingin menambahkan Anda lewat PIN.',
            senderPin: reqPin,
          ),
        );
      }
    });

    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (myUid != null && myUid.isNotEmpty) {
      unawaited(_attachBackgroundChatListeners(myUid));
    }
  }

  Future<void> _attachBackgroundChatListeners(String myUid) async {
    try {
      final contactsSnap = await FirebaseDatabase.instance.ref('contacts/$myUid').get();
      if (!mounted || !contactsSnap.exists || contactsSnap.value is! Map) return;
      final raw = Map<dynamic, dynamic>.from(contactsSnap.value as Map);
      for (final entry in raw.entries) {
        final peerUid = entry.key.toString().trim();
        if (peerUid.isEmpty || peerUid == myUid || _peerChatSubs.containsKey(peerUid)) continue;

        final peerMap = entry.value is Map ? Map<dynamic, dynamic>.from(entry.value as Map) : <dynamic, dynamic>{};
        final peerName = (peerMap['name'] ?? 'Kontak tau').toString();
        final peerPin = (peerMap['pin'] ?? '').toString();
        final chatId = _chatService.buildChatId(myUid, peerUid);

        final sub = FirebaseDatabase.instance
            .ref('chats/$chatId/messages')
            .onValue
            .listen((event) {
          if (!mounted || !event.snapshot.exists || event.snapshot.value is! Map) return;
          final msgMap = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          final ids = msgMap.keys.map((k) => k.toString()).where((k) => k.isNotEmpty).toSet();

          if (!_seededChatPeers.contains(peerUid)) {
            _seenChatMsgIdsByPeer[peerUid] = ids;
            _seededChatPeers.add(peerUid);
            return;
          }

          final seenSet = _seenChatMsgIdsByPeer.putIfAbsent(peerUid, () => <String>{});
          for (final mEntry in msgMap.entries) {
            final msgId = mEntry.key.toString();
            if (msgId.isEmpty || seenSet.contains(msgId) || mEntry.value is! Map) continue;
            seenSet.add(msgId);

            final mData = Map<dynamic, dynamic>.from(mEntry.value as Map);
            final senderUid = (mData['senderUid'] ?? '').toString();
            if (senderUid.isEmpty || senderUid == myUid) continue;

            final uniqueKey = '$peerUid:$msgId';
            if (!FirebaseChatService.canPlayNotificationForMessage(uniqueKey)) continue;

            final isPing = mData['isPing'] == true;
            final text = (mData['text'] ?? 'Pesan baru').toString();
            unawaited(_soundService.playChatNotification(isPing: isPing));
            unawaited(
              TauNotificationService.instance.showMessageNotification(
                senderName: peerName,
                messageText: text,
                chatId: chatId,
                senderPin: peerPin,
                isPing: isPing,
              ),
            );
          }
        });

        _peerChatSubs[peerUid] = sub;
      }
    } catch (_) {}
  }

  void _listenIncomingCalls() {
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (myUid == null) return;
    _callSub = FirebaseDatabase.instance.ref('calls').onValue.listen((event) async {
      if (!mounted || !event.snapshot.exists || event.snapshot.value == null) return;
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      for (final entry in raw.entries) {
        final data = Map<dynamic, dynamic>.from(entry.value as Map);
        final calleeUid = (data['calleeUid'] ?? '').toString();
        final status = (data['status'] ?? '').toString();
        final callId = (data['callId'] ?? entry.key).toString();
        if (calleeUid == myUid && status == 'calling' && _lastPromptedCallId != callId) {
          _lastPromptedCallId = callId;
          final callerUid = (data['callerUid'] ?? '').toString();
          final isVideo = (data['callType'] ?? 'audio').toString() == 'video';

          String callerName = 'Penelepon tau';
          String callerPin = '';
          try {
            final master = await LocalStoreService.instance.findContact(uid: callerUid);
            if (master != null && (master['name'] ?? '').toString().trim().isNotEmpty) {
              callerName = master['name'].toString().trim();
              callerPin = (master['pin'] ?? '').toString().trim();
            }
            final userSnap = await FirebaseDatabase.instance.ref('users/$callerUid').get();
            if (userSnap.exists && userSnap.value is Map) {
              final uMap = Map<dynamic, dynamic>.from(userSnap.value as Map);
              final n = (uMap['name'] ?? '').toString().trim();
              if (n.isNotEmpty && master == null) callerName = n;
              if (callerPin.isEmpty) callerPin = (uMap['pin'] ?? '').toString().trim();
            }
          } catch (_) {}

          if (!mounted) return;
          unawaited(_soundService.startCallRingtone());
          unawaited(
            TauNotificationService.instance.showCallNotification(
              callerName: callerName,
              callerPin: callerPin,
              chatId: callId,
              isMissed: false,
            ),
          );
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: Text(isVideo ? 'Video Call Masuk' : 'Telpon Masuk'),
              content: Text(
                callerPin.isNotEmpty
                    ? 'Panggilan dari $callerName (PIN: $callerPin)'
                    : 'Panggilan dari $callerName',
              ),
              actions: [
                TextButton(
                  onPressed: () async {
                    await _soundService.stopCallRingtone();
                    await _chatService.updateCallStatus(callId, 'rejected');
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('Tolak', style: TextStyle(color: Colors.redAccent)),
                ),
                ElevatedButton(
                  onPressed: () async {
                    await _soundService.stopCallRingtone();
                    await _chatService.updateCallStatus(callId, 'accepted');
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (!mounted) return;
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CallScreen(
                          peerUid: callerUid,
                          peerName: callerName,
                          peerPin: callerPin,
                          isVideo: isVideo,
                        ),
                      ),
                    );
                  },
                  child: const Text('Jawab'),
                ),
              ],
            ),
          );
          break;
        }
      }
    });
  }

  Future<void> _loadProfile() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final snap = await FirebaseDatabase.instance.ref('users/$uid').get();
    if (snap.exists && snap.value != null && mounted) {
      final data = Map<dynamic, dynamic>.from(snap.value as Map);
      setState(() {
        _myName = (data['name'] ?? _authService.currentUser?.email ?? 'Pengguna tau').toString();
        _myPin = (data['pin'] ?? 'TAU000001').toString();
        _myStatus = (data['statusMessage'] ?? 'Aktif di tau').toString();
        _myPhotoBase64 = (data['photoBase64'] ?? '').toString();
      });
    }
  }

  Future<void> _pickAndSavePhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 640,
        maxHeight: 640,
        imageQuality: 75,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      final b64 = base64Encode(bytes);
      await _chatService.updateProfilePhoto(b64);
      if (!mounted) return;
      setState(() => _myPhotoBase64 = b64);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto profil berhasil diperbarui.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengganti foto: $e')),
      );
    }
  }

  void _showChangePhotoSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0098DA)),
              title: const Text('Pilih dari Galeri'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSavePhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF27624)),
              title: const Text('Ambil Foto Kamera'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSavePhoto(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatarWidget({required String name, required String photoBase64, double radius = 20}) {
    if (photoBase64.isNotEmpty) {
      try {
        final bytes = base64Decode(photoBase64);
        return CircleAvatar(
          radius: radius,
          backgroundImage: MemoryImage(bytes),
        );
      } catch (_) {}
    }
    return TauBubbleAvatar(name: name, photoBase64: photoBase64, size: radius * 2);
  }

  void _showAddContactDialog() {
    final pinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Kontak via PIN'),
        content: TextField(
          controller: pinCtrl,
          textCapitalization: TextCapitalization.characters,
          maxLength: 9,
          decoration: const InputDecoration(
            hintText: 'Masukkan PIN di profil akun',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () async {
              final pin = pinCtrl.text.trim();
              if (pin.isEmpty) return;
              Navigator.pop(ctx);
              try {
                final statusRes = await _chatService.addContactByPin(pin);
                if (!mounted) return;
                final msg = statusRes == 'accepted'
                    ? 'Kontak sudah berteman.'
                    : 'Permintaan PIN dikirim — menunggu konfirmasi Terima / Tolak / Lewatkan.';
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                final uid = FirebaseAuth.instance.currentUser?.uid;
                if (uid != null && uid.isNotEmpty) {
                  unawaited(_attachBackgroundChatListeners(uid));
                }
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
              }
            },
            child: const Text('Tambah'),
          ),
        ],
      ),
    );
  }

  void _showCreateGroupDialog() {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Buat Grup Baru'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nama Grup', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Deskripsi Singkat', border: OutlineInputBorder())),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.createGroup(name: nameCtrl.text.trim(), description: descCtrl.text.trim());
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Grup baru berhasil dibuat.')));
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal membuat grup: $e')));
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  void _showPostStatusDialog() {
    final statusCtrl = TextEditingController(text: _myStatus);
    String selectedMood = 'Online';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Perbarui Status tau'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: statusCtrl, maxLines: 2, decoration: const InputDecoration(hintText: 'Tulis status terbaru Anda...', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: selectedMood,
                decoration: const InputDecoration(labelText: 'Mode Status', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'Online', child: Text('Online')),
                  DropdownMenuItem(value: 'Sibuk', child: Text('Sibuk')),
                  DropdownMenuItem(value: 'Di Lapangan', child: Text('Di Lapangan')),
                  DropdownMenuItem(value: 'Santai', child: Text('Santai')),
                ],
                onChanged: (val) {
                  if (val != null) setModalState(() => selectedMood = val);
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            ElevatedButton(
              onPressed: () async {
                final text = statusCtrl.text.trim();
                if (text.isEmpty) return;
                Navigator.pop(ctx);
                await _chatService.postStatus(authorName: _myName, authorPin: _myPin, content: text, mood: selectedMood);
                if (!mounted) return;
                setState(() => _myStatus = text);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Status berhasil dipublikasikan.')));
              },
              child: const Text('Kirim'),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditProfileNameDialog() {
    final nameCtrl = TextEditingController(text: _myName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti Nama Profil'),
        content: TextField(controller: nameCtrl, autofocus: true, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nama Baru', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () async {
              final nextName = nameCtrl.text.trim();
              if (nextName.isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.updateProfileName(nextName);
                if (!mounted) return;
                setState(() => _myName = nextName);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nama profil berhasil diperbarui.')));
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal mengganti nama: $e')));
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  Future<void> _openChatFromMasterContact(Map<String, dynamic> contact) async {
    final peerUid = (contact['uid'] ?? '').toString().trim();
    if (peerUid.isEmpty) return;
    await _chatService.unhideChatPeer(peerUid);
    final master = await LocalStoreService.instance.findContact(uid: peerUid);
    final resolved = <String, dynamic>{
      ...contact,
      if (master != null) ...master,
      'uid': peerUid,
    };
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatDetailScreen(
          chatService: _chatService,
          contact: resolved,
          onOpenContactProfile: (c) {
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text((c['name'] ?? 'Profil Kontak').toString()),
                content: Text(
                  'PIN: ${(c['pin'] ?? '-').toString()}\nStatus: ${(c['statusMessage'] ?? '-').toString()}',
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup')),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildChatTab() {
    return Column(
      children: [
        ContactRequestConfirmHelper.buildIncomingRequestsBanner(
          context: context,
          chatService: _chatService,
        ),
        Expanded(
          child: ChatListTab(
            chatService: _chatService,
            onOpenChat: _openChatFromMasterContact,
          ),
        ),
      ],
    );
  }

  Widget _buildGroupTab() {
    final isDark = appThemeService.isDarkMode;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _groupSearchCtrl,
            decoration: InputDecoration(
              hintText: 'Cari grup...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _groupSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _groupSearchCtrl.clear();
                        setState(() => _groupSearchQuery = '');
                      },
                    )
                  : null,
              isDense: true,
              filled: true,
              fillColor: isDark ? const Color(0xFF161C24) : const Color(0xFFF1F5F9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (val) => setState(() => _groupSearchQuery = val.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _chatService.streamGroups(),
            builder: (context, snapshot) {
              final allGroups = snapshot.data ?? [];
              final groups = _groupSearchQuery.isEmpty
                  ? allGroups
                  : allGroups.where((g) {
                      final name = (g['name'] ?? '').toString().toLowerCase();
                      final lastMsg = (g['lastMessage'] ?? '').toString().toLowerCase();
                      return name.contains(_groupSearchQuery) || lastMsg.contains(_groupSearchQuery);
                    }).toList();

              if (groups.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _groupSearchQuery.isEmpty
                            ? 'Anda belum terdaftar sebagai anggota grup manapun.'
                            : 'Tidak ada grup yang cocok.',
                      ),
                      if (_groupSearchQuery.isEmpty) ...[
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: _showCreateGroupDialog,
                          icon: const Icon(Icons.group_add_rounded),
                          label: const Text('Buat Grup'),
                        ),
                      ],
                    ],
                  ),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: groups.length,
                itemBuilder: (context, index) {
                  final g = groups[index];
                  final gId = (g['id'] ?? '').toString();
                  final gName = (g['name'] ?? 'Grup tau').toString();
                  final gPhotoB64 = (g['photoBase64'] ?? '').toString();
                  final lastMsg = (g['lastMessage'] ?? 'Belum ada pesan').toString();
                  final isAdmin = _chatService.isGroupAdminMap(g, _chatService.currentUid);

                  Widget groupAvatar;
                  if (gPhotoB64.isNotEmpty) {
                    try {
                      groupAvatar = TauBubbleAvatar(name: gName, photoBase64: gPhotoB64, size: 46, bubbleColor: const Color(0xFFF27624));
                    } catch (_) {
                      groupAvatar = TauBubbleAvatar(name: gName, photoBase64: '', size: 46, bubbleColor: const Color(0xFFF27624), fallbackIcon: const Icon(Icons.groups_2_rounded, color: Colors.white));
                    }
                  } else {
                    groupAvatar = TauBubbleAvatar(name: gName, photoBase64: '', size: 46, bubbleColor: const Color(0xFFF27624), fallbackIcon: const Icon(Icons.groups_2_rounded, color: Colors.white));
                  }

                  return ListTile(
                    leading: groupAvatar,
                    title: Row(
                      children: [
                        Flexible(child: Text(gName, style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                        if (isAdmin) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0098DA).withOpacity(0.16),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: const Color(0xFF0098DA)),
                            ),
                            child: const Text('Admin', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF0098DA))),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(lastMsg, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => GroupChatScreen(groupId: gId, groupName: gName, myName: _myName)),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildStatusTab() {
    final isDark = appThemeService.isDarkMode;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: StreamBuilder<Map<String, dynamic>?>(
            stream: _chatService.streamServerNotice(),
            builder: (context, snapshot) {
              final notice = snapshot.data;
              if (notice == null) return const SizedBox.shrink();
              final badge = (notice['badge'] ?? 'SERVER').toString();
              final title = (notice['title'] ?? 'Pemberitahuan Server').toString();
              final message = (notice['message'] ?? '').toString();
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF0098DA), width: 1.2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: const Color(0xFFF27624), borderRadius: BorderRadius.circular(6)),
                          child: Text(badge, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
                      ],
                    ),
                    if (message.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(message, style: const TextStyle(fontSize: 13)),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
        Expanded(
          child: TauStatusScreen(currentUserName: _myName, currentUserPin: _myPin, currentUserPhotoBase64: _myPhotoBase64),
        ),
      ],
    );
  }

  Widget _buildContactsTab() {
    final isDark = appThemeService.isDarkMode;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            controller: _contactSearchCtrl,
            decoration: InputDecoration(
              hintText: 'Cari kontak atau PIN...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _contactSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _contactSearchCtrl.clear();
                        setState(() => _contactSearchQuery = '');
                      },
                    )
                  : null,
              isDense: true,
              filled: true,
              fillColor: isDark ? const Color(0xFF161C24) : const Color(0xFFF1F5F9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (v) => setState(() => _contactSearchQuery = v.trim().toLowerCase()),
          ),
        ),
        ContactRequestConfirmHelper.buildIncomingRequestsBanner(context: context, chatService: _chatService),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _showAddContactDialog,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Tambah via PIN'),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: () async {
                  final res = await Navigator.push(context, MaterialPageRoute(builder: (_) => PinBarcodeScreen(pin: _myPin, displayName: _myName)));
                  if (!mounted) return;
                  final uid = FirebaseAuth.instance.currentUser?.uid;
                  if (uid != null && uid.isNotEmpty) unawaited(_attachBackgroundChatListeners(uid));
                  if (res is Map && res['added'] == true) setState(() {});
                },
                icon: const Icon(Icons.qr_code_2_rounded),
                label: const Text('Barcode/QR'),
              ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: LocalStoreService.instance.streamContactsMaster(),
            builder: (context, snap) {
              if (snap.hasData && snap.data!.isNotEmpty) {
                _offlineContactsCache = snap.data!;
                unawaited(() async {
                  try {
                    await (LocalStoreService.instance as dynamic).saveContacts(snap.data!);
                  } catch (_) {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('tau_contacts_offline_v1', jsonEncode(snap.data!));
                  }
                }());
              }
              if (_offlineContactsCache.isEmpty) {
                unawaited(SharedPreferences.getInstance().then((prefs) {
                  final raw = prefs.getString('tau_contacts_offline_v1');
                  if (raw != null && raw.isNotEmpty && mounted) {
                    try {
                      final list = (jsonDecode(raw) as List)
                          .whereType<Map>()
                          .map((e) => Map<String, dynamic>.from(e))
                          .toList();
                      if (list.isNotEmpty) {
                        setState(() => _offlineContactsCache = list);
                      }
                    } catch (_) {}
                  }
                }));
              }
              final source = (snap.data != null && snap.data!.isNotEmpty)
                  ? snap.data!
                  : _offlineContactsCache;
              final filtered = _contactSearchQuery.isEmpty
                  ? source
                  : source.where((c) {
                      final n = (c['name'] ?? '').toString().toLowerCase();
                      final p = (c['pin'] ?? '').toString().toLowerCase();
                      return n.contains(_contactSearchQuery) || p.contains(_contactSearchQuery);
                    }).toList();

              if (filtered.isEmpty) {
                return TauContactListScreen(myName: _myName, myPin: _myPin);
              }

              return ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: filtered.length,
                itemBuilder: (context, idx) {
                  final c = filtered[idx];
                  final name = (c['name'] ?? 'Kontak tau').toString().trim();
                  final pin = (c['pin'] ?? '').toString().trim();
                  final photo = (c['photoBase64'] ?? '').toString().trim();
                  return ListTile(
                    leading: TauBubbleAvatar(name: name, photoBase64: photo, size: 46),
                    title: Text(name.isEmpty ? 'Kontak tau' : name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(pin.isNotEmpty ? 'PIN: $pin' : 'Kontak tersimpan offline', style: const TextStyle(fontSize: 12)),
                    onTap: () => _openChatFromMasterContact(c),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMeTab() {
    final isDark = appThemeService.isDarkMode;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    _buildAvatarWidget(name: _myName, photoBase64: _myPhotoBase64, radius: 46),
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: const Color(0xFFF27624),
                      child: IconButton(padding: EdgeInsets.zero, icon: const Icon(Icons.camera_alt_rounded, size: 16, color: Colors.white), onPressed: _showChangePhotoSheet),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(child: Text(_myName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                    IconButton(icon: const Icon(Icons.edit_rounded, size: 18, color: Color(0xFF0098DA)), onPressed: _showEditProfileNameDialog),
                  ],
                ),
                Text('PIN tau: $_myPin', style: const TextStyle(color: Color(0xFF0098DA), fontWeight: FontWeight.w600)),
                Text(_myStatus),
                const SizedBox(height: 16),
                Container(color: Colors.white, padding: const EdgeInsets.all(8), child: QrImageView(data: 'TAU_PIN:$_myPin', size: 150)),
              ],
            ),
          ),
        ),
        Card(
          child: SwitchListTile(
            secondary: Icon(isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded, color: const Color(0xFF0098DA)),
            title: const Text('Mode Gelap / Mode Putih'),
            value: isDark,
            onChanged: (val) => appThemeService.setDarkMode(val),
          ),
        ),
        const SizedBox(height: 16),
        ElevatedButton.icon(onPressed: () async => _authService.signOut(), icon: const Icon(Icons.logout_rounded), label: const Text('Keluar Akun')),
      ],
    );
  }

  @override
  void dispose() {
    _groupSearchCtrl.dispose();
    _contactSearchCtrl.dispose();
    _callSub?.cancel();
    _reqNotifySub?.cancel();
    _notifTapSub?.cancel();
    for (final sub in _peerChatSubs.values) {
      unawaited(sub.cancel());
    }
    _peerChatSubs.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = appThemeService.isDarkMode;
    final tabs = [_buildChatTab(), _buildGroupTab(), _buildStatusTab(), _buildContactsTab(), _buildMeTab()];
    final titles = ['tau — Chat', 'tau — Group', 'tau — Status', 'tau — Kontak', 'tau — Me'];

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_selectedIndex]),
        actions: [
          IconButton(icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded), onPressed: () => appThemeService.toggleTheme()),
          if (_selectedIndex == 0 || _selectedIndex == 3)
            IconButton(icon: const Icon(Icons.person_add_alt_1_rounded), onPressed: _showAddContactDialog),
          if (_selectedIndex == 1)
            IconButton(icon: const Icon(Icons.group_add_rounded), onPressed: _showCreateGroupDialog),
          if (_selectedIndex == 2)
            IconButton(icon: const Icon(Icons.edit_note_rounded), onPressed: _showPostStatusDialog),
          if (_selectedIndex == 4)
            IconButton(icon: const Icon(Icons.camera_alt_rounded), onPressed: _showChangePhotoSheet),
        ],
      ),
      body: tabs[_selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        backgroundColor: isDark ? const Color(0xFF161C24) : Colors.white,
        selectedItemColor: const Color(0xFF0098DA),
        unselectedItemColor: isDark ? Colors.white60 : Colors.black54,
        currentIndex: _selectedIndex,
        onTap: (idx) => setState(() => _selectedIndex = idx),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.chat_bubble_outline_rounded), activeIcon: Icon(Icons.chat_bubble_rounded), label: 'Chat'),
          BottomNavigationBarItem(icon: Icon(Icons.groups_2_outlined), activeIcon: Icon(Icons.groups_2_rounded), label: 'Group'),
          BottomNavigationBarItem(icon: Icon(Icons.radio_button_checked_rounded), activeIcon: Icon(Icons.track_changes_rounded), label: 'Status'),
          BottomNavigationBarItem(icon: Icon(Icons.contacts_outlined), activeIcon: Icon(Icons.contacts_rounded), label: 'Kontak'),
          BottomNavigationBarItem(icon: Icon(Icons.account_circle_outlined), activeIcon: Icon(Icons.account_circle_rounded), label: 'Me'),
        ],
      ),
    );
  }
}
