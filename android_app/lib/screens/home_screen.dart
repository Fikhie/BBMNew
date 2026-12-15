import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';
import 'call_screen.dart';
import 'chat_screen.dart';
import 'contact_request_confirm_helper.dart';
import 'group_chat_screen.dart';
import 'pin_barcode_screen.dart';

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

  int _selectedIndex = 0;
  String _myName = 'Pengguna tau';
  String _myPin = 'TAU000001';
  String _myStatus = 'Aktif di tau';
  String _myPhotoBase64 = '';
  StreamSubscription<DatabaseEvent>? _callSub;
  StreamSubscription<DatabaseEvent>? _messageAlertSub;
  Timer? _statusExpiryTimer;
  String? _lastPromptedCallId;
  final Map<String, int> _lastAlertedMsgTsByChat = {};
  bool _initialMsgSnapshotLoaded = false;

  final Set<String> _selectedChatUids = {};
  bool _isDeletingChats = false;

  bool get _isChatSelectionMode => _selectedIndex == 0 && _selectedChatUids.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _listenIncomingCalls();
    _listenIncomingMessageAlerts();
    _chatService.cleanupExpiredStatuses();
    _statusExpiryTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _chatService.cleanupExpiredStatuses();
      if (mounted && _selectedIndex == 2) {
        setState(() {});
      }
    });
  }

  void _showInAppAlertBanner({
    required String title,
    required String body,
    Color badgeColor = const Color(0xFF0098DA),
    IconData icon = Icons.notifications_active_rounded,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1E293B),
        duration: const Duration(seconds: 4),
        content: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: badgeColor,
              child: Icon(icon, size: 17, color: Colors.white),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    body,
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _listenIncomingMessageAlerts() {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (myUid.isEmpty) return;

    _messageAlertSub = FirebaseDatabase.instance.ref('chats').onValue.listen((event) {
      if (!mounted || !event.snapshot.exists || event.snapshot.value == null || event.snapshot.value is! Map) {
        return;
      }
      final chatsMap = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      String? newestSenderName;
      String? newestText;
      bool newestIsPing = false;
      int newestTs = 0;

      for (final entry in chatsMap.entries) {
        final chatId = entry.key.toString();
        if (!chatId.contains(myUid) || entry.value is! Map) continue;
        final chatRoot = Map<dynamic, dynamic>.from(entry.value as Map);
        if (chatRoot['messages'] is! Map) continue;

        final msgsMap = Map<dynamic, dynamic>.from(chatRoot['messages'] as Map);
        int maxIncomingTs = _lastAlertedMsgTsByChat[chatId] ?? 0;
        String? foundText;
        bool foundPing = false;

        for (final mEntry in msgsMap.entries) {
          if (mEntry.value is! Map) continue;
          final msg = Map<dynamic, dynamic>.from(mEntry.value as Map);
          final senderUid = (msg['senderUid'] ?? '').toString();
          final status = (msg['status'] ?? 'D').toString().toUpperCase();
          final rawTs = msg['timestamp'];
          final ts = rawTs is int ? rawTs : (rawTs is num ? rawTs.toInt() : 0);

          if (senderUid != myUid && status != 'R' && ts > maxIncomingTs) {
            maxIncomingTs = ts;
            foundText = (msg['text'] ?? 'Pesan baru').toString();
            foundPing = msg['isPing'] == true;
          }
        }

        if (!_initialMsgSnapshotLoaded) {
          _lastAlertedMsgTsByChat[chatId] = maxIncomingTs;
        } else if (foundText != null && maxIncomingTs > (_lastAlertedMsgTsByChat[chatId] ?? 0)) {
          _lastAlertedMsgTsByChat[chatId] = maxIncomingTs;
          if (maxIncomingTs >= newestTs) {
            newestTs = maxIncomingTs;
            newestText = foundText;
            newestIsPing = foundPing;
            newestSenderName = 'Pesan Baru tau';
          }
        }
      }

      if (!_initialMsgSnapshotLoaded) {
        _initialMsgSnapshotLoaded = true;
        return;
      }

      if (newestText != null) {
        _soundService.playChatNotification(isPing: newestIsPing);
        _showInAppAlertBanner(
          title: newestIsPing ? 'PING!!! Baru Masuk' : (newestSenderName ?? 'Pesan Baru'),
          body: newestText,
          badgeColor: newestIsPing ? const Color(0xFFF27624) : const Color(0xFF0098DA),
          icon: newestIsPing ? Icons.notifications_active_rounded : Icons.chat_bubble_rounded,
        );
      }
    });
  }

  void _toggleChatSelection(String uid) {
    if (uid.trim().isEmpty || _isDeletingChats) return;
    setState(() {
      if (_selectedChatUids.contains(uid)) {
        _selectedChatUids.remove(uid);
      } else {
        _selectedChatUids.add(uid);
      }
    });
  }

  void _clearChatSelection() {
    if (_selectedChatUids.isEmpty) return;
    setState(() {
      _selectedChatUids.clear();
    });
  }

  Future<void> _deleteSelectedChats() async {
    if (_selectedChatUids.isEmpty || _isDeletingChats) return;
    final targets = _selectedChatUids.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Shortcut Chat'),
        content: Text('Hapus ${targets.length} shortcut chat terpilih dari tab Chat? (Daftar kontak tidak dihapus)'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isDeletingChats = true);
    try {
      await _chatService.deleteMultipleChats(targets);
      if (!mounted) return;
      _clearChatSelection();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${targets.length} shortcut chat dihapus (kontak tetap ada).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus shortcut chat: $e')),
      );
    } finally {
      if (mounted) setState(() => _isDeletingChats = false);
    }
  }

  void _listenIncomingCalls() {
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (myUid == null) return;
    _callSub = FirebaseDatabase.instance.ref('calls').onValue.listen((event) {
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
          final callerName = (data['callerName'] ?? callerUid).toString();
          final isVideo = (data['callType'] ?? 'audio').toString() == 'video';
          _soundService.startCallRingtone();
          _showInAppAlertBanner(
            title: isVideo ? 'Panggilan Video Call Masuk' : 'Panggilan Telpon Masuk',
            body: 'Dari $callerName — ketuk Jawab atau Tolak.',
            badgeColor: const Color(0xFFF27624),
            icon: isVideo ? Icons.videocam_rounded : Icons.call_rounded,
          );
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: Text(isVideo ? 'Video Call Masuk' : 'Telpon Masuk'),
              content: Text('Panggilan dari $callerName'),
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
                          peerPin: '',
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
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFF0098DA),
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : 'T',
        style: TextStyle(fontSize: radius * 0.75, fontWeight: FontWeight.bold, color: Colors.white),
      ),
    );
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
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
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
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(msg)),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(e.toString())),
                );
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
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nama Grup',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              decoration: const InputDecoration(
                labelText: 'Deskripsi Singkat',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.createGroup(
                  name: nameCtrl.text.trim(),
                  description: descCtrl.text.trim(),
                );
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Grup baru berhasil dibuat.')),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Gagal membuat grup: $e')),
                );
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  void _showPostStatusDialog() {
    final statusCtrl = TextEditingController();
    final customMoodCtrl = TextEditingController();
    const presetMoods = ['Online', 'Sibuk', 'Di Lapangan', 'Santai', 'Custom'];
    String selectedMood = presetMoods.contains(_myStatus) ? _myStatus : 'Online';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Update Status (24 Jam)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: statusCtrl,
                  autofocus: true,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    hintText: 'Tulis status terbaru Anda (otomatis hilang setelah 24 jam)...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: selectedMood,
                  decoration: const InputDecoration(
                    labelText: 'Mode Status',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Online', child: Text('Online')),
                    DropdownMenuItem(value: 'Sibuk', child: Text('Sibuk')),
                    DropdownMenuItem(value: 'Di Lapangan', child: Text('Di Lapangan')),
                    DropdownMenuItem(value: 'Santai', child: Text('Santai')),
                    DropdownMenuItem(value: 'Custom', child: Text('Tulis Sendiri (Custom)')),
                  ],
                  onChanged: (val) {
                    if (val != null) setModalState(() => selectedMood = val);
                  },
                ),
                if (selectedMood == 'Custom') ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: customMoodCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Mode Status Custom',
                      hintText: 'Contoh: Sedang Bertani / Menyetir / Istirahat',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              onPressed: () async {
                final text = statusCtrl.text.trim();
                if (text.isEmpty) return;
                final moodFinal = selectedMood == 'Custom'
                    ? (customMoodCtrl.text.trim().isEmpty ? 'Custom' : customMoodCtrl.text.trim())
                    : selectedMood;
                Navigator.pop(ctx);
                await _chatService.postStatus(
                  authorName: _myName,
                  authorPin: _myPin,
                  content: text,
                  mood: moodFinal,
                );
                if (!mounted) return;
                setState(() => _myStatus = text);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Status dipublikasikan (berlaku 24 jam).')),
                );
              },
              child: const Text('Kirim'),
            ),
          ],
        ),
      ),
    );
  }

  void _showStatusCommentsSheet(Map<String, dynamic> statusItem) {
    final statusId = (statusItem['id'] ?? '').toString();
    final authorName = (statusItem['authorName'] ?? 'Pengguna tau').toString();
    final content = (statusItem['content'] ?? '').toString();
    final commentCtrl = TextEditingController();
    bool sending = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: MediaQuery.of(context).viewInsets.bottom + 16,
            ),
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamStatuses(),
              builder: (context, snap) {
                final latestStatuses = snap.data ?? [];
                final matched = latestStatuses.firstWhere(
                  (s) => (s['id'] ?? '').toString() == statusId,
                  orElse: () => statusItem,
                );
                final comments = (matched['commentsList'] as List<dynamic>? ?? [])
                    .map((e) => Map<String, dynamic>.from(e as Map))
                    .toList();

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Komentar Status $authorName',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      content,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                    ),
                    const Divider(height: 18),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.35,
                      ),
                      child: comments.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Center(child: Text('Belum ada komentar. Jadilah yang pertama berkomentar.')),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: comments.length,
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (context, idx) {
                                final c = comments[idx];
                                final cAuthor = (c['authorName'] ?? 'Teman tau').toString();
                                final cText = (c['text'] ?? '').toString();
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(cAuthor, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                  subtitle: Text(cText),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: commentCtrl,
                            textInputAction: TextInputAction.send,
                            decoration: const InputDecoration(
                              hintText: 'Tulis komentar untuk status ini...',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: sending
                              ? null
                              : () async {
                                  final txt = commentCtrl.text.trim();
                                  if (txt.isEmpty) return;
                                  setSheetState(() => sending = true);
                                  try {
                                    await _chatService.addStatusComment(
                                      statusId: statusId,
                                      commentText: txt,
                                    );
                                    commentCtrl.clear();
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Gagal mengirim komentar: $e')),
                                      );
                                    }
                                  } finally {
                                    if (context.mounted) {
                                      setSheetState(() => sending = false);
                                    }
                                  }
                                },
                          child: const Text('Kirim'),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  void _showEditProfileNameDialog() {
    final nameCtrl = TextEditingController(text: _myName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti Nama Profil'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Nama Baru',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () async {
              final nextName = nameCtrl.text.trim();
              if (nextName.isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.updateProfileName(nextName);
                if (!mounted) return;
                setState(() => _myName = nextName);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Nama profil berhasil diperbarui.')),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Gagal mengganti nama: $e')),
                );
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteContact(String contactUid, String contactName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Kontak'),
        content: Text('Hapus "$contactName" dari daftar kontak? Shortcut chat tetap dipertahankan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus Kontak'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _chatService.deleteContact(contactUid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kontak "$contactName" dihapus (shortcut chat tetap ada).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus kontak: $e')),
      );
    }
  }

  Widget _buildChatTab() {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamChatShortcuts(),
      builder: (context, snapshot) {
        final chatPeers = snapshot.data ?? [];
        return Column(
          children: [
            ContactRequestConfirmHelper.buildIncomingRequestsBanner(
              context: context,
              chatService: _chatService,
            ),
            Expanded(
              child: chatPeers.isEmpty
                  ? const Center(
                      child: Text('Belum ada shortcut chat. Tambahkan kontak lewat PIN atau QR.'),
                    )
                  : ListView.separated(
                      itemCount: chatPeers.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final c = chatPeers[index];
                        final name = (c['name'] ?? 'Kontak').toString();
                        final pin = (c['pin'] ?? '').toString();
                        final peerUid = (c['uid'] ?? '').toString();
                        final photoB64 = (c['photoBase64'] ?? '').toString();
                        final isChecked = _selectedChatUids.contains(peerUid);

                        return StreamBuilder<Map<String, dynamic>?>(
                          stream: _chatService.streamChatSummary(peerUid),
                          builder: (context, summarySnap) {
                            final summary = summarySnap.data;
                            final lastMessage = (summary?['lastMessage'] ?? '').toString().trim();
                            final isSentByMe = summary?['isSentByMe'] == true;
                            final isRead = summary?['isRead'] == true;

                            final messageSummary = lastMessage.isNotEmpty
                                ? (isSentByMe ? 'Anda: $lastMessage' : lastMessage)
                                : 'Shortcut chat • Belum ada pesan dikirim';

                            String readText;
                            Color readColor;
                            if (lastMessage.isEmpty) {
                              readText = '';
                              readColor = Colors.grey;
                            } else if (isSentByMe) {
                              readText = isRead ? 'Dibaca' : 'Belum dibaca';
                              readColor = isRead ? const Color(0xFF0098DA) : Colors.grey;
                            } else {
                              readText = isRead ? 'Dibaca' : 'Belum dibaca';
                              readColor = isRead ? const Color(0xFF0098DA) : const Color(0xFFF27624);
                            }

                            return ListTile(
                              selected: isChecked,
                              leading: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_isChatSelectionMode)
                                    Checkbox(
                                      value: isChecked,
                                      onChanged: (_) => _toggleChatSelection(peerUid),
                                    ),
                                  _buildAvatarWidget(name: name, photoBase64: photoB64, radius: 22),
                                ],
                              ),
                              title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                              subtitle: Text(messageSummary, maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: readText.isEmpty
                                  ? null
                                  : Text(
                                      readText,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: readColor,
                                      ),
                                    ),
                              onLongPress: () => _toggleChatSelection(peerUid),
                              onTap: () {
                                if (_isChatSelectionMode) {
                                  _toggleChatSelection(peerUid);
                                } else {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ChatScreen(
                                        peerUid: peerUid,
                                        peerName: name,
                                        peerPin: pin,
                                      ),
                                    ),
                                  );
                                }
                              },
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildGroupTab() {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamGroups(),
      builder: (context, snapshot) {
        final groups = snapshot.data ?? [];
        if (groups.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Anda belum terdaftar sebagai anggota grup manapun.'),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  onPressed: _showCreateGroupDialog,
                  icon: const Icon(Icons.group_add_rounded),
                  label: const Text('Buat Grup'),
                ),
              ],
            ),
          );
        }
        return ListView.separated(
          itemCount: groups.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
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
                groupAvatar = CircleAvatar(
                  radius: 22,
                  backgroundImage: MemoryImage(base64Decode(gPhotoB64)),
                );
              } catch (_) {
                groupAvatar = const CircleAvatar(
                  radius: 22,
                  backgroundColor: Color(0xFFF27624),
                  child: Icon(Icons.groups_2_rounded, color: Colors.white),
                );
              }
            } else {
              groupAvatar = const CircleAvatar(
                radius: 22,
                backgroundColor: Color(0xFFF27624),
                child: Icon(Icons.groups_2_rounded, color: Colors.white),
              );
            }

            return ListTile(
              leading: groupAvatar,
              title: Row(
                children: [
                  Flexible(
                    child: Text(
                      gName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (isAdmin) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0098DA).withOpacity(0.16),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0xFF0098DA)),
                      ),
                      child: const Text(
                        'Admin',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF0098DA)),
                      ),
                    ),
                  ],
                ],
              ),
              subtitle: Text(lastMsg, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GroupChatScreen(
                      groupId: gId,
                      groupName: gName,
                      myName: _myName,
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showManageServerNoticeDialog(Map<String, dynamic>? current) {
    final badgeCtrl = TextEditingController(text: (current?['badge'] ?? 'SERVER').toString());
    final titleCtrl = TextEditingController(text: (current?['title'] ?? '').toString());
    final msgCtrl = TextEditingController(text: (current?['message'] ?? '').toString());
    bool isActive = current?['active'] == true ? true : true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Kelola Pemberitahuan Server'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: badgeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Badge (misal: SERVER / INFO)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Judul Pemberitahuan',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: msgCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Isi Pemberitahuan',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tampilkan ke Semua Pengguna'),
                  value: isActive,
                  onChanged: (v) => setDialogState(() => isActive = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty || msgCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                try {
                  await _chatService.updateServerNotice(
                    badge: badgeCtrl.text,
                    title: titleCtrl.text,
                    message: msgCtrl.text,
                    active: isActive,
                  );
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Pemberitahuan server diperbarui.')),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(e.toString())),
                  );
                }
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildServerNoticeBanner(bool isDark) {
    return StreamBuilder<Map<String, dynamic>?>(
      stream: _chatService.streamServerNotice(),
      builder: (context, snapshot) {
        final notice = snapshot.data;
        if (notice == null) return const SizedBox.shrink();
        final badge = (notice['badge'] ?? 'SERVER').toString();
        final title = (notice['title'] ?? 'Pemberitahuan Server').toString();
        final message = (notice['message'] ?? '').toString();
        final updatedAt = (notice['updatedAt'] ?? '').toString();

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
                    decoration: BoxDecoration(
                      color: const Color(0xFFF27624),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                  ),
                  if (_chatService.canManageServerNotice)
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: const Icon(Icons.edit_notifications_rounded, size: 18, color: Color(0xFF0098DA)),
                      tooltip: 'Edit Pemberitahuan Server',
                      onPressed: () => _showManageServerNoticeDialog(notice),
                    ),
                ],
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(message, style: const TextStyle(fontSize: 13)),
              ],
              if (updatedAt.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Diperbarui: $updatedAt',
                  style: TextStyle(
                    fontSize: 10,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  String _formatRemaining24h(Map<String, dynamic> st) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final rawTs = st['timestamp'];
    final ts = rawTs is int ? rawTs : (rawTs is num ? rawTs.toInt() : nowMs);
    final expiresAt = st['expiresAt'] is int
        ? st['expiresAt'] as int
        : (st['expiresAt'] is num ? (st['expiresAt'] as num).toInt() : ts + FirebaseChatService.statusTtlMs);
    final diffMs = expiresAt - nowMs;
    if (diffMs <= 0) return 'Kedaluwarsa';
    final totalMinutes = (diffMs / 60000).ceil();
    final hours = totalMinutes ~/ 60;
    final mins = totalMinutes % 60;
    if (hours > 0) return 'Sisa ${hours}j ${mins}m';
    return 'Sisa ${mins}m';
  }

  Widget _buildStatusTab() {
    final isDark = appThemeService.isDarkMode;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamStatuses(),
      builder: (context, snapshot) {
        final statuses = snapshot.data ?? [];
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _buildServerNoticeBanner(isDark),
            if (statuses.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('Belum ada status aktif (status otomatis terhapus setelah 24 jam).')),
              )
            else
              ...statuses.map((st) {
                final author = (st['authorName'] ?? 'Pengguna tau').toString();
                final pin = (st['authorPin'] ?? '').toString();
                final mood = (st['mood'] ?? 'Online').toString();
                final content = (st['content'] ?? '').toString();
                final remainingText = _formatRemaining24h(st);
                final commentsList = (st['commentsList'] as List<dynamic>? ?? []);

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                author,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              mood,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFFF27624),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(content, style: const TextStyle(fontSize: 14)),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              pin.isNotEmpty ? 'PIN: $pin  •  $remainingText' : remainingText,
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                            TextButton.icon(
                              onPressed: () => _showStatusCommentsSheet(st),
                              icon: const Icon(Icons.comment_outlined, size: 16),
                              label: Text('Komentar (${commentsList.length})'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        );
      },
    );
  }

  Widget _buildContactsTab() {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamContacts(),
      builder: (context, snapshot) {
        final contacts = snapshot.data ?? [];
        return Column(
          children: [
            ContactRequestConfirmHelper.buildIncomingRequestsBanner(
              context: context,
              chatService: _chatService,
            ),
            Padding(
              padding: const EdgeInsets.all(12),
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
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PinBarcodeScreen(pin: _myPin, displayName: _myName),
                        ),
                      );
                    },
                    icon: const Icon(Icons.qr_code_2_rounded),
                    label: const Text('Barcode/QR'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: contacts.isEmpty
                  ? const Center(child: Text('Daftar kontak masih kosong.'))
                  : ListView.separated(
                      itemCount: contacts.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final c = contacts[index];
                        final name = (c['name'] ?? 'Kontak').toString();
                        final pin = (c['pin'] ?? '').toString();
                        final peerUid = (c['uid'] ?? '').toString();
                        final photoB64 = (c['photoBase64'] ?? '').toString();
                        final isPending = c['isPending'] == true ||
                            (c['friendStatus'] ?? '').toString().toLowerCase() == 'pending';

                        return ListTile(
                          leading: _buildAvatarWidget(name: name, photoBase64: photoB64, radius: 20),
                          title: Row(
                            children: [
                              Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
                              if (isPending) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF27624).withOpacity(0.18),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFFF27624)),
                                  ),
                                  child: const Text(
                                    'Pending',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFFF27624),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(isPending ? 'Menunggu konfirmasi  •  PIN: $pin' : 'PIN: $pin'),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ChatScreen(
                                  peerUid: peerUid,
                                  peerName: name,
                                  peerPin: pin,
                                ),
                              ),
                            );
                          },
                          onLongPress: () => _confirmDeleteContact(peerUid, name),
                        );
                      },
                    ),
            ),
          ],
        );
      },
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
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.camera_alt_rounded, size: 16, color: Colors.white),
                        onPressed: _showChangePhotoSheet,
                        tooltip: 'Ganti Foto',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _showChangePhotoSheet,
                  icon: const Icon(Icons.image_rounded),
                  label: const Text('Ganti Foto Profil'),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        _myName,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.edit_rounded, size: 18, color: Color(0xFF0098DA)),
                      tooltip: 'Ganti Nama',
                      onPressed: _showEditProfileNameDialog,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('PIN tau: $_myPin', style: const TextStyle(color: Color(0xFF0098DA), fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(_myStatus),
                const SizedBox(height: 16),
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(
                    data: 'TAU_PIN:$_myPin',
                    size: 150,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: SwitchListTile(
            secondary: Icon(
              isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
              color: const Color(0xFF0098DA),
            ),
            title: const Text('Mode Gelap / Mode Putih'),
            subtitle: Text(isDark ? 'Sedang aktif: Mode Gelap' : 'Sedang aktif: Mode Putih'),
            value: isDark,
            onChanged: (val) => appThemeService.setDarkMode(val),
          ),
        ),
        if (_chatService.canManageServerNotice) ...[
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.campaign_rounded, color: Color(0xFFF27624)),
              title: const Text('Pemberitahuan Server'),
              subtitle: const Text('Atur info global yang tampil di semua aplikasi (Khusus Akun Anda)'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showManageServerNoticeDialog(null),
            ),
          ),
        ],
        const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: () async {
            await _authService.signOut();
          },
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Keluar Akun'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _statusExpiryTimer?.cancel();
    _messageAlertSub?.cancel();
    _callSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = appThemeService.isDarkMode;
    final tabs = [
      _buildChatTab(),
      _buildGroupTab(),
      _buildStatusTab(),
      _buildContactsTab(),
      _buildMeTab(),
    ];

    final titles = ['tau — Chat', 'tau — Group', 'tau — Status', 'tau — Kontak', 'tau — Me'];

    return Scaffold(
      appBar: _isChatSelectionMode
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Batal pilih',
                onPressed: _isDeletingChats ? null : _clearChatSelection,
              ),
              title: Text('${_selectedChatUids.length} shortcut dipilih'),
              actions: [
                IconButton(
                  icon: _isDeletingChats
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_rounded, color: Colors.redAccent),
                  tooltip: 'Hapus Shortcut Chat Terpilih',
                  onPressed: _isDeletingChats ? null : _deleteSelectedChats,
                ),
              ],
            )
          : AppBar(
              title: Text(titles[_selectedIndex]),
              actions: [
                IconButton(
                  icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
                  tooltip: isDark ? 'Ganti ke Mode Putih' : 'Ganti ke Mode Gelap',
                  onPressed: () => appThemeService.toggleTheme(),
                ),
                if (_selectedIndex == 0 || _selectedIndex == 3)
                  IconButton(
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    tooltip: 'Tambah Kontak',
                    onPressed: _showAddContactDialog,
                  ),
                if (_selectedIndex == 1)
                  IconButton(
                    icon: const Icon(Icons.group_add_rounded),
                    tooltip: 'Buat Grup',
                    onPressed: _showCreateGroupDialog,
                  ),
                if (_selectedIndex == 2)
                  IconButton(
                    icon: const Icon(Icons.edit_note_rounded),
                    tooltip: 'Update Status',
                    onPressed: _showPostStatusDialog,
                  ),
                if (_selectedIndex == 4)
                  IconButton(
                    icon: const Icon(Icons.camera_alt_rounded),
                    tooltip: 'Ganti Foto',
                    onPressed: _showChangePhotoSheet,
                  ),
              ],
            ),
      body: tabs[_selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        backgroundColor: isDark ? const Color(0xFF161C24) : Colors.white,
        selectedItemColor: const Color(0xFF0098DA),
        unselectedItemColor: isDark ? Colors.white60 : Colors.black54,
        selectedFontSize: 12,
        unselectedFontSize: 11,
        iconSize: 24,
        currentIndex: _selectedIndex,
        onTap: (idx) {
          setState(() {
            _selectedIndex = idx;
            if (idx != 0) {
              _selectedChatUids.clear();
            }
          });
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.chat_bubble_outline_rounded),
            activeIcon: Icon(Icons.chat_bubble_rounded),
            label: 'Chat',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.groups_2_outlined),
            activeIcon: Icon(Icons.groups_2_rounded),
            label: 'Group',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.radio_button_checked_rounded),
            activeIcon: Icon(Icons.track_changes_rounded),
            label: 'Status',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.contacts_outlined),
            activeIcon: Icon(Icons.contacts_rounded),
            label: 'Kontak',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.account_circle_outlined),
            activeIcon: Icon(Icons.account_circle_rounded),
            label: 'Me',
          ),
        ],
      ),
    );
  }
}
