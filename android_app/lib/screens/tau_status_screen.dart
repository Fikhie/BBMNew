import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/local_store_service.dart';

class TauStatusScreen extends StatefulWidget {
  final String currentUserName;
  final String currentUserPin;
  final String currentUserPhotoBase64;

  const TauStatusScreen({
    super.key,
    required this.currentUserName,
    required this.currentUserPin,
    this.currentUserPhotoBase64 = '',
  });

  @override
  State<TauStatusScreen> createState() => _TauStatusScreenState();
}

class _TauStatusScreenState extends State<TauStatusScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final LocalStoreService _localStore = LocalStoreService.instance;
  final TextEditingController _composerCtrl = TextEditingController();

  bool _isPosting = false;
  String? _pickedMediaName;
  String? _pickedMediaType;
  String? _pickedMediaBase64;

  final Map<String, Map<String, dynamic>> _contactByUid = {};
  final Map<String, Map<String, dynamic>> _contactByPin = {};
  StreamSubscription<void>? _localSub;

  @override
  void initState() {
    super.initState();
    unawaited(_loadContactLookup());
    _localSub = _localStore.changes.listen((_) {
      unawaited(_loadContactLookup());
    });
  }

  @override
  void dispose() {
    _localSub?.cancel();
    _composerCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadContactLookup() async {
    try {
      final contacts = await _localStore.getContacts();
      if (!mounted) return;
      final byUid = <String, Map<String, dynamic>>{};
      final byPin = <String, Map<String, dynamic>>{};
      for (final c in contacts) {
        final map = Map<String, dynamic>.from(c);
        final uid = (map['uid'] ?? '').toString().trim();
        final pin = (map['pin'] ?? '').toString().trim().toUpperCase();
        if (uid.isNotEmpty) byUid[uid] = map;
        if (pin.isNotEmpty) byPin[pin] = map;
      }
      setState(() {
        _contactByUid
          ..clear()
          ..addAll(byUid);
        _contactByPin
          ..clear()
          ..addAll(byPin);
      });
    } catch (_) {}
  }

  Uint8List? _tryDecodeBase64(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final cleaned = trimmed.contains(',') ? trimmed.split(',').last.trim() : trimmed;
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickMedia() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'mp4', 'mov', 'pdf', 'doc', 'docx', 'zip'],
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final pf = res.files.first;
      final bytes = pf.bytes;
      if (bytes == null || bytes.isEmpty) return;
      if (bytes.length > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2.5 MB).')),
        );
        return;
      }
      final ext = (pf.extension ?? '').toLowerCase();
      String kind = 'file';
      if (['jpg', 'jpeg', 'png', 'webp'].contains(ext)) {
        kind = 'image';
      } else if (['mp4', 'mov'].contains(ext)) {
        kind = 'video';
      }
      setState(() {
        _pickedMediaName = pf.name;
        _pickedMediaType = kind;
        _pickedMediaBase64 = base64Encode(bytes);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih file: $e')),
      );
    }
  }

  Future<void> _publishStatus() async {
    final content = _composerCtrl.text.trim();
    if (content.isEmpty && (_pickedMediaBase64 == null || _pickedMediaBase64!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tulis status terlebih dahulu.')),
      );
      return;
    }

    setState(() => _isPosting = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final textToSend = content.isNotEmpty ? content : (_pickedMediaName ?? 'Lampiran');
      await _chatService.postStatus(
        authorName: widget.currentUserName,
        authorPin: widget.currentUserPin,
        content: textToSend,
        mood: '',
      );

      if (uid.isNotEmpty && _pickedMediaBase64 != null && _pickedMediaBase64!.isNotEmpty) {
        try {
          final snap = await FirebaseDatabase.instance.ref('statuses').limitToLast(1).get();
          if (snap.exists && snap.value is Map) {
            final map = Map<dynamic, dynamic>.from(snap.value as Map);
            final lastKey = map.keys.last.toString();
            await FirebaseDatabase.instance.ref('statuses/$lastKey').update({
              'mediaType': _pickedMediaType ?? 'file',
              'mediaName': _pickedMediaName ?? 'lampiran',
              'mediaBase64': _pickedMediaBase64,
              'authorUid': uid,
              'authorPhotoBase64': widget.currentUserPhotoBase64,
            });
          }
        } catch (_) {}
      }

      if (!mounted) return;
      _composerCtrl.clear();
      setState(() {
        _pickedMediaName = null;
        _pickedMediaType = null;
        _pickedMediaBase64 = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status berhasil diposting.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memposting status: $e')),
      );
    } finally {
      if (mounted) setState(() => _isPosting = false);
    }
  }

  String _formatDateTime(dynamic rawTs) {
    int ms = DateTime.now().millisecondsSinceEpoch;
    if (rawTs is int) {
      ms = rawTs > 9999999999 ? rawTs : rawTs * 1000;
    } else if (rawTs is double) {
      final v = rawTs.toInt();
      ms = v > 9999999999 ? v : v * 1000;
    } else if (rawTs is String) {
      final parsed = int.tryParse(rawTs.trim());
      if (parsed != null) {
        ms = parsed > 9999999999 ? parsed : parsed * 1000;
      } else {
        final dt = DateTime.tryParse(rawTs.trim());
        if (dt != null) ms = dt.millisecondsSinceEpoch;
      }
    }
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y • $hh:$mm';
  }

  Map<String, dynamic> _resolveAuthor(Map<String, dynamic> status) {
    final uid = (status['authorUid'] ?? status['uid'] ?? '').toString().trim();
    final pin = (status['authorPin'] ?? status['pin'] ?? '').toString().trim().toUpperCase();
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final myPin = widget.currentUserPin.trim().toUpperCase();

    Map<String, dynamic>? matched;
    if (uid.isNotEmpty && _contactByUid.containsKey(uid)) {
      matched = _contactByUid[uid];
    } else if (pin.isNotEmpty && _contactByPin.containsKey(pin)) {
      matched = _contactByPin[pin];
    }

    final isMine = (myUid.isNotEmpty && uid == myUid) || (myPin.isNotEmpty && pin == myPin);

    final resolvedName = (matched?['name'] ??
            (isMine ? widget.currentUserName : null) ??
            status['authorName'] ??
            'Pengguna tau')
        .toString()
        .trim();

    final resolvedPhoto = (matched?['photoBase64'] ??
            (isMine ? widget.currentUserPhotoBase64 : null) ??
            status['authorPhotoBase64'] ??
            '')
        .toString()
        .trim();

    return {
      'name': resolvedName.isEmpty ? 'Pengguna tau' : resolvedName,
      'photoBase64': resolvedPhoto,
      'isMine': isMine,
    };
  }

  Future<void> _deleteStatus(String statusId) async {
    if (statusId.isEmpty) return;
    try {
      await _chatService.deleteStatus(statusId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus status: $e')),
      );
    }
  }

  Widget _buildComposerCard(bool isDark) {
    final cardBg = isDark ? const Color(0xFF141C26) : Colors.white;
    final fieldBg = isDark ? const Color(0xFF0E151E) : const Color(0xFFF3F6F9);
    final borderCol = isDark ? Colors.white24 : Colors.black12;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(
              color: fieldBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? Colors.white54 : Colors.black26),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: TextField(
              controller: _composerCtrl,
              maxLines: 3,
              minLines: 2,
              style: TextStyle(color: isDark ? Colors.white : const Color(0xFF111827)),
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: 'Apa yang sedang Anda pikirkan?\n(Status aktif 24 jam)',
                hintStyle: TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ),
          ),
          if (_pickedMediaName != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.attach_file_rounded, size: 16, color: Color(0xFF0098DA)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _pickedMediaName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF0098DA)),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 16),
                  onPressed: () => setState(() {
                    _pickedMediaName = null;
                    _pickedMediaType = null;
                    _pickedMediaBase64 = null;
                  }),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPosting ? null : _pickMedia,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: isDark ? Colors.white54 : Colors.black26),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                  ),
                  icon: const Icon(Icons.perm_media_rounded, color: Color(0xFF0098DA)),
                  label: const Text('Foto/Video/File', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isPosting ? null : _publishStatus,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00A2E8),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                  ),
                  icon: _isPosting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.send_rounded),
                  label: const Text('Posting', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(Map<String, dynamic> status, bool isDark) {
    final id = (status['id'] ?? '').toString();
    final content = (status['content'] ?? status['text'] ?? '').toString();
    final tsText = _formatDateTime(status['timestamp'] ?? status['createdAt'] ?? status['timestampMs']);
    final author = _resolveAuthor(status);
    final authorName = author['name'] as String;
    final photoRaw = author['photoBase64'] as String;
    final photoBytes = _tryDecodeBase64(photoRaw);
    final initial = authorName.isNotEmpty ? authorName[0].toUpperCase() : 'T';

    final mediaType = (status['mediaType'] ?? '').toString().toLowerCase();
    final mediaBase64 = (status['mediaBase64'] ?? '').toString();
    final mediaBytes = mediaType == 'image' ? _tryDecodeBase64(mediaBase64) : null;

    final cardBg = isDark ? const Color(0xFF141C26) : Colors.white;
    final borderCol = isDark ? Colors.white12 : Colors.black12;
    final dividerCol = isDark ? Colors.white12 : Colors.black12;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderCol),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: const Color(0xFF10B981),
            backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
            child: photoBytes == null
                ? Text(
                    initial,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 20),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Container(width: 1, height: 96, color: dividerCol),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF00A2E8),
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  content,
                  style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF111827),
                    fontSize: 15,
                  ),
                ),
                if (mediaBytes != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(mediaBytes, height: 160, fit: BoxFit.cover),
                  ),
                ],
                const SizedBox(height: 10),
                Divider(height: 1, color: dividerCol),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tsText,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: Icon(
                        Icons.more_vert_rounded,
                        size: 20,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                      onSelected: (value) async {
                        if (value == 'delete') {
                          await _deleteStatus(id);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem<String>(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                              SizedBox(width: 8),
                              Text('Hapus', style: TextStyle(color: Colors.redAccent)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = appThemeService.isDarkMode;

    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamStatuses(),
      builder: (context, snapshot) {
        final statuses = snapshot.data ?? const <Map<String, dynamic>>[];
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 16),
          itemCount: statuses.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) return _buildComposerCard(isDark);
            return _buildStatusCard(statuses[index - 1], isDark);
          },
        );
      },
    );
  }
}
