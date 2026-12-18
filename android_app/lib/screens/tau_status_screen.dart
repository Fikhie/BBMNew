import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/firebase_chat_service.dart';

class TauStatusScreen extends StatefulWidget {
  final String currentUserName;
  final String currentUserPin;
  final String currentUserPhotoBase64;
  final void Function(Map<String, dynamic> status)? onOpenUserProfile;

  const TauStatusScreen({
    super.key,
    required this.currentUserName,
    required this.currentUserPin,
    this.currentUserPhotoBase64 = '',
    this.onOpenUserProfile,
  });

  @override
  State<TauStatusScreen> createState() => _TauStatusScreenState();
}

class _TauStatusScreenState extends State<TauStatusScreen> {
  static const int _statusTtlMs = 24 * 60 * 60 * 1000;

  final FirebaseChatService _chatService = FirebaseChatService();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _statusTextCtrl = TextEditingController();
  final TextEditingController _moodCtrl = TextEditingController();

  String _pickedMediaType = 'none';
  String _pickedMediaBase64 = '';
  String _pickedMediaName = '';
  bool _isPosting = false;
  Timer? _expiryTimer;

  @override
  void initState() {
    super.initState();
    _expiryTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    _statusTextCtrl.dispose();
    _moodCtrl.dispose();
    super.dispose();
  }

  int _extractTimestampMs(Map<String, dynamic> status) {
    final rawMs = status['createdAtMs'] ?? status['timestamp'];
    if (rawMs is int) {
      return rawMs > 9999999999 ? rawMs : rawMs * 1000;
    }
    if (rawMs is num) {
      final v = rawMs.toInt();
      return v > 9999999999 ? v : v * 1000;
    }
    return 0;
  }

  bool _isWithin24Hours(Map<String, dynamic> status) {
    final ts = _extractTimestampMs(status);
    if (ts <= 0) return true;
    return (DateTime.now().millisecondsSinceEpoch - ts) <= _statusTtlMs;
  }

  String _formatPostDate(Map<String, dynamic> status) {
    final ts = _extractTimestampMs(status);
    if (ts <= 0) return 'Baru saja';
    final dt = DateTime.fromMillisecondsSinceEpoch(ts).toLocal();
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final yyyy = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$dd/$mm/$yyyy • $hh:$min';
  }

  bool _isOwnStatus(Map<String, dynamic> status) {
    final authorUid = (status['uid'] ?? status['authorUid'] ?? '').toString().trim();
    final authorPin = (status['authorPin'] ?? '').toString().trim().toUpperCase();
    final myUid = _chatService.currentUid.trim();
    final myPin = widget.currentUserPin.trim().toUpperCase();
    if (myUid.isNotEmpty && authorUid.isNotEmpty) {
      return authorUid == myUid;
    }
    if (authorUid.isEmpty && myPin.isNotEmpty && authorPin.isNotEmpty) {
      return authorPin == myPin;
    }
    return false;
  }

  Uint8List? _tryDecodeBase64(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  Color _colorFromName(String name) {
    const palette = [
      Color(0xFF0098DA),
      Color(0xFFF27624),
      Color(0xFF10B981),
      Color(0xFF6366F1),
      Color(0xFFEC4899),
    ];
    if (name.isEmpty) return palette.first;
    var hash = 0;
    for (final code in name.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }

  void _openProfileForStatus(Map<String, dynamic> status) {
    if (widget.onOpenUserProfile != null) {
      widget.onOpenUserProfile!(status);
      return;
    }
    final author = (status['authorName'] ?? 'Pengguna tau').toString().trim();
    final pin = (status['authorPin'] ?? '-').toString().trim();
    final uid = (status['uid'] ?? status['authorUid'] ?? '-').toString().trim();
    final mood = (status['mood'] ?? '').toString().trim();
    final photoBytes = _tryDecodeBase64((status['authorPhotoBase64'] ?? '').toString());
    final initial = author.isNotEmpty ? author[0].toUpperCase() : 'T';

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TauStatusProfileScreen(
          authorName: author.isEmpty ? 'Pengguna tau' : author,
          authorPin: pin,
          authorUid: uid,
          mood: mood,
          photoBytes: photoBytes,
          avatarColor: _colorFromName(author),
          initial: initial,
        ),
      ),
    );
  }

