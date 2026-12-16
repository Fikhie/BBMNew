import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/firebase_chat_service.dart';

class TauStatusScreen extends StatefulWidget {
  final String currentUserPin;
  final String currentUserName;
  final String? currentUserPhotoBase64;
  final List<Map<String, dynamic>> initialStatuses;

  const TauStatusScreen({
    super.key,
    required this.currentUserPin,
    required this.currentUserName,
    this.currentUserPhotoBase64,
    this.initialStatuses = const [],
  });

  @override
  State<TauStatusScreen> createState() => _TauStatusScreenState();
}

class _TauStatusScreenState extends State<TauStatusScreen> {
  static const Duration _statusLifetime = Duration(hours: 24);

  final FirebaseChatService _chatService = FirebaseChatService();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _statusTextController = TextEditingController();

  String? _draftMediaBase64;
  String _draftMediaType = 'none'; // 'none' | 'image' | 'video'
  String? _draftMediaName;
  bool _isPosting = false;

  late List<Map<String, dynamic>> _statuses;
  Timer? _expiryTimer;

  @override
  void initState() {
    super.initState();
    _statuses = widget.initialStatuses.map((s) => Map<String, dynamic>.from(s)).toList();
    if (_statuses.isEmpty) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _statuses = [
        {
          'id': 'sample_1',
          'authorPin': widget.currentUserPin.trim().isEmpty ? 'TAU000001' : widget.currentUserPin.trim(),
          'authorName': widget.currentUserName.trim().isEmpty ? 'Pengguna tau' : widget.currentUserName.trim(),
          'authorPhotoBase64': widget.currentUserPhotoBase64,
          'text': 'Selamat sore, update status harian di aplikasi tau.',
          'mediaType': 'none',
          'mediaBase64': null,
          'mediaName': null,
          'createdAtMs': nowMs - const Duration(hours: 1, minutes: 15).inMilliseconds,
          'likes': <String>[],
          'comments': <Map<String, dynamic>>[],
        },
      ];
    }
    _pruneExpiredStatuses();
    _expiryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _pruneExpiredStatuses();
    });
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    _statusTextController.dispose();
    super.dispose();
  }

  void _pruneExpiredStatuses() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cutoffMs = nowMs - _statusLifetime.inMilliseconds;
    final filtered = _statuses.where((item) {
      final createdMs = _extractCreatedAtMs(item);
      return createdMs >= cutoffMs;
    }).toList();

    if (filtered.length != _statuses.length && mounted) {
      setState(() {
        _statuses = filtered;
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  int _extractCreatedAtMs(Map<String, dynamic> item) {
    final raw = item['createdAtMs'] ?? item['timestamp'] ?? item['createdAt'];
    if (raw is int) return raw;
    if (raw is double) return raw.toInt();
    if (raw is String) {
      final parsedInt = int.tryParse(raw);
      if (parsedInt != null) return parsedInt;
      final parsedDate = DateTime.tryParse(raw);
      if (parsedDate != null) return parsedDate.millisecondsSinceEpoch;
    }
    return DateTime.now().millisecondsSinceEpoch;
  }

  String _formatClockTime(int createdAtMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(createdAtMs).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatRemaining24h(int createdAtMs) {
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(createdAtMs).add(_statusLifetime);
    final diff = expiresAt.difference(DateTime.now());
    if (diff.isNegative || diff.inMinutes <= 0) return 'Segera hilang';
    final hours = diff.inHours;
    final mins = diff.inMinutes.remainder(60);
    if (hours > 0) return 'Sisa ${hours}j ${mins}m';
    return 'Sisa ${mins}m';
  }

  Uint8List? _decodeBytes(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
    );
  }

  Future<void> _pickAttachment() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Lampiran Status',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.image_rounded, color: Color(0xFF0098DA)),
              title: const Text('Foto dari Galeri'),
              onTap: () => Navigator.pop(ctx, 'photo_gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded, color: Color(0xFF0098DA)),
              title: const Text('Ambil Foto Kamera'),
              onTap: () => Navigator.pop(ctx, 'photo_camera'),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded, color: Color(0xFF0098DA)),
              title: const Text('Video dari Galeri'),
              onTap: () => Navigator.pop(ctx, 'video_gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded),
              title: const Text('Pilih File Foto / Video'),
              onTap: () => Navigator.pop(ctx, 'file_media'),
            ),
          ],
        ),
      ),
    );

    if (choice == null || !mounted) return;

    try {
      if (choice == 'photo_gallery' || choice == 'photo_camera') {
        final picked = await _imagePicker.pickImage(
          source: choice == 'photo_camera' ? ImageSource.camera : ImageSource.gallery,
          imageQuality: 65,
          maxWidth: 960,
        );
        if (picked == null) return;
        final bytes = await picked.readAsBytes();
        if (!mounted) return;
        setState(() {
          _draftMediaType = 'image';
          _draftMediaBase64 = base64Encode(bytes);
          _draftMediaName = picked.name;
        });
      } else if (choice == 'video_gallery') {
        final picked = await _imagePicker.pickVideo(source: ImageSource.gallery);
        if (picked == null) return;
        final bytes = await picked.readAsBytes();
        if (!mounted) return;
        setState(() {
          _draftMediaType = 'video';
          _draftMediaBase64 = base64Encode(bytes);
          _draftMediaName = picked.name;
        });
      } else if (choice == 'file_media') {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.media,
          withData: true,
        );
        if (res == null || res.files.isEmpty) return;
        final file = res.files.first;
        if (file.bytes == null || file.bytes!.isEmpty || !mounted) return;
        final ext = (file.extension ?? '').toLowerCase();
        final isVid = ['mp4', 'mov', 'mkv', 'avi', 'webm', '3gp'].contains(ext);
        setState(() {
          _draftMediaType = isVid ? 'video' : 'image';
          _draftMediaBase64 = base64Encode(file.bytes!);
          _draftMediaName = file.name;
        });
      }
    } catch (e) {
      _showSnack('Gagal memilih lampiran: $e', isError: true);
    }
  }

  void _clearDraftAttachment() {
    setState(() {
      _draftMediaBase64 = null;
      _draftMediaType = 'none';
      _draftMediaName = null;
    });
  }

  Future<void> _publishStatus() async {
    final text = _statusTextController.text.trim();
    final hasMedia = _draftMediaType != 'none' && (_draftMediaBase64 ?? '').isNotEmpty;
    if (text.isEmpty && !hasMedia) {
      _showSnack('Tulis status atau pilih lampiran foto/video terlebih dahulu.', isError: true);
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final authorPin = widget.currentUserPin.trim().isEmpty ? 'TAU000001' : widget.currentUserPin.trim();
    final authorName = widget.currentUserName.trim().isEmpty ? 'Pengguna tau' : widget.currentUserName.trim();

    final newStatus = <String, dynamic>{
      'id': 'status_$nowMs',
      'authorPin': authorPin,
      'authorName': authorName,
      'authorPhotoBase64': widget.currentUserPhotoBase64,
      'text': text,
      'mediaType': hasMedia ? _draftMediaType : 'none',
      'mediaBase64': hasMedia ? _draftMediaBase64 : null,
      'mediaName': hasMedia ? _draftMediaName : null,
      'createdAtMs': nowMs,
      'likes': <String>[],
      'comments': <Map<String, dynamic>>[],
    };

    setState(() => _isPosting = true);
    try {
      await (_chatService as dynamic).createStatus(newStatus);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _statuses.insert(0, newStatus);
      _statusTextController.clear();
      _draftMediaBase64 = null;
      _draftMediaType = 'none';
      _draftMediaName = null;
      _isPosting = false;
    });
    _pruneExpiredStatuses();
    _showSnack('Status diposting (aktif 24 jam).');
  }

  Future<void> _toggleLike(Map<String, dynamic> statusItem) async {
    final pin = widget.currentUserPin.trim().isEmpty ? 'TAU000001' : widget.currentUserPin.trim();
    final likesList = List<String>.from(
      (statusItem['likes'] as List? ?? const []).map((e) => e.toString()),
    );
    final alreadyLiked = likesList.contains(pin);
    if (alreadyLiked) {
      likesList.remove(pin);
    } else {
      likesList.add(pin);
    }

    setState(() {
      statusItem['likes'] = likesList;
    });

    try {
      await (_chatService as dynamic).toggleStatusLike(statusItem['id'].toString(), pin);
    } catch (_) {}
  }

  Future<void> _openCommentsSheet(Map<String, dynamic> statusItem) async {
    final commentCtrl = TextEditingController();
    final comments = List<Map<String, dynamic>>.from(
      (statusItem['comments'] as List? ?? const []).map((c) => Map<String, dynamic>.from(c as Map)),
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          Future<void> submitComment() async {
            final msg = commentCtrl.text.trim();
            if (msg.isEmpty) return;
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            final entry = <String, dynamic>{
              'authorName': widget.currentUserName.trim().isEmpty ? 'Pengguna tau' : widget.currentUserName.trim(),
              'authorPin': widget.currentUserPin.trim().isEmpty ? 'TAU000001' : widget.currentUserPin.trim(),
              'text': msg,
              'timeLabel': _formatClockTime(nowMs),
            };
            comments.add(entry);
            setModalState(() {});
            if (mounted) {
              setState(() {
                statusItem['comments'] = comments;
              });
            }
            commentCtrl.clear();

            try {
              await (_chatService as dynamic).addStatusComment(statusItem['id'].toString(), entry);
            } catch (_) {}
          }

          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 14,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Komentar Status (${comments.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: comments.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 20),
                          child: Center(child: Text('Belum ada komentar.')),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: comments.length,
                          itemBuilder: (_, i) {
                            final c = comments[i];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                radius: 16,
                                child: Text(
                                  (c['authorName'] ?? '?').toString().isNotEmpty
                                      ? (c['authorName'] ?? '?').toString()[0].toUpperCase()
                                      : '?',
                                ),
                              ),
                              title: Text(
                                (c['authorName'] ?? 'Pengguna').toString(),
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                              subtitle: Text((c['text'] ?? '').toString()),
                              trailing: Text(
                                (c['timeLabel'] ?? '').toString(),
                                style: const TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: commentCtrl,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => submitComment(),
                        decoration: const InputDecoration(
                          hintText: 'Tulis komentar...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: submitComment,
                      icon: const Icon(Icons.send_rounded, color: Color(0xFF0098DA)),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildComposerCard() {
    final draftImageBytes = _draftMediaType == 'image' ? _decodeBytes(_draftMediaBase64) : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1 kolom saja untuk menulis status
            TextField(
              controller: _statusTextController,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(
                hintText: 'Tulis status baru (otomatis hilang setelah 24 jam)...',
                border: OutlineInputBorder(),
              ),
            ),
            if (_draftMediaType != 'none') ...[
              const SizedBox(height: 10),
              Stack(
                children: [
                  if (draftImageBytes != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        draftImageBytes,
                        height: 170,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    )
                  else
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141920),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.videocam_rounded, color: Color(0xFF0098DA)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Lampiran Video: ${_draftMediaName ?? 'video'}',
                              style: const TextStyle(color: Colors.white),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: CircleAvatar(
                      radius: 15,
                      backgroundColor: Colors.black54,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                        onPressed: _clearDraftAttachment,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            // Di bawah kolom status: lampiran foto/video + tombol kirim
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _isPosting ? null : _pickAttachment,
                  icon: const Icon(Icons.perm_media_rounded, size: 18),
                  label: const Text('Foto / Video'),
                ),
                const Spacer(),
                ElevatedButton.icon(
                  onPressed: _isPosting ? null : _publishStatus,
                  icon: _isPosting
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded, size: 17),
                  label: const Text('Posting'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusCard(Map<String, dynamic> item) {
    final authorName = (item['authorName'] ?? 'Pengguna tau').toString();
    final authorPin = (item['authorPin'] ?? '').toString();
    final text = (item['text'] ?? '').toString().trim();
    final mediaType = (item['mediaType'] ?? 'none').toString();
    final mediaBase64 = item['mediaBase64']?.toString();
    final mediaName = (item['mediaName'] ?? 'video').toString();
    final createdAtMs = _extractCreatedAtMs(item);
    final clockLabel = _formatClockTime(createdAtMs);
    final remainingLabel = _formatRemaining24h(createdAtMs);

    final avatarBytes = _decodeBytes(item['authorPhotoBase64']?.toString());
    final mediaBytes = mediaType == 'image' ? _decodeBytes(mediaBase64) : null;

    final likesList = List<String>.from(
      (item['likes'] as List? ?? const []).map((e) => e.toString()),
    );
    final userPin = widget.currentUserPin.trim().isEmpty ? 'TAU000001' : widget.currentUserPin.trim();
    final isLiked = likesList.contains(userPin);

    final commentsList = List<dynamic>.from(item['comments'] as List? ?? const []);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Foto profil sebelah kiri + nama baru dan jam status di sebelah kanan
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: const Color(0xFF0098DA).withOpacity(0.15),
                  backgroundImage: avatarBytes != null ? MemoryImage(avatarBytes) : null,
                  child: avatarBytes == null
                      ? Text(
                          authorName.isNotEmpty ? authorName[0].toUpperCase() : '?',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              authorName,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            clockLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        authorPin.isNotEmpty ? 'PIN: $authorPin • $remainingLabel' : remainingLabel,
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      if (text.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          text,
                          style: const TextStyle(fontSize: 14, height: 1.35),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),

            // Lampiran foto atau video
            if (mediaType == 'image' && mediaBytes != null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(
                  mediaBytes,
                  width: double.infinity,
                  height: 210,
                  fit: BoxFit.cover,
                ),
              ),
            ] else if (mediaType == 'video') ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                height: 150,
                decoration: BoxDecoration(
                  color: const Color(0xFF141920),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.play_circle_fill_rounded, size: 46, color: Color(0xFF0098DA)),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'Status Video: $mediaName',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const Divider(height: 20),

            // Tombol Suka dan Komen di bawah status
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => _toggleLike(item),
                    icon: Icon(
                      isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                      size: 18,
                      color: isLiked ? const Color(0xFF0098DA) : null,
                    ),
                    label: Text(
                      likesList.isEmpty ? 'Suka' : 'Suka (${likesList.length})',
                      style: TextStyle(
                        color: isLiked ? const Color(0xFF0098DA) : null,
                        fontWeight: isLiked ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => _openCommentsSheet(item),
                    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                    label: Text(
                      commentsList.isEmpty ? 'Komen' : 'Komen (${commentsList.length})',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Status tau (24 Jam)'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _buildComposerCard(),
          if (_statuses.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(
                  child: Text('Belum ada status aktif dalam 24 jam terakhir.'),
                ),
              ),
            )
          else
            ..._statuses.map(_buildStatusCard),
        ],
      ),
    );
  }
}
