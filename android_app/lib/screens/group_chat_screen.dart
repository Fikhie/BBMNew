import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';
import 'emoji_picker_bar.dart';
import 'group_info_screen.dart';

class GroupChatScreen extends StatefulWidget {
  final String groupId;
  final String groupName;
  final String myName;
  final String myPin;
  final String? initialPhotoBase64;
  final List<Map<String, dynamic>> initialMembers;
  final List<String> initialAdminPins;

  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.myName,
    this.myPin = '',
    this.initialPhotoBase64,
    this.initialMembers = const [],
    this.initialAdminPins = const [],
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
  final Set<String> _seenMsgIds = {};
  bool _initialized = false;
  bool _showEmoji = false;
  bool _showMoreMenu = false;
  int _lastMsgCount = 0;

  late String _currentGroupName;
  String? _currentPhotoBase64;
  late List<Map<String, dynamic>> _currentMembers;
  late List<String> _currentAdminPins;

  @override
  void initState() {
    super.initState();
    _currentGroupName = widget.groupName;
    _currentPhotoBase64 = widget.initialPhotoBase64;
    _currentMembers = widget.initialMembers.map((m) => Map<String, dynamic>.from(m)).toList();
    _currentAdminPins = List<String>.from(widget.initialAdminPins);
  }

