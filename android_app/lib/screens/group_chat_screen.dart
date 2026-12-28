import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';
import 'emoji_picker_bar.dart';

class GroupChatScreen extends StatefulWidget {
  final String groupId;
  final String groupName;
  final String? groupDescription;
  final String? myName;

  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    this.groupDescription,
    this.myName,
  });

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  int _lastCount = 0;
  String _lastMsgId = '';
  bool _initialScrolled = false;

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  String? _playingMsgId;
  final Set<String> _notifiedMsgIds = {};
  bool _initializedStream = false;

  bool _showEmoji = false;

  Uint8List? _tryDecodeBase64(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  bool _isNearBottom() {
    if (!_scrollCtrl.hasClients) return true;
    final pos = _scrollCtrl.position;
    return (pos.maxScrollExtent - pos.pixels) <= 240;
  }

  void _scrollToBottom({bool animated = true, bool force = false}) {
    void jumpOrAnimate() {
      if (!_scrollCtrl.hasClients) return;
      final target = _scrollCtrl.position.maxScrollExtent;
      if (target <= 0) return;
      if (!animated) {
        _scrollCtrl.jumpTo(target);
      } else {
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (force || !_initialScrolled || _isNearBottom()) {
        jumpOrAnimate();
        Future.delayed(const Duration(milliseconds: 90), () {
          if (mounted) jumpOrAnimate();
        });
      }
    });
  }

  void _handleIncomingSound(List<Map<String, dynamic>> msgs, String myUid) {
    final currentIds = msgs
        .map((m) => (m['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet();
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
      final uniqueKey = 'group:${widget.groupId}:$msgId';
      if (!FirebaseChatService.canPlayNotificationForMessage(uniqueKey)) continue;
      final isPing = m['isPing'] == true;
      if (isPing) {
        Vibration.hasVibrator().then((v) {
          if (v == true) Vibration.vibrate(duration: 350);
        });
      }
      _soundService.playChatNotification(isPing: isPing);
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

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();
    setState(() => _showEmoji = false);
    try {
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: text,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      _msgCtrl.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Pesan grup gagal terkirim: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _sendPhoto() async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 72,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'Foto',
        mediaType: 'photo',
        mediaBase64: base64Encode(bytes),
        mediaName: picked.name,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim foto: $e')),
      );
    }
  }

  Future<void> _sendFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(withData: true);
      if (result == null || result.files.isEmpty) return;
      final pf = result.files.first;
      List<int>? rawBytes = pf.bytes;
      if (rawBytes == null && pf.path != null) {
        rawBytes = await File(pf.path!).readAsBytes();
      }
      if (rawBytes == null || rawBytes.isEmpty) return;
      if (rawBytes.length > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2.5 MB).')),
        );
        return;
      }
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'File: ${pf.name}',
        mediaType: 'file',
        mediaBase64: base64Encode(rawBytes),
        mediaName: pf.name,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim file: $e')),
      );
    }
  }

  Future<void> _sendPing() async {
    if (await Vibration.hasVibrator() ?? false) {
      Vibration.vibrate(duration: 350);
    }
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: 'PING!!!',
      isPing: true,
    );
    _scrollToBottom(force: true);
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
        await _chatService.sendGroupMessage(
          groupId: widget.groupId,
          senderName: widget.myName,
          text: 'Pesan suara (${duration}s)',
          audioBase64: base64Encode(bytes),
          audioDurationSec: duration,
        );
        _scrollToBottom(force: true);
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
    final filePath = '${dir.path}/group_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100),
      path: filePath,
    );

    setState(() {
      _isRecording = true;
      _recordSec = 0;
      _showEmoji = false;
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
      final tempFile = File('${dir.path}/group_play_$msgId.m4a');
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

  Future<void> _confirmDeleteGroup() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Grup'),
        content: Text('Hapus grup "${widget.groupName}" beserta riwayat pesannya?'),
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
      await _chatService.deleteGroup(widget.groupId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Grup berhasil dihapus.')),
      );
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus grup: $e')),
      );
    }
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = _chatService.currentUid;
    final isDark = appThemeService.isDarkMode;
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;
    final actionRowBg = isDark ? const Color(0xFF141920) : const Color(0xFFF3F6F9);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.groupName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            if ((widget.groupDescription ?? '').trim().isNotEmpty)
              Text(
                widget.groupDescription!.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_active_rounded),
            tooltip: 'Kirim PING ke Grup',
            onPressed: _sendPing,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Hapus Grup',
            onPressed: _confirmDeleteGroup,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamGroupMessages(widget.groupId),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Gagal memuat pesan grup: ${snapshot.error}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }

                final msgs = snapshot.data ?? [];
                if (msgs.isNotEmpty) {
                  final newestId = (msgs.last['id'] ?? '').toString();
                  final hasNewMsg = !_initialScrolled ||
                      msgs.length != _lastCount ||
                      (newestId.isNotEmpty && newestId != _lastMsgId);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _handleIncomingSound(msgs, myUid);
                    if (hasNewMsg) {
                      final isIncoming = newestId != _lastMsgId &&
                          (msgs.last['senderUid'] ?? '').toString() != myUid;
                      _lastCount = msgs.length;
                      _lastMsgId = newestId;
                      _scrollToBottom(animated: _initialScrolled, force: isIncoming);
                      _initialScrolled = true;
                    }
                  });
                }

                if (msgs.isEmpty) {
                  return const Center(
                    child: Text('Belum ada pesan di grup ini. Mulai obrolan pertama.'),
                  );
                }

                return ListView.builder(
                  controller: _scrollCtrl,
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.all(12),
                  itemCount: msgs.length,
                  itemBuilder: (context, index) {
                    final m = msgs[index];
                    final msgId = (m['id'] ?? '').toString();
                    final senderUid = (m['senderUid'] ?? '').toString();
                    final senderName = (m['senderName'] ?? 'Anggota').toString();
                    final isMe = senderUid == myUid;
                    final text = (m['text'] ?? '').toString();
                    final isPing = m['isPing'] == true;
                    final type = (m['type'] ?? 'text').toString();
                    final audioBase64 = (m['audioBase64'] ?? '').toString();
                    final mediaBase64 = (m['mediaBase64'] ?? '').toString();
                    final durationSec = (m['audioDurationSec'] ?? 0).toString();

                    Widget contentWidget;
                    if (type == 'voice') {
                      contentWidget = InkWell(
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
                      );
                    } else if (type == 'photo' && mediaBase64.isNotEmpty) {
                      final imgBytes = _tryDecodeBase64(mediaBase64);
                      contentWidget = imgBytes != null
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(imgBytes, width: 190, fit: BoxFit.cover),
                                ),
                                if (text.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(text, style: const TextStyle(color: Colors.white, fontSize: 12)),
                                ],
                              ],
                            )
                          : Text(text, style: const TextStyle(color: Colors.white));
                    } else {
                      contentWidget = Text(
                        text,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                          fontSize: isPing ? 16 : 14,
                        ),
                      );
                    }

                    return Align(
                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                        decoration: BoxDecoration(
                          color: isPing
                              ? const Color(0xFFF27624)
                              : (isMe ? const Color(0xFF005C8A) : const Color(0xFF232A35)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!isMe)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  senderName,
                                  style: const TextStyle(
                                    color: Colors.lightBlueAccent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            contentWidget,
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
                'Merekam voice grup... ${_recordSec}s (tekan ikon mic lagi untuk kirim)',
                style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: inputBarBg,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF12161C) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgCtrl,
                            textInputAction: TextInputAction.send,
                            onTap: () {
                              if (_showEmoji) setState(() => _showEmoji = false);
                            },
                            onSubmitted: (_) => _sendText(),
                            decoration: const InputDecoration(
                              hintText: 'Tulis pesan grup...',
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(_isRecording ? Icons.stop_rounded : Icons.mic_rounded),
                          color: _isRecording ? Colors.redAccent : const Color(0xFF0098DA),
                          tooltip: 'Voice',
                          onPressed: _toggleVoiceRecord,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: const Color(0xFF0098DA),
                  child: IconButton(
                    icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                    onPressed: _sendText,
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: actionRowBg,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: const Icon(Icons.emoji_emotions_rounded, color: Color(0xFFEAB308)),
                  tooltip: 'Emoji',
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    setState(() => _showEmoji = !_showEmoji);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.photo_rounded, color: Color(0xFFF27624)),
                  tooltip: 'Foto',
                  onPressed: _sendPhoto,
                ),
                IconButton(
                  icon: const Icon(Icons.attach_file_rounded, color: Color(0xFF10B981)),
                  tooltip: 'File',
                  onPressed: _sendFile,
                ),
                IconButton(
                  icon: const Icon(Icons.notifications_active_rounded, color: Color(0xFFF27624)),
                  tooltip: 'PING!!!',
                  onPressed: _sendPing,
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