  Future<void> _editOwnStatus(Map<String, dynamic> status) async {
    final statusId = (status['id'] ?? '').toString().trim();
    if (statusId.isEmpty || !_isOwnStatus(status)) return;

    final textCtrl = TextEditingController(
      text: (status['text'] ?? status['content'] ?? '').toString(),
    );
    final moodCtrl = TextEditingController(
      text: (status['mood'] ?? '').toString(),
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18202C),
        title: const Text('Edit Status', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: textCtrl,
              maxLines: 3,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Isi Status',
                labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: moodCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Mode / Mood (opsional)',
                labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0098DA),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    final newText = textCtrl.text.trim();
    final newMood = moodCtrl.text.trim();
    textCtrl.dispose();
    moodCtrl.dispose();

    if (saved != true || !mounted) return;

    try {
      final dynamic svc = _chatService;
      await svc.updateStatus(statusId, {
        'text': newText,
        'mood': newMood,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status berhasil diperbarui.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengedit status: $e')),
      );
    }
  }

  Future<void> _confirmDeleteOwnStatus(Map<String, dynamic> status) async {
    final statusId = (status['id'] ?? '').toString().trim();
    if (statusId.isEmpty) return;

    if (!_isOwnStatus(status)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hanya status milik sendiri yang dapat dihapus.')),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18202C),
        title: const Text('Hapus Status', style: TextStyle(color: Colors.white)),
        content: const Text(
          'Hapus status ini secara permanen?',
          style: TextStyle(color: Color(0xFFCBD5E1)),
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

    if (confirm != true || !mounted) return;

    try {
      await _chatService.deleteStatus(statusId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status Anda berhasil dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus status: $e')),
      );
    }
  }

  Future<void> _deleteStatusComment(String statusId, int commentIndex, Map<String, dynamic> comment) async {
    if (statusId.isEmpty) return;
    try {
      final dynamic svc = _chatService;
      try {
        await svc.deleteStatusComment(statusId, commentIndex, comment);
      } catch (_) {
        await svc.removeStatusComment(statusId, commentIndex);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Komentar dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus komentar: $e')),
      );
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 70,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      if (bytes.lengthInBytes > 2000000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran foto terlalu besar (maks. ~2 MB).')),
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _pickedMediaType = 'photo';
        _pickedMediaBase64 = base64Encode(bytes);
        _pickedMediaName = picked.name;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih foto: $e')),
      );
    }
  }

  Future<void> _pickVideo(ImageSource source) async {
    try {
      final picked = await _picker.pickVideo(
        source: source,
        maxDuration: const Duration(seconds: 20),
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      if (bytes.lengthInBytes > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran video terlalu besar (maks. ~2.5 MB).')),
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _pickedMediaType = 'video';
        _pickedMediaBase64 = base64Encode(bytes);
        _pickedMediaName = picked.name;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih video: $e')),
      );
    }
  }

  Future<void> _pickFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(withData: true);
      if (res == null || res.files.isEmpty) return;
      final pf = res.files.first;
      List<int>? raw = pf.bytes;
      if (raw == null && pf.path != null) {
        raw = await File(pf.path!).readAsBytes();
      }
      if (raw == null || raw.isEmpty) return;
      if (raw.length > 2000000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2 MB).')),
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _pickedMediaType = 'file';
        _pickedMediaBase64 = base64Encode(raw!);
        _pickedMediaName = pf.name;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih file: $e')),
      );
    }
  }

  void _showMediaSourceSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF18202C),
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFFF27624)),
              title: const Text('Foto dari Galeri', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF0098DA)),
              title: const Text('Foto dari Kamera', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded, color: Color(0xFF0098DA)),
              title: const Text('Video dari Galeri', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _pickVideo(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded, color: Color(0xFF10B981)),
              title: const Text('Lampiran File', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _pickFile();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submitStatus() async {
    final text = _statusTextCtrl.text.trim();
    if (text.isEmpty && _pickedMediaBase64.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tulis status atau pilih lampiran terlebih dahulu.')),
      );
      return;
    }

    setState(() => _isPosting = true);
    try {
      await _chatService.createStatus({
        'authorName': widget.currentUserName,
        'authorPin': widget.currentUserPin,
        'authorPhotoBase64': widget.currentUserPhotoBase64,
        'mood': _moodCtrl.text.trim(),
        'text': text,
        'mediaType': _pickedMediaType,
        'mediaBase64': _pickedMediaBase64,
        'mediaName': _pickedMediaName,
      });
      if (!mounted) return;
      _statusTextCtrl.clear();
      _moodCtrl.clear();
      setState(() {
        _pickedMediaType = 'none';
        _pickedMediaBase64 = '';
        _pickedMediaName = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status berhasil diposting (aktif 24 jam).')),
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

  void _openCommentsSheet(Map<String, dynamic> status) {
    final statusId = (status['id'] ?? '').toString();
    final isOwnStatus = _isOwnStatus(status);
    final commentCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF18202C),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _chatService.streamStatuses(),
            builder: (context, snapshot) {
              final all = snapshot.data ?? [];
              final current = all.firstWhere(
                (item) => (item['id'] ?? '').toString() == statusId,
                orElse: () => status,
              );
              final comments = (current['comments'] is List)
                  ? List<Map<String, dynamic>>.from(
                      (current['comments'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
                    )
                  : <Map<String, dynamic>>[];

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Komentar Status (${comments.length})',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: comments.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(
                              child: Text('Belum ada komentar.', style: TextStyle(color: Color(0xFF94A3B8))),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: comments.length,
                            separatorBuilder: (_, __) => const Divider(height: 8, color: Color(0xFF283548)),
                            itemBuilder: (_, idx) {
                              final c = comments[idx];
                              final cPin = (c['authorPin'] ?? '').toString().trim().toUpperCase();
                              final cUid = (c['uid'] ?? c['authorUid'] ?? '').toString().trim();
                              final myUid = _chatService.currentUid.trim();
                              final myPin = widget.currentUserPin.trim().toUpperCase();
                              final canDeleteComment = isOwnStatus ||
                                  (myUid.isNotEmpty && cUid == myUid) ||
                                  (myPin.isNotEmpty && cPin == myPin);

                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  (c['authorName'] ?? 'Pengguna tau').toString(),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                                ),
                                subtitle: Text(
                                  (c['text'] ?? '').toString(),
                                  style: const TextStyle(color: Color(0xFFCBD5E1)),
                                ),
                                trailing: canDeleteComment
                                    ? IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                                        tooltip: 'Hapus Komentar',
                                        onPressed: () => _deleteStatusComment(statusId, idx, c),
                                      )
                                    : null,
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
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            hintText: 'Tulis komentar...',
                            hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0098DA),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final txt = commentCtrl.text.trim();
                          if (txt.isEmpty || statusId.isEmpty) return;
                          commentCtrl.clear();
                          await _chatService.addStatusComment(statusId, {
                            'authorName': widget.currentUserName,
                            'authorPin': widget.currentUserPin,
                            'uid': _chatService.currentUid,
                            'text': txt,
                          });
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
    );
  }

  Widget _buildLeftProfileColumn(Map<String, dynamic> status) {
    final author = (status['authorName'] ?? 'Pengguna tau').toString().trim();
    final displayName = author.isEmpty ? 'Pengguna tau' : author;
    final initial = displayName[0].toUpperCase();
    final photoBytes = _tryDecodeBase64((status['authorPhotoBase64'] ?? '').toString());
    final avatarColor = _colorFromName(displayName);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _openProfileForStatus(status),
      child: SizedBox(
        width: 72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: avatarColor,
              backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
              child: photoBytes == null
                  ? Text(
                      initial,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                    )
                  : null,
            ),
            const SizedBox(height: 6),
            Text(
              displayName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myKey = widget.currentUserPin.trim().isNotEmpty
        ? widget.currentUserPin.trim().toUpperCase()
        : _chatService.currentUid;

    return Container(
      color: const Color(0xFF10151C),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF18202C),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF283548)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _statusTextCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    hintText: 'Apa yang sedang Anda pikirkan? (Status aktif 24 jam)',
                    hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _moodCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Mode / Mood (opsional, misal: Di Lapangan)',
                    hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_pickedMediaBase64.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  if (_pickedMediaType == 'photo')
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        base64Decode(_pickedMediaBase64),
                        height: 140,
                        fit: BoxFit.cover,
                      ),
                    )
                  else
                    Chip(
                      label: Text(
                        'Lampiran ($_pickedMediaType): ${_pickedMediaName.isEmpty ? 'File' : _pickedMediaName}',
                      ),
                      onDeleted: () {
                        setState(() {
                          _pickedMediaType = 'none';
                          _pickedMediaBase64 = '';
                          _pickedMediaName = '';
                        });
                      },
                    ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _isPosting ? null : _showMediaSourceSheet,
                      icon: const Icon(Icons.perm_media_rounded, color: Color(0xFF0098DA)),
                      label: const Text('Foto/Video/File', style: TextStyle(color: Colors.white)),
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0098DA),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _isPosting ? null : _submitStatus,
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: Text(_isPosting ? 'Mengirim...' : 'Posting'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          StreamBuilder<List<Map<String, dynamic>>>(
            stream: _chatService.streamStatuses(),
            builder: (context, snapshot) {
              final allStatuses = snapshot.data ?? [];
              final activeStatuses = allStatuses.where(_isWithin24Hours).toList();
              if (activeStatuses.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      'Belum ada status aktif dalam 24 jam terakhir.',
                      style: TextStyle(color: Color(0xFF94A3B8)),
                    ),
                  ),
                );
              }

              return Column(
                children: activeStatuses.map((st) {
                  final statusId = (st['id'] ?? '').toString();
                  final text = (st['text'] ?? st['content'] ?? '').toString();
                  final mood = (st['mood'] ?? '').toString().trim();
                  final mediaType = (st['mediaType'] ?? 'none').toString();
                  final mediaBytes = _tryDecodeBase64((st['mediaBase64'] ?? '').toString());
                  final likes = (st['likes'] is List) ? List.from(st['likes'] as List) : const [];
                  final comments = (st['comments'] is List) ? List.from(st['comments'] as List) : const [];
                  final isLiked = myKey.isNotEmpty &&
                      likes.map((e) => e.toString().toUpperCase()).contains(myKey.toUpperCase());
                  final ownStatus = _isOwnStatus(st);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF18202C),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF283548)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildLeftProfileColumn(st),
                        Container(
                          width: 1,
                          height: 110,
                          margin: const EdgeInsets.symmetric(horizontal: 10),
                          color: const Color(0xFF263244),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _formatPostDate(st),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF0098DA),
                                      ),
                                    ),
                                  ),
                                  if (ownStatus)
                                    PopupMenuButton<String>(
                                      color: const Color(0xFF1E293B),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      icon: const Icon(Icons.more_vert_rounded, color: Color(0xFFE2E8F0), size: 20),
                                      onSelected: (val) {
                                        if (val == 'edit') {
                                          _editOwnStatus(st);
                                        } else if (val == 'delete') {
                                          _confirmDeleteOwnStatus(st);
                                        }
                                      },
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text('Edit Status', style: TextStyle(color: Colors.white)),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text('Delete Status', style: TextStyle(color: Colors.redAccent)),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                              if (mood.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  'Mode: $mood',
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                                ),
                              ],
                              if (text.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  text,
                                  style: const TextStyle(color: Color(0xFFF1F5F9), fontSize: 13.5),
                                ),
                              ],
                              if (mediaType == 'photo' && mediaBytes != null) ...[
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    mediaBytes,
                                    width: double.infinity,
                                    height: 170,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ] else if (mediaType != 'none' && mediaType.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Lampiran $mediaType: ${(st['mediaName'] ?? '').toString()}',
                                  style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Color(0xFF93C5FD)),
                                ),
                              ],
                              const Divider(height: 18, color: Color(0xFF2A374A)),
                              Row(
                                children: [
                                  InkWell(
                                    onTap: statusId.isEmpty
                                        ? null
                                        : () => _chatService.toggleStatusLike(statusId, myKey),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                          color: isLiked ? Colors.redAccent : const Color(0xFF94A3B8),
                                          size: 18,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Suka (${likes.length})',
                                          style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  InkWell(
                                    onTap: () => _openCommentsSheet(st),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.comment_outlined, color: Color(0xFF0098DA), size: 18),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Komentar (${comments.length})',
                                          style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (ownStatus) ...[
                                    const SizedBox(width: 14),
                                    InkWell(
                                      onTap: () => _confirmDeleteOwnStatus(st),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.delete_outline_rounded, color: Color(0xFFF87171), size: 18),
                                          SizedBox(width: 3),
                                          Text(
                                            'Delete',
                                            style: TextStyle(color: Color(0xFFF87171), fontSize: 12.5, fontWeight: FontWeight.bold),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class TauStatusProfileScreen extends StatelessWidget {
  final String authorName;
  final String authorPin;
  final String authorUid;
  final String mood;
  final Uint8List? photoBytes;
  final Color avatarColor;
  final String initial;

  const TauStatusProfileScreen({
    super.key,
    required this.authorName,
    required this.authorPin,
    required this.authorUid,
    required this.mood,
    required this.photoBytes,
    required this.avatarColor,
    required this.initial,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF10151C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF18202C),
        foregroundColor: Colors.white,
        title: Text(authorName),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            CircleAvatar(
              radius: 44,
              backgroundColor: avatarColor,
              backgroundImage: photoBytes != null ? MemoryImage(photoBytes!) : null,
              child: photoBytes == null
                  ? Text(
                      initial,
                      style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold),
                    )
                  : null,
            ),
            const SizedBox(height: 14),
            Text(
              authorName,
              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF18202C),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF283548)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('PIN: ${authorPin.isEmpty ? '-' : authorPin}', style: const TextStyle(color: Color(0xFFE2E8F0))),
                  const SizedBox(height: 8),
                  Text('UID: ${authorUid.isEmpty ? '-' : authorUid}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5)),
                  const SizedBox(height: 8),
                  Text('Mode terakhir: ${mood.isEmpty ? '-' : mood}', style: const TextStyle(color: Color(0xFF0098DA))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
