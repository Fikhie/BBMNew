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
import 'add_group_members_dialog.dart';
import 'call_screen.dart';
import 'chat_screen.dart';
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
  StreamSubscription<List<Map<String, dynamic>>>? _contactReqSub;
  String? _lastPromptedCallId;
  String? _activeRequestDialogUid;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _listenIncomingCalls();
    _listenIncomingContactRequests();
  }

  void _listenIncomingContactRequests() {
    _contactReqSub = _chatService.streamIncomingContactRequests().listen((requests) {
      if (!mounted || requests.isEmpty) return;
      final req = requests.first;
      final reqUid = (req['requesterUid'] ?? '').toString().trim();
      if (reqUid.isEmpty || _activeRequestDialogUid == reqUid) return;

      _activeRequestDialogUid = reqUid;
      final reqName = (req['requesterName'] ?? 'Pengguna tau').toString();
      final reqPin = (req['requesterPin'] ?? '').toString();
      final reqPhoto = (req['requesterPhotoBase64'] ?? '').toString();

      _soundService.playChatNotification(isPing: false);
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Permintaan Kontak Baru'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildAvatarWidget(name: reqName, photoBase64: reqPhoto, radius: 30),
              const SizedBox(height: 10),
              Text(
                reqName,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                textAlign: TextAlign.center,
              ),
              if (reqPin.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text('PIN: $reqPin', style: const TextStyle(fontSize: 12)),
              ],
              const SizedBox(height: 8),
              const Text(
                'Ingin menerima pertemanan ini? Jika diterima, kontak akan muncul di daftar kontak kedua akun.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                _activeRequestDialogUid = null;
                try {
                  await _chatService.respondContactRequest(requesterUid: reqUid, accept: false);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Permintaan kontak dari "$reqName" ditolak.')),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Gagal memproses permintaan: $e')),
                  );
                }
              },
              child: const Text('Tolak', style: TextStyle(color: Colors.redAccent)),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(ctx);
                _activeRequestDialogUid = null;
                try {
                  await _chatService.respondContactRequest(requesterUid: reqUid, accept: true);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Anda dan "$reqName" sekarang berteman.')),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Gagal menerima kontak: $e')),
                  );
                }
              },
              child: const Text('Terima'),
            ),
          ],
        ),
      ).whenComplete(() {
        _activeRequestDialogUid = null;
      });
    });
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
          final isVideo = (data['callType'] ?? 'audio').toString() == 'video';
          _soundService.startCallRingtone();
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: Text(isVideo ? 'Video Call Masuk' : 'Telpon Masuk'),
              content: Text('Panggilan dari pengguna PIN/UID: $callerUid'),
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
                          peerName: 'Penelepon tau',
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
    try {
      final db = AuthService.customDatabaseUrl.trim().isNotEmpty
          ? FirebaseDatabase.instanceFor(
              app: FirebaseDatabase.instance.app,
              databaseURL: AuthService.customDatabaseUrl.trim(),
            )
          : FirebaseDatabase.instance;
      final snap = await db.ref('users/$uid').get();
      if (snap.exists && snap.value != null && mounted) {
        final data = Map<dynamic, dynamic>.from(snap.value as Map);
        setState(() {
          _myName = (data['name'] ??
                  _authService.currentUser?.email ??
                  'Pengguna tau')
              .toString();
          final savedPin = (data['pin'] ?? '').toString().trim().toUpperCase();
          if (savedPin.isNotEmpty) {
            _myPin = savedPin;
          }
          _myStatus = (data['statusMessage'] ?? 'Aktif di tau').toString();
          _myPhotoBase64 = (data['photoBase64'] ?? '').toString();
        });
      }
    } catch (_) {}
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

  Widget _buildGroupAvatarWidget({required String photoBase64, double radius = 22}) {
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
      backgroundColor: const Color(0xFFF27624),
      child: Icon(Icons.groups_2_rounded, size: radius * 1.15, color: Colors.white),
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
              final pin = pinCtrl.text.trim().toUpperCase();
              if (pin.isEmpty) return;
              Navigator.pop(ctx);
              try {
                final result = await _chatService.addContactByPin(pin);
                if (!mounted) return;
                String msg = 'Permintaan kontak dikirim. Kontak akan muncul setelah diterima.';
                if (result == 'already_friends') {
                  msg = 'Pengguna dengan PIN ini sudah ada di daftar kontak Anda.';
                } else if (result == 'already_sent') {
                  msg = 'Permintaan kontak ke PIN ini sudah dikirim dan menunggu persetujuan.';
                }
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
            child: const Text('Kirim Permintaan'),
          ),
        ],
      ),
    );
  }

  void _showCreateGroupDialog() {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String selectedPhotoB64 = '';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Buat Grup Baru'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: () async {
                    try {
                      final picked = await _picker.pickImage(
                        source: ImageSource.gallery,
                        maxWidth: 640,
                        maxHeight: 640,
                        imageQuality: 75,
                      );
                      if (picked == null) return;
                      final bytes = await File(picked.path).readAsBytes();
                      setModalState(() => selectedPhotoB64 = base64Encode(bytes));
                    } catch (_) {}
                  },
                  child: Column(
                    children: [
                      _buildGroupAvatarWidget(photoBase64: selectedPhotoB64, radius: 32),
                      const SizedBox(height: 6),
                      Text(
                        selectedPhotoB64.isEmpty ? 'Tambah Foto Grup (Opsional)' : 'Ganti Foto Grup',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF0098DA)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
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
                    photoBase64: selectedPhotoB64,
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
      ),
    );
  }

  Future<void> _pickAndUpdateGroupPhoto(String groupId, ImageSource source) async {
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
      await _chatService.updateGroupPhoto(groupId: groupId, photoBase64: b64);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto grup berhasil diperbarui.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengubah foto grup: $e')),
      );
    }
  }

  void _showChangeGroupPhotoSheet(String groupId, bool hasPhoto) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0098DA)),
              title: Text(hasPhoto ? 'Ganti Foto dari Galeri' : 'Tambah Foto dari Galeri'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpdateGroupPhoto(groupId, ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF27624)),
              title: Text(hasPhoto ? 'Ganti Foto dengan Kamera' : 'Ambil Foto Kamera'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpdateGroupPhoto(groupId, ImageSource.camera);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                title: const Text('Hapus Foto Grup'),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await _chatService.updateGroupPhoto(groupId: groupId, photoBase64: '');
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Foto grup dihapus.')),
                    );
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Gagal menghapus foto grup: $e')),
                    );
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showRenameGroupDialog(String groupId, String currentName) {
    final ctrl = TextEditingController(text: currentName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti Nama Grup'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nama Grup Baru',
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
              final nextName = ctrl.text.trim();
              if (nextName.isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.updateGroupName(groupId: groupId, newName: nextName);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Nama grup berhasil diperbarui.')),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Gagal mengganti nama grup: $e')),
                );
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteGroup(String groupId, String groupName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Grup'),
        content: Text(
          'Hapus grup "$groupName" beserta seluruh riwayat pesannya? Tindakan ini tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus Grup'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _chatService.deleteGroup(groupId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Grup "$groupName" dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus grup: $e')),
      );
    }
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
              TextField(
                controller: statusCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'Tulis status terbaru Anda...',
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
                ],
                onChanged: (val) {
                  if (val != null) setModalState(() => selectedMood = val);
                },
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
                final text = statusCtrl.text.trim();
                if (text.isEmpty) return;
                Navigator.pop(ctx);
                await _chatService.postStatus(
                  authorName: _myName,
                  authorPin: _myPin,
                  content: text,
                  mood: selectedMood,
                );
                if (!mounted) return;
                setState(() => _myStatus = text);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Status berhasil dipublikasikan.')),
                );
              },
              child: const Text('Kirim'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteStatus(Map<String, dynamic> st) async {
    final statusId = (st['id'] ?? '').toString().trim();
    final authorUid = (st['uid'] ?? '').toString().trim();
    final content = (st['content'] ?? '').toString().trim();
    if (statusId.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Status'),
        content: Text(
          content.isNotEmpty
              ? 'Hapus status "$content"?'
              : 'Hapus status ini?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    try {
      await _chatService.deleteStatus(statusId, authorUid: authorUid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status berhasil dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus status: $e')),
      );
    }
  }

  void _showCommentStatusDialog(Map<String, dynamic> st) {
    final targetUid = (st['uid'] ?? '').toString().trim();
    final authorName = (st['authorName'] ?? 'Teman').toString().trim();
    final authorPin = (st['authorPin'] ?? '').toString().trim();
    final statusId = (st['id'] ?? '').toString().trim();
    final statusContent = (st['content'] ?? '').toString().trim();
    final statusMood = (st['mood'] ?? '').toString().trim();

    if (targetUid.isEmpty) return;

    final commentCtrl = TextEditingController();
    bool isSending = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Komentar Status $authorName'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(8),
                    border: const Border(
                      left: BorderSide(color: Color(0xFFF27624), width: 3),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$authorName${statusMood.isNotEmpty ? ' • $statusMood' : ''}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFF27624),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        statusContent,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: commentCtrl,
                  autofocus: true,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: 'Tulis komentar (akan dikirim ke chat pribadi)...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSending ? null : () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            ElevatedButton.icon(
              icon: isSending
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 16),
              label: const Text('Kirim ke Chat'),
              onPressed: isSending
                  ? null
                  : () async {
                      final text = commentCtrl.text.trim();
                      if (text.isEmpty) return;
                      setModalState(() => isSending = true);
                      try {
                        await _chatService.commentOnStatus(
                          targetUid: targetUid,
                          commentText: text,
                          statusId: statusId,
                          statusContent: statusContent,
                          statusAuthor: authorName,
                          statusMood: statusMood,
                        );
                        if (!mounted) return;
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ChatScreen(
                              peerUid: targetUid,
                              peerName: authorName,
                              peerPin: authorPin,
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        setModalState(() => isSending = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Gagal mengirim komentar: $e')),
                        );
                      }
                    },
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
        content: Text('Hapus "$contactName" dari daftar kontak Anda?'),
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
    try {
      await _chatService.deleteContact(contactUid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kontak "$contactName" dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus kontak: $e')),
      );
    }
  }

  Future<void> _confirmDeleteChat(String peerUid, String peerName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Chat'),
        content: Text('Hapus seluruh riwayat chat dengan "$peerName"?'),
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
    try {
      await _chatService.deleteChat(peerUid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Riwayat chat dengan "$peerName" dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus chat: $e')),
      );
    }
  }

  Widget _buildChatTab() {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamContacts(),
      builder: (context, snapshot) {
        final contacts = snapshot.data ?? [];
        if (contacts.isEmpty) {
          return const Center(
            child: Text('Belum ada obrolan. Tambahkan kontak lewat PIN dan terima permintaan pertemanan.'),
          );
        }
        return ListView.separated(
          itemCount: contacts.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final c = contacts[index];
            final name = (c['name'] ?? 'Kontak').toString();
            final pin = (c['pin'] ?? '').toString();
            final peerUid = (c['uid'] ?? '').toString();
            final photoB64 = (c['photoBase64'] ?? '').toString();
            final sub = (c['statusMessage'] ?? 'PIN: $pin').toString();
            return ListTile(
              leading: _buildAvatarWidget(name: name, photoBase64: photoB64, radius: 22),
              title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('$sub  •  PIN: $pin', maxLines: 1, overflow: TextOverflow.ellipsis),
              onLongPress: () => _confirmDeleteChat(peerUid, name),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                    tooltip: 'Hapus Chat',
                    onPressed: () => _confirmDeleteChat(peerUid, name),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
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
            );
          },
        );
      },
    );
  }

  Widget _buildGroupTab() {
    final myUid = _chatService.currentUid;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamGroups(onlyMyGroups: true),
      builder: (context, snapshot) {
        final groups = snapshot.data ?? [];
        if (groups.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Belum ada grup aktif di tau.'),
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
            final lastMsg = (g['lastMessage'] ?? 'Belum ada pesan').toString();
            final photoB64 = (g['photoBase64'] ?? '').toString();
            final ownerUid = (g['ownerUid'] ?? '').toString().trim();
            final isOwner = ownerUid.isEmpty || ownerUid == myUid;

            return ListTile(
              leading: GestureDetector(
                onTap: () => _showChangeGroupPhotoSheet(gId, photoB64.isNotEmpty),
                child: _buildGroupAvatarWidget(photoBase64: photoB64, radius: 22),
              ),
              title: Text(gName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(lastMsg, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF0098DA)),
                    tooltip: 'Tambah Anggota',
                    onPressed: () async {
                      final added = await showDialog<bool>(
                        context: context,
                        builder: (_) => AddGroupMembersDialog(
                          groupId: gId,
                          groupName: gName,
                          chatService: _chatService,
                        ),
                      );
                      if (added == true && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Anggota ditambahkan ke "$gName".')),
                        );
                      }
                    },
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Kelola Grup',
                    onSelected: (val) {
                      if (val == 'photo') {
                        _showChangeGroupPhotoSheet(gId, photoB64.isNotEmpty);
                      } else if (val == 'rename') {
                        _showRenameGroupDialog(gId, gName);
                      } else if (val == 'delete') {
                        _confirmDeleteGroup(gId, gName);
                      }
                    },
                    itemBuilder: (ctx) => [
                      PopupMenuItem(
                        value: 'photo',
                        child: Text(photoB64.isNotEmpty ? 'Ganti Foto Grup' : 'Tambah Foto Grup'),
                      ),
                      const PopupMenuItem(
                        value: 'rename',
                        child: Text('Ganti Nama Grup'),
                      ),
                      if (isOwner)
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Hapus Grup', style: TextStyle(color: Colors.redAccent)),
                        ),
                    ],
                  ),
                ],
              ),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GroupChatScreen(
                      groupId: gId,
                      groupName: gName,
                      myName: _myName,
                      initialPhotoBase64: photoB64,
                      ownerUid: ownerUid,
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

  Widget _buildStatusTab() {
    final isDark = appThemeService.isDarkMode;
    final myUid = _chatService.currentUid;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamStatuses(),
      builder: (context, snapshot) {
        final statuses = snapshot.data ?? [];
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _buildServerNoticeBanner(isDark),
            Card(
              child: ListTile(
                leading: _buildAvatarWidget(name: _myName, photoBase64: _myPhotoBase64, radius: 22),
                title: Text(_myName, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(_myStatus),
                trailing: TextButton(
                  onPressed: _showPostStatusDialog,
                  child: const Text('Update'),
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (statuses.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('Belum ada status aktif (24 jam) dari teman Anda.')),
              )
            else
              ...statuses.map((st) {
                final authorUid = (st['uid'] ?? '').toString().trim();
                final author = (st['authorName'] ?? 'Pengguna tau').toString();
                final pin = (st['authorPin'] ?? '').toString();
                final mood = (st['mood'] ?? 'Online').toString();
                final content = (st['content'] ?? '').toString();
                final isOwnStatus = myUid.isNotEmpty && authorUid == myUid;

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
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
                        if (pin.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'PIN: $pin',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (!isOwnStatus && authorUid.isNotEmpty)
                              TextButton.icon(
                                icon: const Icon(Icons.reply_rounded, size: 18, color: Color(0xFF0098DA)),
                                label: const Text('Komentar'),
                                onPressed: () => _showCommentStatusDialog(st),
                              ),
                            if (isOwnStatus)
                              TextButton.icon(
                                icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                                label: const Text('Hapus', style: TextStyle(color: Colors.redAccent)),
                                onPressed: () => _confirmDeleteStatus(st),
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

  Widget _buildIncomingRequestsCard(bool isDark) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamIncomingContactRequests(),
      builder: (context, snap) {
        final requests = snap.data ?? [];
        if (requests.isEmpty) return const SizedBox.shrink();

        return Column(
          children: [
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF27624)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Permintaan Kontak Masuk',
                    style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFF27624)),
                  ),
                  const SizedBox(height: 6),
                  ...requests.map((req) {
                    final reqUid = (req['requesterUid'] ?? '').toString();
                    final reqName = (req['requesterName'] ?? 'Pengguna tau').toString();
                    final reqPin = (req['requesterPin'] ?? '').toString();
                    final reqPhoto = (req['requesterPhotoBase64'] ?? '').toString();
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: _buildAvatarWidget(name: reqName, photoBase64: reqPhoto, radius: 20),
                      title: Text(reqName, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(reqPin.isNotEmpty ? 'PIN: $reqPin' : 'Ingin berteman'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Colors.redAccent),
                            tooltip: 'Tolak',
                            onPressed: () async {
                              try {
                                await _chatService.respondContactRequest(
                                  requesterUid: reqUid,
                                  accept: false,
                                );
                              } catch (_) {}
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.check_circle_rounded, color: Colors.green),
                            tooltip: 'Terima',
                            onPressed: () async {
                              try {
                                await _chatService.respondContactRequest(
                                  requesterUid: reqUid,
                                  accept: true,
                                );
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Kontak "$reqName" diterima.')),
                                );
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal menerima: $e')),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildContactsTab() {
    final isDark = appThemeService.isDarkMode;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamContacts(),
      builder: (context, snapshot) {
        final contacts = snapshot.data ?? [];
        return Column(
          children: [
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
            _buildIncomingRequestsCard(isDark),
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
                        return ListTile(
                          leading: _buildAvatarWidget(name: name, photoBase64: photoB64, radius: 20),
                          title: Text(name),
                          subtitle: Text('PIN: $pin'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.chat_bubble_rounded),
                                tooltip: 'Chat',
                                onPressed: () {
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
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                                tooltip: 'Hapus Kontak',
                                onPressed: () => _confirmDeleteContact(peerUid, name),
                              ),
                            ],
                          ),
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
    _contactReqSub?.cancel();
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
      appBar: AppBar(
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
        onTap: (idx) => setState(() => _selectedIndex = idx),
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
