import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vibration/vibration.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';
import 'call_screen.dart';

class ChatScreen extends StatefulWidget {
  final String peerUid;
  final String peerName;
  final String peerPin;

  const ChatScreen({
    super.key,
    required this.peerUid,
    required this.peerName,
    required this.peerPin,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  int _lastPlayedCount = 0;
  bool _initialLoaded = false;
  bool _compactingMedia = false;

  String? _pendingMediaType; // 'photo' | 'video'
  String? _pendingLocalPath;
  int _pendingSizeKb = 0;

  final Map<String, String> _localMediaCacheByMsgId = {};

  @override
  void initState() {
    super.initState();
  }

  Future<String> _saveCompressedPhotoLocal(String rawPath) async {
    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${dir.path}/tau_media_local');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final targetFile = File('${targetDir.path}/photo_${DateTime.now().millisecondsSinceEpoch}.jpg');
    final bytes = await File(rawPath).readAsBytes();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile.path;
  }

  Future<String> _saveLocalVideoCopy(String rawPath) async {
    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${dir.path}/tau_media_local');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final ext = rawPath.split('.').last.toLowerCase();
    final safeExt = (ext == 'mp4' || ext == 'mov' || ext == 'mkv' || ext == '3gp') ? ext : 'mp4';
    final targetFile = File('${targetDir.path}/video_${DateTime.now().millisecondsSinceEpoch}.$safeExt');
    await File(rawPath).copy(targetFile.path);
    return targetFile.path;
  }

  Future<void> _pickLocalAttachment(String mediaType) async {
    if (_compactingMedia) return;
    setState(() => _compactingMedia = true);
    try {
      if (mediaType == 'photo') {
        final picked = await _picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 960,
          maxHeight: 960,
          imageQuality: 60,
        );
        if (picked == null) return;
        final savedPath = await _saveCompressedPhotoLocal(picked.path);
        final sizeBytes = await File(savedPath).length();
        if (!mounted) return;
        setState(() {
          _pendingMediaType = 'photo';
          _pendingLocalPath = savedPath;
          _pendingSizeKb = (sizeBytes / 1024).ceil().clamp(1, 999999);
        });
      } else {
        final picked = await _picker.pickVideo(
          source: ImageSource.gallery,
          maxDuration: const Duration(seconds: 30),
        );
        if (picked == null) return;
        final savedPath = await _saveLocalVideoCopy(picked.path);
        final sizeBytes = await File(savedPath).length();
        if (!mounted) return;
        setState(() {
          _pendingMediaType = 'video';
          _pendingLocalPath = savedPath;
          _pendingSizeKb = (sizeBytes / 1024).ceil().clamp(1, 999999);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyiapkan lampiran: $e')),
      );
    } finally {
      if (mounted) setState(() => _compactingMedia = false);
    }
  }

  void _clearPendingAttachment() {
    setState(() {
      _pendingMediaType = null;
      _pendingLocalPath = null;
      _pendingSizeKb = 0;
    });
  }

  Future<void> _send({bool isPing = false}) async {
    final text = _msgCtrl.text.trim();
    final hasMedia = !isPing && _pendingMediaType != null && _pendingLocalPath != null;

    if (!isPing && !hasMedia && text.isEmpty) return;
    if (!isPing) _msgCtrl.clear();

    if (isPing) {
      if (await Vibration.hasVibrator() ?? false) {
        Vibration.vibrate(duration: 350);
      }
      await _soundService.playChatNotification(isPing: true);
    }

    final mediaTypeToSend = hasMedia ? _pendingMediaType : null;
    final localPathToSend = hasMedia ? _pendingLocalPath : null;
    final sizeKbToSend = hasMedia ? _pendingSizeKb : null;
    if (hasMedia) {
      _clearPendingAttachment();
    }

    await _chatService.sendMessage(
      peerUid: widget.peerUid,
      text: text,
      isPing: isPing,
      mediaType: mediaTypeToSend,
      localMediaPath: localPathToSend,
      mediaCaption: text,
      mediaSizeKb: sizeKbToSend,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _confirmClearLocalHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Histori di HP Ini'),
        content: Text(
          'Hapus riwayat chat dengan ${widget.peerName} hanya di HP ini? Chat di HP lawan tetap ada selama belum dihapus sendiri.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus di HP Ini'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _chatService.deleteChat(widget.peerUid);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Histori chat di HP ini dihapus (HP lawan tetap aman).')),
    );
  }

  void _startCall(bool isVideo) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen(
          peerUid: widget.peerUid,
          peerName: widget.peerName,
          peerPin: widget.peerPin,
          isVideo: isVideo,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = _chatService.currentUid;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.peerName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text('PIN: ${widget.peerPin}', style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.call),
            tooltip: 'Telpon',
            onPressed: () => _startCall(false),
          ),
          IconButton(
            icon: const Icon(Icons.videocam),
            tooltip: 'Video Call',
            onPressed: () => _startCall(true),
          ),
          PopupMenuButton<String>(
            tooltip: 'Opsi Chat',
            icon: const Icon(Icons.arrow_drop_down_rounded, size: 28),
            onSelected: (value) async {
              if (value == 'ping') {
                await _send(isPing: true);
              } else if (value == 'photo') {
                await _pickLocalAttachment('photo');
              } else if (value == 'video') {
                await _pickLocalAttachment('video');
              } else if (value == 'clear_local') {
                await _confirmClearLocalHistory();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'ping',
                child: Row(
                  children: [
                    Icon(Icons.notifications_active_rounded, color: Color(0xFFF27624), size: 20),
                    SizedBox(width: 10),
                    Text('PING!!!'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'photo',
                child: Row(
                  children: [
                    Icon(Icons.image_rounded, color: Color(0xFF0098DA), size: 20),
                    SizedBox(width: 10),
                    Text('Lampiran Foto (Lokal / Antar HP)'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'video',
                child: Row(
                  children: [
                    Icon(Icons.videocam_rounded, color: Color(0xFF0098DA), size: 20),
                    SizedBox(width: 10),
                    Text('Lampiran Video (Lokal / Antar HP)'),
                  ],
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'clear_local',
                child: Row(
                  children: [
                    Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 20),
                    SizedBox(width: 10),
                    Text('Hapus Histori di HP Ini'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamMessages(widget.peerUid),
              builder: (context, snapshot) {
                final msgs = snapshot.data ?? [];
                if (!_initialLoaded) {
                  _initialLoaded = true;
                  _lastPlayedCount = msgs.length;
                } else if (msgs.length > _lastPlayedCount) {
                  final newest = msgs.last;
                  _lastPlayedCount = msgs.length;
                  if ((newest['senderUid'] ?? '').toString() != myUid) {
                    _soundService.playChatNotification(isPing: newest['isPing'] == true);
                  }
                }

                for (final m in msgs) {
                  final senderUid = (m['senderUid'] ?? '').toString();
                  final status = (m['status'] ?? 'D').toString();
                  final msgId = (m['id'] ?? '').toString();
                  if (senderUid != myUid && status != 'R' && msgId.isNotEmpty) {
                    _chatService.markMessageRead(widget.peerUid, msgId);
                  }
                }

                if (msgs.isEmpty) {
                  return const Center(
                    child: Text('Histori tersimpan lokal di HP. Mulai obrolan kapan saja.'),
                  );
                }

                return ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(12),
                  itemCount: msgs.length,
                  itemBuilder: (context, index) {
                    final m = msgs[index];
                    final isMe = (m['senderUid'] ?? '').toString() == myUid;
                    final text = (m['text'] ?? '').toString();
                    final isPing = m['isPing'] == true;
                    final status = (m['status'] ?? 'D').toString();
                    final mediaType = (m['mediaType'] ?? '').toString().toLowerCase();
                    final msgId = (m['id'] ?? '').toString();
                    final rawLocalPath = (m['localMediaPath'] ?? '').toString();

                    if (rawLocalPath.isNotEmpty && msgId.isNotEmpty) {
                      _localMediaCacheByMsgId[msgId] = rawLocalPath;
                    }
                    final effectiveLocalPath = rawLocalPath.isNotEmpty
                        ? rawLocalPath
                        : (_localMediaCacheByMsgId[msgId] ?? '');
                    final hasLocalFile = effectiveLocalPath.isNotEmpty && File(effectiveLocalPath).existsSync();

                    Widget mediaPreview = const SizedBox.shrink();
                    if (mediaType == 'photo') {
                      mediaPreview = Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: hasLocalFile
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  File(effectiveLocalPath),
                                  width: 210,
                                  height: 150,
                                  fit: BoxFit.cover,
                                ),
                              )
                            : Container(
                                width: 210,
                                height: 110,
                                decoration: BoxDecoration(
                                  color: Colors.black26,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Center(
                                  child: Text(
                                    'Foto dikirim antar-HP (tidak disimpan di server)',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 11.5, color: Colors.white70),
                                  ),
                                ),
                              ),
                      );
                    } else if (mediaType == 'video') {
                      mediaPreview = Container(
                        width: 220,
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.black38,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.play_circle_fill_rounded, color: Colors.amber, size: 30),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                hasLocalFile
                                    ? 'Video terkompresi lokal siap diputar'
                                    : 'Video antar-HP (tidak diunggah ke server)',
                                style: const TextStyle(fontSize: 12, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    return Align(
                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                      child: GestureDetector(
                        onLongPress: msgId.isEmpty
                            ? null
                            : () async {
                                await _chatService.deleteDirectMessageLocalOnly(widget.peerUid, msgId);
                                if (!mounted) return;
                                setState(() {});
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Pesan dihapus hanya di HP ini.')),
                                );
                              },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
                          decoration: BoxDecoration(
                            color: isPing
                                ? const Color(0xFFF27624)
                                : (isMe ? const Color(0xFF005C8A) : const Color(0xFF232A35)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                            children: [
                              mediaPreview,
                              Text(
                                text,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                  fontSize: isPing ? 16 : 14,
                                ),
                              ),
                              if (isMe) ...[
                                const SizedBox(height: 2),
                                Text(
                                  status == 'R' ? 'R • Dibaca' : 'D • Terkirim',
                                  style: const TextStyle(fontSize: 10, color: Colors.white70),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_pendingMediaType != null && _pendingLocalPath != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: const Color(0xFF232B36),
              child: Row(
                children: [
                  Icon(
                    _pendingMediaType == 'video' ? Icons.videocam_rounded : Icons.image_rounded,
                    color: Colors.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Siap kirim ${_pendingMediaType == 'video' ? 'Video' : 'Foto'} ($_pendingSizeKb KB) • Antar-HP saja (tanpa upload server)',
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.redAccent),
                    onPressed: _clearPendingAttachment,
                  ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            color: const Color(0xFF1A2028),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.image_outlined, color: Color(0xFF0098DA)),
                  tooltip: 'Lampiran Foto',
                  onPressed: _compactingMedia ? null : () => _pickLocalAttachment('photo'),
                ),
                IconButton(
                  icon: const Icon(Icons.videocam_outlined, color: Color(0xFF0098DA)),
                  tooltip: 'Lampiran Video',
                  onPressed: _compactingMedia ? null : () => _pickLocalAttachment('video'),
                ),
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(
                      hintText: 'Ketik pesan...',
                      border: InputBorder.none,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: Color(0xFF0098DA)),
                  onPressed: () => _send(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
