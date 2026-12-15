import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';
import 'add_group_members_dialog.dart';
import 'emoji_picker_bar.dart';

class GroupChatScreen extends StatefulWidget {
  final String groupId;
  final String groupName;
  final String myName;
  final String initialPhotoBase64;
  final String ownerUid;

  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.myName,
    this.initialPhotoBase64 = '',
    this.ownerUid = '',
  });

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final Set<String> _seenMsgIds = {};
  StreamSubscription<List<Map<String, dynamic>>>? _msgSub;
  bool _initialized = false;
  bool _showEmoji = false;
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    _listenGroupMessages();
  }

  void _listenGroupMessages() {
    final myUid = _chatService.currentUid;
    _msgSub = _chatService.streamGroupMessages(widget.groupId).listen((msgs) {
      if (!mounted) return;
      final ids = msgs
          .map((m) => (m['id'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toSet();

      if (!_initialized) {
        _seenMsgIds.addAll(ids);
        _initialized = true;
        _lastMsgCount = msgs.length;
        if (msgs.isNotEmpty) _scrollToBottom(jump: true);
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
      await _soundService.playChatNotification(isPing: true);
    }
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: isPing ? 'PING!!!' : text,
      isPing: isPing,
    );
    _scrollToBottom(jump: false);
  }

  Future<void> _openAddMembersDialog(String currentGroupName) async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => AddGroupMembersDialog(
        groupId: widget.groupId,
        groupName: currentGroupName,
        chatService: _chatService,
      ),
    );
    if (added == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Anggota baru berhasil ditambahkan ke grup.')),
      );
    }
  }

  Future<void> _pickAndUpdateGroupPhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 640,
        maxHeight: 640,
        imageQuality: 75,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      final b64 = base64Encode(bytes);
      await _chatService.updateGroupPhoto(
        groupId: widget.groupId,
        photoBase64: b64,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto grup berhasil diperbarui.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengubah foto grup: $e')),
      );
    }
  }

  void _showChangeGroupPhotoSheet(bool hasPhoto) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0098DA)),
              title: Text(hasPhoto ? 'Ganti Foto dari Galeri' : 'Tambah Foto dari Galeri'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpdateGroupPhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF27624)),
              title: Text(hasPhoto ? 'Ganti Foto dengan Kamera' : 'Ambil Foto Kamera'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpdateGroupPhoto(ImageSource.camera);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                title: const Text('Hapus Foto Grup'),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await _chatService.updateGroupPhoto(
                      groupId: widget.groupId,
                      photoBase64: '',
                    );
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Foto grup dihapus.')),
                    );
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Gagal menghapus foto grup: $e')),
                    );
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showRenameGroupDialog(String currentName) {
    final ctrl = TextEditingController(text: currentName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti Nama Grup'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nama Grup Baru',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () async {
              final nextName = ctrl.text.trim();
              if (nextName.isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.updateGroupName(
                  groupId: widget.groupId,
                  newName: nextName,
                );
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Nama grup berhasil diperbarui.')),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Gagal mengganti nama grup: $e')),
                );
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteGroup(String currentName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Grup'),
        content: Text(
          'Hapus grup "$currentName" beserta seluruh riwayat pesannya? Tindakan ini tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus Grup'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _chatService.deleteGroup(widget.groupId);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Grup "$currentName" dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus grup: $e')),
      );
    }
  }

  Widget _buildGroupAvatar(String photoBase64, {double radius = 18}) {
    if (photoBase64.isNotEmpty) {
      try {
        final bytes = base64Decode(photoBase64);
        return CircleAvatar(
          radius: radius,
          backgroundImage: MemoryImage(bytes),
        );
      } catch (_) {}
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFF27624),
      child: Icon(Icons.groups_2_rounded, size: radius * 1.1, color: Colors.white),
    );
  }

  @override
  void dispose() {
    _msgSub?.cancel();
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
      appBar: AppBar(
        title: StreamBuilder<Map<String, dynamic>?>(
          stream: _chatService.streamGroupDetail(widget.groupId),
          builder: (context, groupSnap) {
            final detail = groupSnap.data;
            final currentName = (detail?['name'] ?? widget.groupName).toString();
            final photoB64 = (detail?['photoBase64'] ?? widget.initialPhotoBase64).toString();
            final membersRaw = detail?['members'];
            int memberCount = 0;
            if (membersRaw is Map) {
              memberCount = membersRaw.values.where((v) => v == true).length;
            }

            return Row(
              children: [
                GestureDetector(
                  onTap: () => _showChangeGroupPhotoSheet(photoB64.isNotEmpty),
                  child: _buildGroupAvatar(photoB64, radius: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        currentName,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (memberCount > 0)
                        Text(
                          '$memberCount anggota',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.normal),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        actions: [
          StreamBuilder<Map<String, dynamic>?>(
            stream: _chatService.streamGroupDetail(widget.groupId),
            builder: (context, groupSnap) {
              final detail = groupSnap.data;
              final currentName = (detail?['name'] ?? widget.groupName).toString();
              final photoB64 = (detail?['photoBase64'] ?? widget.initialPhotoBase64).toString();
              final ownerUid = (detail?['ownerUid'] ?? widget.ownerUid).toString().trim();
              final isOwner = ownerUid.isEmpty || ownerUid == myUid;

              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    tooltip: 'Tambah Anggota Grup',
                    onPressed: () => _openAddMembersDialog(currentName),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Opsi Grup',
                    onSelected: (val) {
                      if (val == 'photo') {
                        _showChangeGroupPhotoSheet(photoB64.isNotEmpty);
                      } else if (val == 'rename') {
                        _showRenameGroupDialog(currentName);
                      } else if (val == 'delete') {
                        _confirmDeleteGroup(currentName);
                      }
                    },
                    itemBuilder: (ctx) => [
                      PopupMenuItem(
                        value: 'photo',
                        child: Text(photoB64.isNotEmpty ? 'Ganti Foto Grup' : 'Tambah Foto Grup'),
                      ),
                      const PopupMenuItem(
                        value: 'rename',
                        child: Text('Ganti Nama Grup'),
                      ),
                      if (isOwner)
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Hapus Grup', style: TextStyle(color: Colors.redAccent)),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _chatService.streamGroupMessages(widget.groupId),
              builder: (context, snapshot) {
                final msgs = snapshot.data ?? [];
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
