import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
<<<<<<< HEAD
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
=======
>>>>>>> parent of a4a3dbd (tau)
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:vibration/vibration.dart';
<<<<<<< HEAD
import '../main.dart';
=======
>>>>>>> parent of a4a3dbd (tau)
import '../services/firebase_chat_service.dart';
import '../services/local_media_transfer_service.dart';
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
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
<<<<<<< HEAD
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();
  final Set<String> _seenMsgIds = {};
  final Set<String> _markedReadIds = {};
  final Set<String> _downloadingMsgIds = {};
  final Map<String, String> _downloadedLocalPaths = {};
  StreamSubscription<List<Map<String, dynamic>>>? _msgSub;
  bool _initialized = false;
  bool _isRecording = false;
  bool _showEmoji = false;
  bool _isSending = false;
  DateTime? _recordStart;
=======
  bool _showEmoji = false;
  int _lastCount = 0;
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
>>>>>>> parent of a4a3dbd (tau)
  String? _playingMsgId;
  final Set<String> _notifiedMsgIds = {};
  bool _initializedStream = false;

  void _handleIncomingSound(List<Map<String, dynamic>> msgs, String myUid) {
    final currentIds = msgs.map((m) => (m['id'] ?? '').toString()).where((id) => id.isNotEmpty).toSet();
    if (!_initializedStream) {
      _notifiedMsgIds.addAll(currentIds);
      _initializedStream = true;
      return;
    }

    for (final m in msgs) {
      final msgId = (m['id'] ?? '').toString();
      final senderUid = (m['senderUid'] ?? '').toString();
      if (msgId.isEmpty || senderUid == myUid || _notifiedMsgIds.contains(msgId)) continue;
      _notifiedMsgIds.add(msgId);
      final isPing = m['isPing'] == true;
      _soundService.playChatNotification(isPing: isPing);
    }
<<<<<<< HEAD
    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playingMsgId = null);
    });
    _listenMessages();
  }

  void _listenMessages() {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? _chatService.currentUid;
    _msgSub = _chatService.streamMessages(widget.peerUid).listen((msgs) {
      if (!mounted) return;
      _processIncomingMessages(msgs, myUid);
    });
=======
>>>>>>> parent of a4a3dbd (tau)
  }

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();
    try {
      await _chatService.sendMessage(peerUid: widget.peerUid, text: text);
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      _msgCtrl.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Pesan gagal terkirim: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

<<<<<<< HEAD
  void _processIncomingMessages(List<Map<String, dynamic>> msgs, String myUid) {
    final ids = msgs
        .map((m) => (m['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet();

    if (!_initialized) {
      _seenMsgIds.addAll(ids);
      _initialized = true;
      _lastMsgCount = msgs.length;
      if (msgs.isNotEmpty) {
        _scrollToBottom(jump: true);
      }
    } else {
      if (msgs.length != _lastMsgCount) {
        _lastMsgCount = msgs.length;
        _scrollToBottom(jump: false);
      }
      for (final m in msgs) {
        final id = (m['id'] ?? '').toString();
        final senderUid = (m['senderUid'] ?? '').toString();
        final isPing = m['isPing'] == true;
        if (id.isEmpty || senderUid == myUid || _seenMsgIds.contains(id)) continue;
        _seenMsgIds.add(id);
        _soundService.playChatNotification(isPing: isPing);
        if (isPing) {
          Vibration.hasVibrator().then((has) {
            if (has == true) Vibration.vibrate(duration: 450);
          });
        }
      }
    }

    for (final m in msgs) {
      final id = (m['id'] ?? '').toString();
      final senderUid = (m['senderUid'] ?? '').toString();
      final status = (m['status'] ?? 'D').toString();
      if (id.isNotEmpty &&
          senderUid != myUid &&
          status != 'R' &&
          !_markedReadIds.contains(id)) {
        _markedReadIds.add(id);
        _chatService.markMessageRead(widget.peerUid, id);
      }
    }
  }

  void _insertEmoji(String emoji) {
    final text = _msgCtrl.text;
    final sel = _msgCtrl.selection;
    if (sel.isValid && sel.start >= 0 && sel.end >= 0) {
      final next = text.replaceRange(sel.start, sel.end, emoji);
      _msgCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + emoji.length),
      );
    } else {
      _msgCtrl.text = '$text$emoji';
      _msgCtrl.selection = TextSelection.collapsed(offset: _msgCtrl.text.length);
    }
  }

  Future<void> _sendText({bool isPing = false}) async {
    if (_isSending) return;
    final text = _msgCtrl.text.trim();
    if (!isPing && text.isEmpty) return;

    final statusId = _pendingStatusId;
    final statusContent = _pendingStatusContent;
    final statusAuthor = _pendingStatusAuthor;
    final statusMood = _pendingStatusMood;

    setState(() => _isSending = true);
    if (!isPing) {
      _msgCtrl.clear();
      _pendingStatusId = null;
      _pendingStatusContent = null;
      _pendingStatusAuthor = null;
      _pendingStatusMood = null;
    }

    try {
      if (isPing) {
        if (await Vibration.hasVibrator() ?? false) {
          Vibration.vibrate(duration: 300);
        }
        await _soundService.playChatNotification(isPing: true);
      }

      await _chatService.sendMessage(
        peerUid: widget.peerUid,
        text: isPing ? 'PING!!!' : text,
        isPing: isPing,
        replyToStatusId: isPing ? null : statusId,
        replyToStatusContent: isPing ? null : statusContent,
        replyToStatusAuthor: isPing ? null : statusAuthor,
        replyToStatusMood: isPing ? null : statusMood,
      );
      _scrollToBottom(jump: false);
    } catch (e) {
      if (!mounted) return;
      if (!isPing) {
        _msgCtrl.text = text;
        _msgCtrl.selection = TextSelection.collapsed(offset: text.length);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim pesan: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  void _showMediaPickerSheet() {
    if (_isSending) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0098DA)),
              title: const Text('Kirim Foto dari Galeri (Tetap di HP)'),
              subtitle: const Text('File foto tidak diunggah ke server'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendLocalMedia(mediaType: 'image', source: ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF27624)),
              title: const Text('Ambil & Kirim Foto Kamera'),
              subtitle: const Text('Tersimpan lokal di HP pengirim'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendLocalMedia(mediaType: 'image', source: ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_rounded, color: Color(0xFF0098DA)),
              title: const Text('Kirim Video dari Galeri (Tetap di HP)'),
              subtitle: const Text('File video tidak diunggah ke server'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendLocalMedia(mediaType: 'video', source: ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded, color: Color(0xFFF27624)),
              title: const Text('Rekam & Kirim Video Kamera'),
              subtitle: const Text('Tersimpan lokal di HP pengirim'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendLocalMedia(mediaType: 'video', source: ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndSendLocalMedia({
    required String mediaType,
    required ImageSource source,
  }) async {
    if (_isSending) return;
    try {
      final XFile? picked = mediaType == 'video'
          ? await _imagePicker.pickVideo(source: source)
          : await _imagePicker.pickImage(source: source, imageQuality: 85);

      if (picked == null) return;
      final file = File(picked.path);
      final exists = await file.exists();
      final sizeBytes = exists ? await file.length() : 0;
      final fileName = picked.name.trim().isNotEmpty
          ? picked.name.trim()
          : picked.path.split(Platform.pathSeparator).last;

      String thumbB64 = '';
      if (mediaType == 'image' && exists) {
        thumbB64 = await LocalMediaTransferService.buildImageThumbnailBase64(picked.path);
      }

      final caption = _msgCtrl.text.trim();
      setState(() => _isSending = true);
      if (caption.isNotEmpty) _msgCtrl.clear();

      await _chatService.sendMessage(
        peerUid: widget.peerUid,
        text: caption,
        mediaType: mediaType,
        mediaName: fileName,
        senderLocalPath: picked.path,
        mediaSizeBytes: sizeBytes,
        mediaThumbBase64: thumbB64,
      );

      if (!mounted) return;
      _scrollToBottom(jump: false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${mediaType == 'video' ? 'Video' : 'Foto'} "$fileName" siap dikirim (file tetap di HP Anda, tidak ke server).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyiapkan media: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _downloadOrOpenMedia({
    required String msgId,
    required String mediaType,
    required String mediaName,
    required String senderLocalPath,
    required String thumbBase64,
  }) async {
    if (_downloadingMsgIds.contains(msgId)) return;

    final cachedPath = _downloadedLocalPaths[msgId] ??
        await LocalMediaTransferService.getSavedLocalPath(msgId);

    if (cachedPath != null && await File(cachedPath).exists()) {
      await OpenFilex.open(cachedPath);
      return;
    }

    setState(() => _downloadingMsgIds.add(msgId));
    try {
      final savedPath = await LocalMediaTransferService.downloadToDeviceStorage(
        msgId: msgId,
        mediaType: mediaType,
        mediaName: mediaName,
        senderLocalPath: senderLocalPath,
        thumbBase64: thumbBase64,
      );
      if (!mounted) return;
      setState(() {
        _downloadedLocalPaths[msgId] = savedPath;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Tersimpan langsung di HP: $savedPath')),
      );
      await OpenFilex.open(savedPath);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh ke HP: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _downloadingMsgIds.remove(msgId));
      }
    }
=======
  Future<void> _sendPing() async {
    if (await Vibration.hasVibrator() ?? false) {
      Vibration.vibrate(duration: 350);
    }
    await _soundService.playChatNotification(isPing: true);
    await _chatService.sendMessage(
      peerUid: widget.peerUid,
      text: 'PING!!!',
      isPing: true,
    );
>>>>>>> parent of a4a3dbd (tau)
  }

  Future<void> _toggleVoiceRecord() async {
    if (_isRecording) {
      _recordTimer?.cancel();
      final path = await _recorder.stop();
      final duration = _recordSec < 1 ? 1 : _recordSec;
      setState(() {
        _isRecording = false;
        _recordSec = 0;
      });
      if (path != null && File(path).existsSync()) {
        final bytes = await File(path).readAsBytes();
        final b64 = base64Encode(bytes);
<<<<<<< HEAD
        try {
          await _chatService.sendMessage(
            peerUid: widget.peerUid,
            text: 'Pesan suara (${sec}s)',
            audioBase64: b64,
            audioDurationSec: sec,
          );
          _scrollToBottom(jump: false);
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mengirim voice note: $e')),
          );
        }
=======
        await _chatService.sendMessage(
          peerUid: widget.peerUid,
          text: 'Pesan suara (${duration}s)',
          audioBase64: b64,
          audioDurationSec: duration,
        );
>>>>>>> parent of a4a3dbd (tau)
      }
      return;
    }

    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Izin mikrofon diperlukan untuk mengirim voice.')),
      );
      return;
    }

    final dir = await getTemporaryDirectory();
    final filePath = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100),
      path: filePath,
    );

    setState(() {
      _isRecording = true;
      _recordSec = 0;
    });

    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recordSec++);
    });
  }

  Future<void> _playVoice(String msgId, String audioBase64) async {
    if (audioBase64.isEmpty) return;
    try {
      if (_playingMsgId == msgId) {
        await _player.stop();
        setState(() => _playingMsgId = null);
        return;
      }
      final bytes = base64Decode(audioBase64);
      final dir = await getTemporaryDirectory();
      final tempFile = File('${dir.path}/play_$msgId.m4a');
      await tempFile.writeAsBytes(bytes, flush: true);

      setState(() => _playingMsgId = msgId);
      await _player.play(DeviceFileSource(tempFile.path));
      _player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playingMsgId = null);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _playingMsgId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal memutar pesan suara.')),
      );
    }
  }

  void _openCall(bool isVideo) {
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

<<<<<<< HEAD
  Widget _buildMediaAttachmentCard({
    required String msgId,
    required String mediaType,
    required String mediaName,
    required String senderLocalPath,
    required int mediaSizeBytes,
    required String thumbBase64,
    required bool isMe,
    required bool isDark,
  }) {
    final isVideo = mediaType == 'video';
    final isDownloading = _downloadingMsgIds.contains(msgId);
    final savedLocal = _downloadedLocalPaths[msgId];
    final sizeLabel = LocalMediaTransferService.formatBytes(mediaSizeBytes);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isMe
            ? Colors.black.withOpacity(0.18)
            : (isDark ? const Color(0xFF181E27) : const Color(0xFFF1F5F9)),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isMe ? Colors.white24 : (isDark ? Colors.white12 : Colors.black12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (thumbBase64.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.memory(
                base64Decode(thumbBase64),
                height: 140,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 6),
          ],
          Row(
            children: [
              Icon(
                isVideo ? Icons.videocam_rounded : Icons.image_rounded,
                size: 22,
                color: isMe ? Colors.white : const Color(0xFF0098DA),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mediaName.isNotEmpty ? mediaName : (isVideo ? 'Video' : 'Foto'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: isMe ? Colors.white : (isDark ? Colors.white : const Color(0xFF12161C)),
                      ),
                    ),
                    Text(
                      '$sizeLabel • Tanpa server (lokal ke HP)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isMe ? Colors.white70 : (isDark ? Colors.white60 : Colors.black54),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: isMe ? Colors.white : const Color(0xFF0098DA),
              ),
              icon: isDownloading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      (isMe && senderLocalPath.isNotEmpty) || savedLocal != null
                          ? Icons.folder_open_rounded
                          : Icons.download_rounded,
                      size: 16,
                    ),
              label: Text(
                isDownloading
                    ? 'Menyimpan...'
                    : ((isMe && senderLocalPath.isNotEmpty) || savedLocal != null
                        ? 'Buka di HP'
                        : 'Download ke HP'),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              onPressed: isDownloading
                  ? null
                  : () => _downloadOrOpenMedia(
                        msgId: msgId,
                        mediaType: mediaType,
                        mediaName: mediaName,
                        senderLocalPath: isMe && senderLocalPath.isNotEmpty
                            ? senderLocalPath
                            : (savedLocal ?? senderLocalPath),
                        thumbBase64: thumbBase64,
                      ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusQuoteBox({
    required String author,
    required String content,
    required String mood,
    required bool isMe,
    required bool isDark,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isMe
            ? Colors.black.withOpacity(0.18)
            : (isDark ? const Color(0xFF181E27) : const Color(0xFFF1F5F9)),
        borderRadius: BorderRadius.circular(7),
        border: const Border(
          left: BorderSide(color: Color(0xFFF27624), width: 3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.track_changes_rounded, size: 13, color: Color(0xFFF27624)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'Status ${author.isNotEmpty ? author : widget.peerName}${mood.isNotEmpty ? ' • $mood' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isMe ? Colors.white : const Color(0xFFF27624),
                  ),
                ),
              ),
            ],
=======
  Future<void> _deleteCurrentChat() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Chat'),
        content: Text('Hapus seluruh percakapan dengan "${widget.peerName}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
>>>>>>> parent of a4a3dbd (tau)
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
      await _chatService.deleteChat(widget.peerUid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Percakapan berhasil dihapus.')),
      );
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus chat: $e')),
      );
    }
  }

  @override
  void dispose() {
<<<<<<< HEAD
    _msgSub?.cancel();
=======
    _recordTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
>>>>>>> parent of a4a3dbd (tau)
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
<<<<<<< HEAD
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? _chatService.currentUid;
    final isDark = appThemeService.isDarkMode;
    final chatBg = isDark ? const Color(0xFF0F1318) : const Color(0xFFEAF0F6);
    final peerBubble = isDark ? const Color(0xFF232A35) : Colors.white;
    final peerTextColor = isDark ? Colors.white : const Color(0xFF12161C);
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;
=======
    final myUid = _chatService.currentUid;
>>>>>>> parent of a4a3dbd (tau)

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
            onPressed: () => _openCall(false),
          ),
          IconButton(
            icon: const Icon(Icons.videocam),
            tooltip: 'Video Call',
            onPressed: () => _openCall(true),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Hapus Chat',
            onPressed: _deleteCurrentChat,
          ),
        ],
      ),
<<<<<<< HEAD
      body: Container(
        color: chatBg,
        child: Column(
          children: [
            Expanded(
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _chatService.streamMessages(widget.peerUid),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Gagal memuat pesan: ${snapshot.error}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                  }
                  final msgs = snapshot.data ?? [];
                  if (msgs.isEmpty) {
                    return const Center(
                      child: Text('Mulai obrolan atau kirim PING!!! ke kontak tau.'),
                    );
                  }
                  return ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.all(12),
                    itemCount: msgs.length,
                    itemBuilder: (context, index) {
                      final m = msgs[index];
                      final msgId = (m['id'] ?? '').toString();
                      final senderUid = (m['senderUid'] ?? '').toString();
                      final isMe = senderUid == myUid;
                      final isPing = m['isPing'] == true;
                      final type = (m['type'] ?? 'text').toString();
                      final text = (m['text'] ?? '').toString();
                      final audioB64 = (m['audioBase64'] ?? '').toString();
                      final status = (m['status'] ?? 'D').toString();
                      final replyStatusId = (m['replyToStatusId'] ?? '').toString().trim();
                      final replyStatusContent = (m['replyToStatusContent'] ?? '').toString().trim();
                      final replyStatusAuthor = (m['replyToStatusAuthor'] ?? '').toString().trim();
                      final replyStatusMood = (m['replyToStatusMood'] ?? '').toString().trim();
                      final hasStatusQuote = replyStatusId.isNotEmpty || replyStatusContent.isNotEmpty;

                      final mediaType = (m['mediaType'] ?? '').toString().trim().toLowerCase();
                      final isMediaMsg = type == 'image' ||
                          type == 'video' ||
                          mediaType == 'image' ||
                          mediaType == 'video';
                      final effectiveMediaType = mediaType.isNotEmpty ? mediaType : type;
                      final mediaName = (m['mediaName'] ?? '').toString().trim();
                      final senderLocalPath = (m['senderLocalPath'] ?? '').toString().trim();
                      final mediaSizeBytes = (m['mediaSizeBytes'] is int)
                          ? m['mediaSizeBytes'] as int
                          : int.tryParse((m['mediaSizeBytes'] ?? '0').toString()) ?? 0;
                      final thumbBase64 = (m['mediaThumbBase64'] ?? '').toString().trim();

                      return Align(
                        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                          decoration: BoxDecoration(
                            color: isPing
                                ? const Color(0xFFF27624)
                                : (isMe ? const Color(0xFF005C8A) : peerBubble),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: isDark
                                ? null
                                : [const BoxShadow(color: Colors.black12, blurRadius: 2, offset: Offset(0, 1))],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (hasStatusQuote)
                                _buildStatusQuoteBox(
                                  author: replyStatusAuthor,
                                  content: replyStatusContent,
                                  mood: replyStatusMood,
                                  isMe: isMe,
                                  isDark: isDark,
                                ),
                              if (isMediaMsg)
                                _buildMediaAttachmentCard(
                                  msgId: msgId,
                                  mediaType: effectiveMediaType,
                                  mediaName: mediaName,
                                  senderLocalPath: senderLocalPath,
                                  mediaSizeBytes: mediaSizeBytes,
                                  thumbBase64: thumbBase64,
                                  isMe: isMe,
                                  isDark: isDark,
                                ),
                              if (type == 'voice' && audioB64.isNotEmpty)
                                InkWell(
                                  onTap: () => _playVoice(msgId, audioB64),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _playingMsgId == msgId
                                            ? Icons.stop_circle_rounded
                                            : Icons.play_circle_fill_rounded,
                                        color: isMe ? Colors.white : const Color(0xFF0098DA),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        text,
                                        style: TextStyle(color: isMe ? Colors.white : peerTextColor),
                                      ),
                                    ],
                                  ),
                                )
                              else if (!isMediaMsg || text.isNotEmpty)
                                Text(
                                  text,
                                  style: TextStyle(
                                    color: (isPing || isMe) ? Colors.white : peerTextColor,
                                    fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                    fontSize: isPing ? 16 : (isMediaMsg ? 13 : 14),
                                  ),
                                ),
                              if (isMe) ...[
                                const SizedBox(height: 2),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: _buildStatusBadge(status),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            _buildPendingStatusBanner(isDark),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              color: inputBarBg,
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      _showEmoji ? Icons.keyboard_rounded : Icons.emoji_emotions_rounded,
                      color: const Color(0xFF0098DA),
                    ),
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() => _showEmoji = !_showEmoji);
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.attach_file_rounded, color: Color(0xFF0098DA)),
                    tooltip: 'Kirim Foto / Video (Lokal ke HP)',
                    onPressed: _isSending ? null : _showMediaPickerSheet,
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF27624),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: _isSending ? null : () => _sendText(isPing: true),
                    child: const Text('PING!!!', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _msgCtrl,
                      onSubmitted: (_) => _sendText(isPing: false),
                      onTap: () {
                        if (_showEmoji) setState(() => _showEmoji = false);
                      },
                      decoration: InputDecoration(
                        hintText: _pendingStatusId != null
                            ? 'Tulis komentar untuk status...'
                            : 'Tulis pesan tau...',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      _isRecording ? Icons.stop_circle_rounded : Icons.mic_rounded,
                      color: _isRecording ? Colors.redAccent : const Color(0xFF0098DA),
                    ),
                    tooltip: _isRecording ? 'Kirim Voice Note' : 'Rekam Voice Note',
                    onPressed: _toggleVoiceNote,
                  ),
                  IconButton(
                    icon: const Icon(Icons.send_rounded, color: Color(0xFF0098DA)),
                    onPressed: _isSending ? null : () => _sendText(isPing: false),
                  ),
                ],
=======
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamMessages(widget.peerUid),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Gagal memuat pesan: ${snapshot.error}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                final msgs = snapshot.data ?? [];
                if (msgs.isNotEmpty) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _handleIncomingSound(msgs, myUid);
                    if (msgs.length != _lastCount) {
                      _lastCount = msgs.length;
                      _scrollToBottom();
                    }
                  });
                }
                if (msgs.isEmpty) {
                  return const Center(child: Text('Mulai percakapan, kirim voice, atau tekan PING!!!'));
                }
                return ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(12),
                  itemCount: msgs.length,
                  itemBuilder: (context, index) {
                    final m = msgs[index];
                    final msgId = (m['id'] ?? '').toString();
                    final senderUid = (m['senderUid'] ?? '').toString();
                    final isMe = senderUid == myUid;
                    final text = (m['text'] ?? '').toString();
                    final isPing = m['isPing'] == true;
                    final type = (m['type'] ?? 'text').toString();
                    final audioBase64 = (m['audioBase64'] ?? '').toString();
                    final durationSec = (m['audioDurationSec'] ?? 0).toString();
                    final status = (m['status'] ?? 'D').toString();

                    if (!isMe && status == 'D' && msgId.isNotEmpty) {
                      _chatService.markMessageRead(widget.peerUid, msgId);
                    }

                    return Align(
                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                        decoration: BoxDecoration(
                          color: isPing
                              ? const Color(0xFFF27624)
                              : (isMe ? const Color(0xFF005C8A) : const Color(0xFF232A35)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (type == 'voice')
                              InkWell(
                                onTap: () => _playVoice(msgId, audioBase64),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _playingMsgId == msgId ? Icons.stop_circle : Icons.play_circle_fill,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Voice (${durationSec}s)',
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              )
                            else
                              Text(
                                text,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                  fontSize: isPing ? 16 : 14,
                                ),
                              ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isMe)
                                  Text(
                                    status,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: status == 'R' ? Colors.lightGreenAccent : Colors.white70,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_isRecording)
            Container(
              width: double.infinity,
              color: Colors.red.withOpacity(0.2),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Text(
                'Merekam voice... ${_recordSec}s (tekan ikon mic lagi untuk kirim)',
                style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600),
>>>>>>> parent of a4a3dbd (tau)
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            color: const Color(0xFF1A2028),
            child: Row(
              children: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF27624),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: _sendPing,
                  child: const Text('PING!!!', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                const SizedBox(width: 6),
                IconButton(
                  icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                  color: _isRecording ? Colors.redAccent : const Color(0xFF0098DA),
                  tooltip: 'Voice',
                  onPressed: _toggleVoiceRecord,
                ),
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendText(),
                    decoration: const InputDecoration(
                      hintText: 'Tulis pesan...',
                      border: InputBorder.none,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: Color(0xFF0098DA)),
                  onPressed: _sendText,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
