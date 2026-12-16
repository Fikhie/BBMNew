import 'package:flutter/material.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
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
  bool _initialized = false;
  bool _showEmoji = false;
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
      final uniqueKey = 'group:${widget.groupId}:$id';
      if (!FirebaseChatService.canPlayNotificationForMessage(uniqueKey)) continue;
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
    final text = _msgCtrl.text.trim();
    if (!isPing && text.isEmpty) return;
    if (!isPing) _msgCtrl.clear();
    if (isPing) {
      if (await Vibration.hasVibrator() ?? false) {
        Vibration.vibrate(duration: 300);
      }
    }
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: isPing ? 'PING!!!' : text,
      isPing: isPing,
    );
    _scrollToBottom(jump: false);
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
                    final senderUid = (m['senderUid'] ?? '').toString();
                    final senderName = (m['senderName'] ?? 'Anggota').toString();
                    final text = (m['text'] ?? '').toString();
                    final isPing = m['isPing'] == true;
                    final isMe = senderUid == myUid;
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
                            Text(
                              text,
                              style: TextStyle(
                                color: (isPing || isMe) ? Colors.white : peerTextColor,
                                fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                fontSize: isPing ? 16 : 14,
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
