import 'package:flutter/material.dart';
<<<<<<< HEAD
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
=======
>>>>>>> parent of a4a3dbd (tau)
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/local_media_transfer_service.dart';
import '../services/sound_service.dart';
import 'emoji_picker_bar.dart';

class GroupChatScreen extends StatefulWidget {
  final String groupId;
  final String groupName;
  final String myName;

  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.myName,
  });

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final Set<String> _seenMsgIds = {};
<<<<<<< HEAD
  final Set<String> _downloadingMsgIds = {};
  final Map<String, String> _downloadedLocalPaths = {};
  StreamSubscription<List<Map<String, dynamic>>>? _msgSub;
=======
>>>>>>> parent of a4a3dbd (tau)
  bool _initialized = false;
  bool _showEmoji = false;
  bool _isSending = false;
  int _lastMsgCount = 0;

  void _scrollToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      final target = _scrollCtrl.position.maxScrollExtent;
      if (jump) {
        _scrollCtrl.jumpTo(target);
      } else {
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _checkIncoming(List<Map<String, dynamic>> msgs, String myUid) {
    final ids = msgs.map((m) => (m['id'] ?? '').toString()).where((id) => id.isNotEmpty).toSet();
    if (!_initialized) {
      _seenMsgIds.addAll(ids);
      _initialized = true;
      _lastMsgCount = msgs.length;
      _scrollToBottom(jump: true);
      return;
    }
    if (msgs.length != _lastMsgCount) {
      _lastMsgCount = msgs.length;
      _scrollToBottom(jump: false);
    }
    for (final m in msgs) {
      final id = (m['id'] ?? '').toString();
      final senderUid = (m['senderUid'] ?? '').toString();
      if (id.isEmpty || senderUid == myUid || _seenMsgIds.contains(id)) continue;
      _seenMsgIds.add(id);
      _soundService.playChatNotification(isPing: m['isPing'] == true);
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

  Future<void> _send({bool isPing = false}) async {
    if (_isSending) return;
    final text = _msgCtrl.text.trim();
    if (!isPing && text.isEmpty) return;
    setState(() => _isSending = true);
    if (!isPing) _msgCtrl.clear();
    try {
      if (isPing) {
        if (await Vibration.hasVibrator() ?? false) {
          Vibration.vibrate(duration: 300);
        }
        await _soundService.playChatNotification(isPing: true);
      }
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: isPing ? 'PING!!!' : text,
        isPing: isPing,
      );
      _scrollToBottom(jump: false);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _showGroupMediaPickerSheet() {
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
                _pickAndSendGroupLocalMedia(mediaType: 'image', source: ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF27624)),
              title: const Text('Ambil & Kirim Foto Kamera'),
              subtitle: const Text('Tersimpan lokal di HP pengirim'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendGroupLocalMedia(mediaType: 'image', source: ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_rounded, color: Color(0xFF0098DA)),
              title: const Text('Kirim Video dari Galeri (Tetap di HP)'),
              subtitle: const Text('File video tidak diunggah ke server'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendGroupLocalMedia(mediaType: 'video', source: ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded, color: Color(0xFFF27624)),
              title: const Text('Rekam & Kirim Video Kamera'),
              subtitle: const Text('Tersimpan lokal di HP pengirim'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendGroupLocalMedia(mediaType: 'video', source: ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndSendGroupLocalMedia({
    required String mediaType,
    required ImageSource source,
  }) async {
    if (_isSending) return;
    try {
      final XFile? picked = mediaType == 'video'
          ? await _picker.pickVideo(source: source)
          : await _picker.pickImage(source: source, imageQuality: 85);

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

      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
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
            '${mediaType == 'video' ? 'Video' : 'Foto'} "$fileName" siap dikirim (file tetap di HP Anda).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyiapkan media: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _downloadOrOpenGroupMedia({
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
      setState(() => _downloadedLocalPaths[msgId] = savedPath);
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
      if (mounted) setState(() => _downloadingMsgIds.remove(msgId));
    }
  }

  Widget _buildGroupMediaCard({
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
      margin: const EdgeInsets.only(top: 4, bottom: 4),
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
                height: 130,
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
                size: 20,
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
                        fontSize: 12.5,
                        color: isMe ? Colors.white : (isDark ? Colors.white : const Color(0xFF12161C)),
                      ),
                    ),
                    Text(
                      '$sizeLabel • Tanpa server (lokal ke HP)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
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
                  : () => _downloadOrOpenGroupMedia(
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

  @override
  void dispose() {
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = _chatService.currentUid;
    final isDark = appThemeService.isDarkMode;
    final peerBubble = isDark ? const Color(0xFF232A35) : Colors.white;
    final peerTextColor = isDark ? Colors.white : const Color(0xFF12161C);
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;

    return Scaffold(
      appBar: AppBar(title: Text('Grup — ${widget.groupName}')),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamGroupMessages(widget.groupId),
              builder: (context, snapshot) {
                final msgs = snapshot.data ?? [];
                if (msgs.isNotEmpty) {
                  _checkIncoming(msgs, myUid);
                }
                if (msgs.isEmpty) {
                  return const Center(child: Text('Belum ada pesan di grup ini.'));
                }
                return ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(12),
                  itemCount: msgs.length,
                  itemBuilder: (context, index) {
                    final m = msgs[index];
                    final msgId = (m['id'] ?? '').toString();
                    final senderUid = (m['senderUid'] ?? '').toString();
                    final senderName = (m['senderName'] ?? 'Anggota').toString();
                    final text = (m['text'] ?? '').toString();
                    final type = (m['type'] ?? 'text').toString();
                    final isPing = m['isPing'] == true;
                    final isMe = senderUid == myUid;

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
                            if (!isMe)
                              Text(
                                senderName,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFF27624)),
                              ),
                            if (isMediaMsg)
                              _buildGroupMediaCard(
                                msgId: msgId,
                                mediaType: effectiveMediaType,
                                mediaName: mediaName,
                                senderLocalPath: senderLocalPath,
                                mediaSizeBytes: mediaSizeBytes,
                                thumbBase64: thumbBase64,
                                isMe: isMe,
                                isDark: isDark,
                              ),
                            Text(
                              text,
                              style: TextStyle(
                                color: (isPing || isMe) ? Colors.white : peerTextColor,
                                fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                fontSize: isPing ? 16 : (isMediaMsg ? 13 : 14),
                              ),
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
                  onPressed: _isSending ? null : _showGroupMediaPickerSheet,
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF27624),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () => _send(isPing: true),
                  child: const Text('PING!!!', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    onTap: () {
                      if (_showEmoji) setState(() => _showEmoji = false);
                    },
                    decoration: const InputDecoration(
                      hintText: 'Tulis pesan grup...',
                      border: InputBorder.none,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send_rounded, color: Color(0xFF0098DA)),
                  onPressed: () => _send(isPing: false),
                ),
              ],
            ),
          ),
          if (_showEmoji)
            EmojiPickerBar(
              isDark: isDark,
              onEmojiSelected: _insertEmoji,
            ),
        ],
      ),
    );
  }
}
