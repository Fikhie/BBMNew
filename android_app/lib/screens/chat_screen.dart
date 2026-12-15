import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';
import 'call_screen.dart';
import 'emoji_picker_bar.dart';

class ChatScreen extends StatefulWidget {
  final String peerUid;
  final String peerName;
  final String peerPin;
  final String? replyToStatusId;
  final String? replyToStatusContent;
  final String? replyToStatusAuthor;
  final String? replyToStatusMood;

  const ChatScreen({
    super.key,
    required this.peerUid,
    required this.peerName,
    required this.peerPin,
    this.replyToStatusId,
    this.replyToStatusContent,
    this.replyToStatusAuthor,
    this.replyToStatusMood,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();
  final Set<String> _seenMsgIds = {};
  bool _initialized = false;
  bool _isRecording = false;
  bool _showEmoji = false;
  DateTime? _recordStart;
  String? _playingMsgId;
  int _lastMsgCount = 0;

  String? _pendingStatusId;
  String? _pendingStatusContent;
  String? _pendingStatusAuthor;
  String? _pendingStatusMood;

  @override
  void initState() {
    super.initState();
    if (widget.replyToStatusId != null && widget.replyToStatusId!.trim().isNotEmpty) {
      _pendingStatusId = widget.replyToStatusId!.trim();
      _pendingStatusContent = (widget.replyToStatusContent ?? '').trim();
      _pendingStatusAuthor = (widget.replyToStatusAuthor ?? widget.peerName).trim();
      _pendingStatusMood = (widget.replyToStatusMood ?? '').trim();
    }
    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playingMsgId = null);
    });
  }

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

  void _checkIncomingMessages(List<Map<String, dynamic>> msgs, String myUid) {
    final ids = msgs.map((m) => (m['id'] ?? '').toString()).where((id) => id.isNotEmpty).toSet();
    if (!_initialized) {
      _seenMsgIds.addAll(ids);
      _initialized = true;
      _lastMsgCount = msgs.length;
      _scrollToBottom(jump: true);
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
      if (id.isNotEmpty && senderUid != myUid && status != 'R') {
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
    final text = _msgCtrl.text.trim();
    if (!isPing && text.isEmpty) return;
    if (!isPing) _msgCtrl.clear();

    final statusId = _pendingStatusId;
    final statusContent = _pendingStatusContent;
    final statusAuthor = _pendingStatusAuthor;
    final statusMood = _pendingStatusMood;

    if (!isPing) {
      setState(() {
        _pendingStatusId = null;
        _pendingStatusContent = null;
        _pendingStatusAuthor = null;
        _pendingStatusMood = null;
      });
    }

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
  }

  Future<void> _toggleVoiceNote() async {
    if (_isRecording) {
      final path = await _audioRecorder.stop();
      final sec = _recordStart != null
          ? DateTime.now().difference(_recordStart!).inSeconds.clamp(1, 120)
          : 1;
      setState(() {
        _isRecording = false;
        _recordStart = null;
      });
      if (path != null && File(path).existsSync()) {
        final bytes = await File(path).readAsBytes();
        final b64 = base64Encode(bytes);
        await _chatService.sendMessage(
          peerUid: widget.peerUid,
          text: 'Pesan suara (${sec}s)',
          audioBase64: b64,
          audioDurationSec: sec,
        );
        _scrollToBottom(jump: false);
      }
    } else {
      final hasPerm = await _audioRecorder.hasPermission();
      if (!hasPerm) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Izin mikrofon diperlukan untuk voice note.')),
        );
        return;
      }
      final dir = await getTemporaryDirectory();
      final filePath = '${dir.path}/tau_vn_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _audioRecorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 22050),
        path: filePath,
      );
      setState(() {
        _isRecording = true;
        _recordStart = DateTime.now();
      });
    }
  }

  Future<void> _playVoice(String msgId, String audioBase64) async {
    if (audioBase64.isEmpty) return;
    if (_playingMsgId == msgId) {
      await _audioPlayer.stop();
      setState(() => _playingMsgId = null);
      return;
    }
    final bytes = base64Decode(audioBase64);
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/play_$msgId.m4a');
    await file.writeAsBytes(bytes, flush: true);
    setState(() => _playingMsgId = msgId);
    await _audioPlayer.play(DeviceFileSource(file.path));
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
          ),
          if (content.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              content,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isMe
                    ? Colors.white.withOpacity(0.92)
                    : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPendingStatusBanner(bool isDark) {
    final hasPending = _pendingStatusId != null && _pendingStatusId!.isNotEmpty;
    if (!hasPending) return const SizedBox.shrink();

    final author = (_pendingStatusAuthor ?? widget.peerName).trim();
    final content = (_pendingStatusContent ?? '').trim();
    final mood = (_pendingStatusMood ?? '').trim();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2633) : const Color(0xFFFFF7ED),
        border: Border(
          top: BorderSide(color: isDark ? Colors.white12 : Colors.black12),
          left: const BorderSide(color: Color(0xFFF27624), width: 4),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.track_changes_rounded, color: Color(0xFFF27624), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Membalas status $author${mood.isNotEmpty ? ' ($mood)' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFF27624),
                  ),
                ),
                if (content.isNotEmpty)
                  Text(
                    content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: 'Batalkan kutipan status',
            onPressed: () {
              setState(() {
                _pendingStatusId = null;
                _pendingStatusContent = null;
                _pendingStatusAuthor = null;
                _pendingStatusMood = null;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    final isRead = status == 'R';
    return Text(
      isRead ? 'R' : 'D',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.bold,
        color: isRead ? const Color(0xFF7CE8FF) : Colors.white70,
      ),
    );
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _audioRecorder.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final isDark = appThemeService.isDarkMode;
    final chatBg = isDark ? const Color(0xFF0F1318) : const Color(0xFFEAF0F6);
    final peerBubble = isDark ? const Color(0xFF232A35) : Colors.white;
    final peerTextColor = isDark ? Colors.white : const Color(0xFF12161C);
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.peerName, style: const TextStyle(fontSize: 16)),
            Text('PIN: ${widget.peerPin}', style: const TextStyle(fontSize: 11)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.call_rounded),
            tooltip: 'Telpon',
            onPressed: () => _openCall(false),
          ),
          IconButton(
            icon: const Icon(Icons.videocam_rounded),
            tooltip: 'Video Call',
            onPressed: () => _openCall(true),
          ),
        ],
      ),
      body: Container(
        color: chatBg,
        child: Column(
          children: [
            Expanded(
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _chatService.streamMessages(widget.peerUid),
                builder: (context, snapshot) {
                  final msgs = snapshot.data ?? [];
                  if (msgs.isNotEmpty) {
                    _checkIncomingMessages(msgs, myUid);
                  }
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
                              else
                                Text(
                                  text,
                                  style: TextStyle(
                                    color: (isPing || isMe) ? Colors.white : peerTextColor,
                                    fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                    fontSize: isPing ? 16 : 14,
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
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF27624),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () => _sendText(isPing: true),
                    child: const Text('PING!!!', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _msgCtrl,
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
                    onPressed: () => _sendText(isPing: false),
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
      ),
    );
  }
}
