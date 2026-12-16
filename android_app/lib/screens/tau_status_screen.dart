import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/firebase_chat_service.dart';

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
  static const int _statusTtlMs = 24 * 60 * 60 * 1000;

  final FirebaseChatService _chatService = FirebaseChatService();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _statusTextCtrl = TextEditingController();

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

  String _formatRemaining24h(Map<String, dynamic> status) {
    final ts = _extractTimestampMs(status);
    if (ts <= 0) return 'Aktif (24 jam)';
    final elapsed = DateTime.now().millisecondsSinceEpoch - ts;
    final remMs = _statusTtlMs - elapsed;
    if (remMs <= 0) return 'Kedaluwarsa';
    final remHours = remMs ~/ (60 * 60 * 1000);
    final remMins = (remMs % (60 * 60 * 1000)) ~/ (60 * 1000);
    return 'Sisa ${remHours}j ${remMins}m';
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
        title: const Text('Hapus Status'),
        content: const Text('Hapus status ini secara permanen?'),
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
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFFF27624)),
              title: const Text('Foto dari Galeri'),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF0098DA)),
              title: const Text('Foto dari Kamera'),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded, color: Color(0xFF0098DA)),
              title: const Text('Video dari Galeri'),
              onTap: () {
                Navigator.pop(ctx);
                _pickVideo(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded, color: Color(0xFF10B981)),
              title: const Text('Lampiran File'),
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
        'text': text,
        'mediaType': _pickedMediaType,
        'mediaBase64': _pickedMediaBase64,
        'mediaName': _pickedMediaName,
      });
      if (!mounted) return;
      _statusTextCtrl.clear();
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
    final commentCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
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
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: comments.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: Text('Belum ada komentar.')),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: comments.length,
                            separatorBuilder: (_, __) => const Divider(height: 8),
                            itemBuilder: (_, idx) {
                              final c = comments[idx];
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  (c['authorName'] ?? 'Pengguna tau').toString(),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                subtitle: Text((c['text'] ?? '').toString()),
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
                          decoration: const InputDecoration(
                            hintText: 'Tulis komentar...',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () async {
                          final txt = commentCtrl.text.trim();
                          if (txt.isEmpty || statusId.isEmpty) return;
                          commentCtrl.clear();
                          await _chatService.addStatusComment(statusId, {
                            'authorName': widget.currentUserName,
                            'authorPin': widget.currentUserPin,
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

  @override
  Widget build(BuildContext context) {
    final myKey = widget.currentUserPin.trim().isNotEmpty
        ? widget.currentUserPin.trim().toUpperCase()
        : _chatService.currentUid;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _statusTextCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    hintText: 'Apa yang sedang Anda pikirkan? (Status aktif 24 jam)',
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
                      icon: const Icon(Icons.perm_media_rounded),
                      label: const Text('Foto/Video/File'),
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      onPressed: _isPosting ? null : _submitStatus,
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: Text(_isPosting ? 'Mengirim...' : 'Posting'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: _chatService.streamStatuses(),
          builder: (context, snapshot) {
            final allStatuses = snapshot.data ?? [];
            final activeStatuses = allStatuses.where(_isWithin24Hours).toList();
            if (activeStatuses.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('Belum ada status aktif dalam 24 jam terakhir.')),
              );
            }
            return Column(
              children: activeStatuses.map((st) {
                final statusId = (st['id'] ?? '').toString();
                final author = (st['authorName'] ?? 'Pengguna tau').toString();
                final pin = (st['authorPin'] ?? '').toString();
                final text = (st['text'] ?? st['content'] ?? '').toString();
                final mediaType = (st['mediaType'] ?? 'none').toString();
                final mediaBase64 = (st['mediaBase64'] ?? '').toString();
                final likes = (st['likes'] is List) ? List.from(st['likes'] as List) : const [];
                final comments = (st['comments'] is List) ? List.from(st['comments'] as List) : const [];
                final isLiked = myKey.isNotEmpty &&
                    likes.map((e) => e.toString().toUpperCase()).contains(myKey.toUpperCase());
                final ownStatus = _isOwnStatus(st);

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
                                style: const TextStyle(fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _formatRemaining24h(st),
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF0098DA)),
                                ),
                                if (ownStatus) ...[
                                  const SizedBox(width: 4),
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 18,
                                      color: Colors.redAccent,
                                    ),
                                    tooltip: 'Hapus Status Saya',
                                    onPressed: () => _confirmDeleteOwnStatus(st),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                        if (pin.isNotEmpty)
                          Text('PIN: $pin', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        if (text.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(text),
                        ],
                        if (mediaType == 'photo' && mediaBase64.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              base64Decode(mediaBase64),
                              width: double.infinity,
                              height: 180,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ] else if (mediaType != 'none' && mediaType.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Lampiran $mediaType: ${(st['mediaName'] ?? '').toString()}',
                            style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
                          ),
                        ],
                        const Divider(height: 16),
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: statusId.isEmpty
                                  ? null
                                  : () => _chatService.toggleStatusLike(statusId, myKey),
                              icon: Icon(
                                isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: isLiked ? Colors.redAccent : null,
                                size: 18,
                              ),
                              label: Text('Suka (${likes.length})'),
                            ),
                            const SizedBox(width: 8),
                            TextButton.icon(
                              onPressed: () => _openCommentsSheet(st),
                              icon: const Icon(Icons.comment_outlined, size: 18),
                              label: Text('Komentar (${comments.length})'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }
}
