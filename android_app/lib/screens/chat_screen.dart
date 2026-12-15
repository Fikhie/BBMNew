import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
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
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  bool _showEmoji = false;
  int _lastCount = 0;
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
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
        await _chatService.sendMessage(
          peerUid: widget.peerUid,
          text: 'Pesan suara (${duration}s)',
          audioBase64: b64,
          audioDurationSec: duration,
        );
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
          PopupMenuButton<String>(
            tooltip: 'Menu Opsi Chat',
            icon: const Icon(Icons.arrow_drop_down_rounded, size: 28),
            onSelected: (value) async {
              if (value == 'ping') {
                await _sendPing();
              } else if (value == 'delete_chat') {
                await _deleteCurrentChat();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'ping',
                child: Row(
                  children: [
                    Icon(Icons.notifications_active_rounded, color: Color(0xFFF27624), size: 20),
                    SizedBox(width: 10),
                    Text('PING!!!', style: TextStyle(fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'delete_chat',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                    SizedBox(width: 10),
                    Text('Hapus Chat'),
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
                  return const Center(child: Text('Mulai percakapan, kirim voice, atau kirim PING dari menu atas.'));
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
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            color: const Color(0xFF1A2028),
            child: Row(
              children: [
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