  Future<void> _openGroupInfo() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => GroupInfoScreen(
          groupId: widget.groupId,
          initialGroupName: _currentGroupName,
          initialPhotoBase64: _currentPhotoBase64,
          initialMembers: _currentMembers,
          initialAdminPins: _currentAdminPins,
          currentUserPin: widget.myPin,
          currentUserName: widget.myName,
        ),
      ),
    );

    if (result != null && mounted) {
      if (result['deleted'] == true) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        if (result['groupName'] != null && result['groupName'].toString().trim().isNotEmpty) {
          _currentGroupName = result['groupName'].toString().trim();
        }
        if (result['photoBase64'] != null) {
          _currentPhotoBase64 = result['photoBase64']?.toString();
        }
        if (result['members'] is List) {
          _currentMembers = (result['members'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        if (result['adminPins'] is List) {
          _currentAdminPins = (result['adminPins'] as List)
              .map((e) => e.toString())
              .toList();
        }
      });
    }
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
    setState(() {
      _showMoreMenu = false;
    });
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

  Future<void> _sendGroupPhoto() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 72,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      final b64 = base64Encode(bytes);
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'Foto',
        mediaType: 'photo',
        mediaBase64: b64,
      );
      _scrollToBottom(jump: false);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim foto grup: $e')),
      );
    }
  }

  Future<void> _sendGroupVideo() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 30),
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
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'Video: ${picked.name}',
        mediaType: 'video',
      );
      _scrollToBottom(jump: false);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim video grup: $e')),
      );
    }
  }

  Future<void> _sendGroupFile() async {
    setState(() => _showMoreMenu = false);
    try {
      final result = await FilePicker.platform.pickFiles(withData: false);
      if (result == null || result.files.isEmpty) return;
      final pf = result.files.first;
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'File: ${pf.name}',
        mediaType: 'file',
      );
      _scrollToBottom(jump: false);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim file grup: $e')),
      );
    }
  }

  Widget _buildMoreMenuPopup(bool isDark) {
    final menuBg = isDark ? const Color(0xFF1C2430) : Colors.white;
    final textCol = isDark ? Colors.white : const Color(0xFF12161C);

    return Align(
      alignment: Alignment.bottomRight,
      child: Container(
        margin: const EdgeInsets.only(right: 12, bottom: 8),
        width: 190,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: menuBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFFF27624),
                borderRadius: BorderRadius.circular(10),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _send(isPing: true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.notifications_active_rounded, color: Colors.white, size: 20),
                      SizedBox(width: 10),
                      Text(
                        'PING!!!',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: Icon(Icons.location_on_rounded, color: textCol, size: 20),
              title: Text('Lokasi', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)),
              onTap: () async {
                setState(() => _showMoreMenu = false);
                await _chatService.sendGroupMessage(
                  groupId: widget.groupId,
                  senderName: widget.myName,
                  text: 'Lokasi: Berbagi lokasi grup tau',
                );
              },
            ),
            ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: Icon(Icons.perm_contact_cal_rounded, color: textCol, size: 20),
              title: Text('Kontak', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)),
              onTap: () async {
                setState(() => _showMoreMenu = false);
                await _chatService.sendGroupMessage(
                  groupId: widget.groupId,
                  senderName: widget.myName,
                  text: 'Kontak: ${widget.myName}',
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionTile({
    required IconData icon,
    required String label,
    required Color circleColor,
    required VoidCallback onTap,
    bool isActive = false,
  }) {
    final isDark = appThemeService.isDarkMode;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: circleColor,
                  shape: BoxShape.circle,
                  border: isActive ? Border.all(color: Colors.white, width: 2) : null,
                ),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
            ],
          ),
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
    final isDark = appThemeService.isDarkMode;
    final peerBubble = isDark ? const Color(0xFF232A35) : Colors.white;
    final peerTextColor = isDark ? Colors.white : const Color(0xFF12161C);
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;
    final actionRowBg = isDark ? const Color(0xFF141920) : const Color(0xFFF3F6F9);

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: _openGroupInfo,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  'Grup — $_currentGroupName',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down_rounded, size: 22),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline_rounded),
            tooltip: 'Info & Pengaturan Group',
            onPressed: _openGroupInfo,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                StreamBuilder<List<Map<String, dynamic>>>(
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
                        final type = (m['type'] ?? 'text').toString();
                        final mediaBase64 = (m['mediaBase64'] ?? '').toString();
                        final isPing = m['isPing'] == true;
                        final isMe = senderUid == myUid;

                        Widget bodyWidget;
                        if (type == 'photo' && mediaBase64.isNotEmpty) {
                          try {
                            bodyWidget = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    base64Decode(mediaBase64),
                                    width: 190,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                if (text.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    text,
                                    style: TextStyle(
                                      color: isMe ? Colors.white : peerTextColor,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ],
                            );
                          } catch (_) {
                            bodyWidget = Text(
                              text,
                              style: TextStyle(color: (isPing || isMe) ? Colors.white : peerTextColor),
                            );
                          }
                        } else {
                          bodyWidget = Text(
                            text,
                            style: TextStyle(
                              color: (isPing || isMe) ? Colors.white : peerTextColor,
                              fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                              fontSize: isPing ? 16 : 14,
                            ),
                          );
                        }

                        return Align(
                          alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                          child: InkWell(
                            onTap: () {
                              if (_showMoreMenu) setState(() => _showMoreMenu = false);
                            },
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
                                  bodyWidget,
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                if (_showMoreMenu) _buildMoreMenuPopup(isDark),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: inputBarBg,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF12161C) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: TextField(
                      controller: _msgCtrl,
                      onTap: () {
                        if (_showEmoji || _showMoreMenu) {
                          setState(() {
                            _showEmoji = false;
                            _showMoreMenu = false;
                          });
                        }
                      },
                      onSubmitted: (_) => _send(isPing: false),
                      decoration: const InputDecoration(
                        hintText: 'Tulis pesan grup...',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: const Color(0xFF0098DA),
                  child: IconButton(
                    icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                    onPressed: () => _send(isPing: false),
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: actionRowBg,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                _buildQuickActionTile(
                  icon: Icons.emoji_emotions_rounded,
                  label: 'Emoji',
                  circleColor: const Color(0xFFEAB308),
                  isActive: _showEmoji,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    setState(() {
                      _showEmoji = !_showEmoji;
                      _showMoreMenu = false;
                    });
                  },
                ),
                _buildQuickActionTile(
                  icon: Icons.photo_rounded,
                  label: 'Foto',
                  circleColor: const Color(0xFFF27624),
                  onTap: _sendGroupPhoto,
                ),
                _buildQuickActionTile(
                  icon: Icons.videocam_rounded,
                  label: 'Video',
                  circleColor: const Color(0xFF0098DA),
                  onTap: _sendGroupVideo,
                ),
                _buildQuickActionTile(
                  icon: Icons.attach_file_rounded,
                  label: 'File',
                  circleColor: const Color(0xFF10B981),
                  onTap: _sendGroupFile,
                ),
                _buildQuickActionTile(
                  icon: Icons.more_horiz_rounded,
                  label: 'Lainnya',
                  circleColor: isDark ? const Color(0xFF334155) : const Color(0xFF64748B),
                  isActive: _showMoreMenu,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    setState(() {
                      _showMoreMenu = !_showMoreMenu;
                      _showEmoji = false;
                    });
                  },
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
