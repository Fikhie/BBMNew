import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final Set<String> _seenMsgIds = {};
  final Set<String> _selectedIds = {};
  bool _initialized = false;
  bool _showEmoji = false;
  bool _showMoreMenu = false;
  bool _showSearch = false;
  String _searchQuery = '';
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
        if (result['photoBase64'] != null) _currentPhotoBase64 = result['photoBase64']?.toString();
        if (result['members'] is List) {
          _currentMembers = (result['members'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
        if (result['adminPins'] is List) {
          _currentAdminPins = (result['adminPins'] as List).map((e) => e.toString()).toList();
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
        _scrollCtrl.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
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
      final isPing = m['isPing'] == true;
      if (isPing) {
        Vibration.hasVibrator().then((v) {
          if (v == true) Vibration.vibrate(duration: 350);
        });
      }
      final uniqueKey = 'group:${widget.groupId}:$id';
      if (!FirebaseChatService.canPlayNotificationForMessage(uniqueKey)) continue;
      _soundService.playChatNotification(isPing: isPing);
    }
  }

  void _insertEmoji(String emoji) {
    final text = _msgCtrl.text;
    final sel = _msgCtrl.selection;
    if (sel.isValid && sel.start >= 0 && sel.end >= 0) {
      final next = text.replaceRange(sel.start, sel.end, emoji);
      _msgCtrl.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: sel.start + emoji.length));
    } else {
      _msgCtrl.text = '$text$emoji';
      _msgCtrl.selection = TextSelection.collapsed(offset: _msgCtrl.text.length);
    }
  }

  Future<void> _send({bool isPing = false}) async {
    final text = _msgCtrl.text.trim();
    if (!isPing && text.isEmpty) return;
    if (!isPing) _msgCtrl.clear();
    setState(() => _showMoreMenu = false);
    if (isPing && (await Vibration.hasVibrator() ?? false)) {
      Vibration.vibrate(duration: 350);
    }
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: isPing ? 'PING!!!' : text,
      isPing: isPing,
    );
    _scrollToBottom(jump: false);
  }

  Future<bool?> _showMediaPreviewDialog({
    required String title,
    required String subtitle,
    Uint8List? imageBytes,
    String videoQuality = 'HD',
    void Function(String)? onQualityChanged,
  }) {
    String q = videoQuality;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (imageBytes != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(imageBytes, height: 180, fit: BoxFit.cover),
                )
              else
                const Icon(Icons.perm_media_rounded, size: 64, color: Color(0xFF0098DA)),
              const SizedBox(height: 8),
              Text(subtitle, textAlign: TextAlign.center),
              if (onQualityChanged != null) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: q,
                  decoration: const InputDecoration(labelText: 'Kualitas Kompresi Video', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'HD', child: Text('HD (720p)')),
                    DropdownMenuItem(value: '480', child: Text('480p')),
                  ],
                  onChanged: (val) {
                    if (val == null) return;
                    setLocal(() => q = val);
                    onQualityChanged(val);
                  },
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kirim')),
          ],
        ),
      ),
    );
  }

  Future<void> _sendGroupPhoto() async {
    setState(() => _showMoreMenu = false);
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final bytes = await File(picked.path).readAsBytes();
    final ok = await _showMediaPreviewDialog(
      title: 'Preview Foto',
      subtitle: picked.name,
      imageBytes: bytes,
    );
    if (ok != true) return;
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: 'Foto',
      mediaType: 'photo',
      mediaBase64: base64Encode(bytes),
      mediaName: picked.name,
    );
    _scrollToBottom(jump: false);
  }

  Future<void> _sendGroupVideo() async {
    setState(() => _showMoreMenu = false);
    final picked = await _picker.pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    String quality = 'HD';
    final ok = await _showMediaPreviewDialog(
      title: 'Preview Video',
      subtitle: picked.name,
      videoQuality: quality,
      onQualityChanged: (v) => quality = v,
    );
    if (ok != true) return;
    final bytes = await File(picked.path).readAsBytes();
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: 'Video ($quality): ${picked.name}',
      mediaType: 'video',
      mediaBase64: base64Encode(bytes),
      mediaName: picked.name,
    );
    _scrollToBottom(jump: false);
  }

  Future<void> _sendGroupFile() async {
    setState(() => _showMoreMenu = false);
    final result = await FilePicker.platform.pickFiles(withData: true);
    if (result == null || result.files.isEmpty) return;
    final pf = result.files.first;
    final ok = await _showMediaPreviewDialog(title: 'Preview File', subtitle: pf.name);
    if (ok != true) return;
    final bytes = pf.bytes ?? (pf.path != null ? await File(pf.path!).readAsBytes() : <int>[]);
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: 'File: ${pf.name}',
      mediaType: 'file',
      mediaBase64: base64Encode(bytes),
      mediaName: pf.name,
    );
    _scrollToBottom(jump: false);
  }

  void _toggleSelect(String id) {
    if (id.isEmpty) return;
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _handleSelectionAction(String action, List<Map<String, dynamic>> msgs) async {
    final chosen = msgs.where((m) => _selectedIds.contains((m['id'] ?? '').toString())).toList();
    if (chosen.isEmpty) return;
    if (action == 'copy') {
      final joined = chosen.map((m) => (m['text'] ?? '').toString()).join('\n');
      await Clipboard.setData(ClipboardData(text: joined));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pesan disalin.')));
    } else if (action == 'forward') {
      final joined = chosen.map((m) => (m['text'] ?? '').toString()).join('\n');
      await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: 'Diteruskan: $joined');
    } else if (action == 'delete') {
      for (final m in chosen) {
        final id = (m['id'] ?? '').toString();
        if (id.isNotEmpty) {
          await _chatService.deleteMessagesForMeOnly(widget.groupId, [id]);
        }
      }
    }
    if (mounted) setState(() => _selectedIds.clear());
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _searchCtrl.dispose();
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
        title: _selectedIds.isNotEmpty
            ? Text('${_selectedIds.length} dipilih')
            : GestureDetector(
                onTap: _openGroupInfo,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text('Grup — $_currentGroupName', overflow: TextOverflow.ellipsis)),
                    const Icon(Icons.arrow_drop_down_rounded),
                  ],
                ),
              ),
        actions: [
          if (_selectedIds.isEmpty) ...[
            IconButton(
              icon: Icon(_showSearch ? Icons.close : Icons.search),
              onPressed: () => setState(() {
                _showSearch = !_showSearch;
                if (!_showSearch) {
                  _searchCtrl.clear();
                  _searchQuery = '';
                }
              }),
            ),
            IconButton(icon: const Icon(Icons.info_outline_rounded), onPressed: _openGroupInfo),
          ],
        ],
      ),
      body: Column(
        children: [
          if (_showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Cari chat atau pesan di grup...',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ),
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamGroupMessages(widget.groupId),
              builder: (context, snapshot) {
                final allMsgs = snapshot.data ?? [];
                if (allMsgs.isNotEmpty) _checkIncoming(allMsgs, myUid);
                final msgs = _searchQuery.isEmpty
                    ? allMsgs
                    : allMsgs.where((m) => (m['text'] ?? '').toString().toLowerCase().contains(_searchQuery)).toList();

                return Column(
                  children: [
                    if (_selectedIds.isNotEmpty)
                      Container(
                        color: const Color(0xFF172230),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        child: Row(
                          children: [
                            Text('${_selectedIds.length} pesan dipilih', style: const TextStyle(color: Colors.white)),
                            const Spacer(),
                            PopupMenuButton<String>(
                              icon: const Icon(Icons.more_vert, color: Colors.white),
                              onSelected: (a) => _handleSelectionAction(a, allMsgs),
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'copy', child: Text('Copy')),
                                PopupMenuItem(value: 'forward', child: Text('Teruskan')),
                                PopupMenuItem(value: 'delete', child: Text('Hapus')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: msgs.isEmpty
                          ? const Center(child: Text('Belum ada pesan di grup ini.'))
                          : ListView.builder(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.all(12),
                              itemCount: msgs.length,
                              itemBuilder: (context, index) {
                                final m = msgs[index];
                                final id = (m['id'] ?? '').toString();
                                final senderUid = (m['senderUid'] ?? '').toString();
                                final senderName = (m['senderName'] ?? 'Anggota').toString();
                                final text = (m['text'] ?? '').toString();
                                final isPing = m['isPing'] == true;
                                final isMe = senderUid == myUid;
                                final checked = _selectedIds.contains(id);

                                return Align(
                                  alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                                  child: InkWell(
                                    onLongPress: () => _toggleSelect(id),
                                    onTap: () {
                                      if (_selectedIds.isNotEmpty) _toggleSelect(id);
                                    },
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: checked
                                            ? const Color(0xFF0098DA)
                                            : (isPing ? const Color(0xFFF27624) : (isMe ? const Color(0xFF005C8A) : peerBubble)),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          if (!isMe)
                                            Text(senderName, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFF27624))),
                                          Text(
                                            text,
                                            style: TextStyle(
                                              color: (isPing || isMe || checked) ? Colors.white : peerTextColor,
                                              fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: inputBarBg,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    onSubmitted: (_) => _send(isPing: false),
                    decoration: const InputDecoration(hintText: 'Tulis pesan grup...', border: InputBorder.none),
                  ),
                ),
                IconButton(icon: const Icon(Icons.notifications_active_rounded, color: Color(0xFFF27624)), onPressed: () => _send(isPing: true)),
                CircleAvatar(
                  backgroundColor: const Color(0xFF0098DA),
                  child: IconButton(icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20), onPressed: () => _send(isPing: false)),
                ),
              ],
            ),
          ),
          Container(
            color: actionRowBg,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                Expanded(child: IconButton(icon: const Icon(Icons.emoji_emotions_rounded), onPressed: () => setState(() => _showEmoji = !_showEmoji))),
                Expanded(child: IconButton(icon: const Icon(Icons.photo_rounded), onPressed: _sendGroupPhoto)),
                Expanded(child: IconButton(icon: const Icon(Icons.videocam_rounded), onPressed: _sendGroupVideo)),
                Expanded(child: IconButton(icon: const Icon(Icons.attach_file_rounded), onPressed: _sendGroupFile)),
              ],
            ),
          ),
          if (_showEmoji) EmojiPickerBar(isDark: isDark, onEmojiSelected: _insertEmoji),
        ],
      ),
    );
  }
}
