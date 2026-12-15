import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vibration/vibration.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';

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
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  late String _currentGroupName;
  bool _compactingMedia = false;
  String? _pendingMediaType; // 'photo' | 'video'
  String? _pendingLocalPath;
  int _pendingSizeKb = 0;
  final Map<String, String> _localMediaCacheByMsgId = {};

  @override
  void initState() {
    super.initState();
    _currentGroupName = widget.groupName;
  }

  Future<String> _saveCompressedPhotoLocal(String rawPath) async {
    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${dir.path}/tau_group_media_local');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final targetFile = File('${targetDir.path}/gphoto_${DateTime.now().millisecondsSinceEpoch}.jpg');
    final bytes = await File(rawPath).readAsBytes();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile.path;
  }

  Future<String> _saveLocalVideoCopy(String rawPath) async {
    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${dir.path}/tau_group_media_local');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final ext = rawPath.split('.').last.toLowerCase();
    final safeExt = (ext == 'mp4' || ext == 'mov' || ext == 'mkv' || ext == '3gp') ? ext : 'mp4';
    final targetFile = File('${targetDir.path}/gvideo_${DateTime.now().millisecondsSinceEpoch}.$safeExt');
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

  void _showMediaPickerSheet() {
    if (_compactingMedia) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.image_rounded, color: Color(0xFF0098DA)),
              title: const Text('Foto (Dikompresi Lokal / Antar HP)'),
              onTap: () {
                Navigator.pop(ctx);
                _pickLocalAttachment('photo');
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded, color: Color(0xFFF27624)),
              title: const Text('Video (Ukuran Kecil / Antar HP)'),
              onTap: () {
                Navigator.pop(ctx);
                _pickLocalAttachment('video');
              },
            ),
          ],
        ),
      ),
    );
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

    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: isPing ? 'PING!!!' : text,
      isPing: isPing,
      mediaType: mediaTypeToSend,
      localMediaPath: localPathToSend,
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

  Future<void> _confirmClearLocalGroupHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Histori Grup di HP Ini'),
        content: const Text(
          'Hapus riwayat pesan grup ini hanya di HP Anda? Pesan di HP anggota lain tetap tersimpan selama belum dihapus sendiri.',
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
    await _chatService.clearGroupHistoryLocalOnly(widget.groupId);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Histori grup di HP ini dihapus (anggota lain tidak terdampak).')),
    );
  }

  Future<void> _editGroupNameDialog(String currentName) async {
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
              final next = ctrl.text.trim();
              if (next.isEmpty) return;
              Navigator.pop(ctx);
              try {
                await _chatService.updateGroupName(groupId: widget.groupId, newName: next);
                if (!mounted) return;
                setState(() => _currentGroupName = next);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Nama grup diperbarui.')),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Gagal ganti nama grup: $e')),
                );
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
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
      await _chatService.updateGroupPhoto(groupId: widget.groupId, photoBase64: b64);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto grup diperbarui.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal ganti foto grup: $e')),
      );
    }
  }

  void _showGroupPhotoSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0098DA)),
              title: const Text('Pilih Foto dari Galeri'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpdateGroupPhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFF27624)),
              title: const Text('Ambil Foto Kamera'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpdateGroupPhoto(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddMemberDialog(Map<String, dynamic> groupData) async {
    final existingMembers = groupData['members'] is Map
        ? Map<dynamic, dynamic>.from(groupData['members'] as Map)
        : <dynamic, dynamic>{};

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Anggota Grup'),
        content: SizedBox(
          width: double.maxFinite,
          height: 320,
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _chatService.streamContacts(),
            builder: (context, snap) {
              final contacts = snap.data ?? [];
              if (contacts.isEmpty) {
                return const Center(child: Text('Belum ada kontak untuk ditambahkan.'));
              }
              return ListView.separated(
                itemCount: contacts.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final c = contacts[index];
                  final uid = (c['uid'] ?? '').toString();
                  final name = (c['name'] ?? 'Kontak').toString();
                  final pin = (c['pin'] ?? '').toString();
                  final photo = (c['photoBase64'] ?? '').toString();
                  final alreadyInGroup = existingMembers[uid] == true ||
                      _chatService.isGroupMemberMap(groupData, uid);

                  return ListTile(
                    title: Text(name),
                    subtitle: Text(pin.isNotEmpty ? 'PIN: $pin' : uid),
                    trailing: alreadyInGroup
                        ? const Text('Anggota', style: TextStyle(color: Colors.grey, fontSize: 12))
                        : ElevatedButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              try {
                                await _chatService.addMemberToGroup(
                                  groupId: widget.groupId,
                                  memberUid: uid,
                                  memberName: name,
                                  memberPin: pin,
                                  memberPhotoBase64: photo,
                                );
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('$name ditambahkan ke grup.')),
                                );
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal menambah anggota: $e')),
                                );
                              }
                            },
                            child: const Text('Tambah'),
                          ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemoveMember(String targetUid, String targetName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluarkan Anggota'),
        content: Text('Keluarkan "$targetName" dari grup ini?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Keluarkan'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await _chatService.removeMemberFromGroup(
        groupId: widget.groupId,
        targetUid: targetUid,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$targetName dikeluarkan dari grup.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengeluarkan anggota: $e')),
      );
    }
  }

  Future<void> _confirmDeleteGroup() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Grup'),
        content: Text('Hapus permanen grup "$_currentGroupName" beserta seluruh pesannya?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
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

  List<Map<String, dynamic>> _extractMembers(Map<String, dynamic> groupData) {
    final result = <String, Map<String, dynamic>>{};
    final memberProfiles = groupData['memberProfiles'] is Map
        ? Map<dynamic, dynamic>.from(groupData['memberProfiles'] as Map)
        : <dynamic, dynamic>{};

    void addUidEntry(String uid, {String? name, String? pin, String? photo}) {
      final cleanUid = uid.trim();
      if (cleanUid.isEmpty) return;
      final isAdmin = _chatService.isGroupAdminMap(groupData, cleanUid);
      final isOwner = (groupData['ownerUid'] ?? '').toString().trim() == cleanUid;
      final prof = memberProfiles[cleanUid] is Map
          ? Map<dynamic, dynamic>.from(memberProfiles[cleanUid] as Map)
          : <dynamic, dynamic>{};

      final resolvedName = (prof['name'] ?? name ?? (cleanUid == _chatService.currentUid ? widget.myName : 'Anggota tau'))
          .toString()
          .trim();
      final resolvedPin = (prof['pin'] ?? pin ?? '').toString().trim().toUpperCase();
      final resolvedPhoto = (prof['photoBase64'] ?? photo ?? '').toString();

      result[cleanUid] = {
        'uid': cleanUid,
        'name': resolvedName.isEmpty ? 'Anggota tau' : resolvedName,
        'pin': resolvedPin,
        'photoBase64': resolvedPhoto,
        'isAdmin': isAdmin,
        'isOwner': isOwner,
      };
    }

    if (groupData['members'] is Map) {
      final membersMap = Map<dynamic, dynamic>.from(groupData['members'] as Map);
      for (final entry in membersMap.entries) {
        if (entry.value == true) {
          addUidEntry(entry.key.toString());
        }
      }
    }

    final ownerUid = (groupData['ownerUid'] ?? '').toString().trim();
    if (ownerUid.isNotEmpty) {
      addUidEntry(ownerUid);
    }

    if (groupData['admins'] is Map) {
      final adminsMap = Map<dynamic, dynamic>.from(groupData['admins'] as Map);
      for (final entry in adminsMap.entries) {
        if (entry.value == true) {
          addUidEntry(entry.key.toString());
        }
      }
    }

    final list = result.values.toList();
    list.sort((a, b) {
      final aAdmin = a['isAdmin'] == true ? 0 : 1;
      final bAdmin = b['isAdmin'] == true ? 0 : 1;
      if (aAdmin != bAdmin) return aAdmin.compareTo(bAdmin);
      return (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString());
    });
    return list;
  }

  void _showMembersSheet(Map<String, dynamic> groupData, bool amIAdmin) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StreamBuilder<Map<String, dynamic>?>(
        stream: _chatService.streamGroupDetail(widget.groupId),
        initialData: groupData,
        builder: (context, snap) {
          final latestGroup = snap.data ?? groupData;
          final members = _extractMembers(latestGroup);
          final canManageNow = _chatService.isGroupAdminMap(latestGroup, _chatService.currentUid) || amIAdmin;
          final ownerUid = (latestGroup['ownerUid'] ?? '').toString().trim();

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Anggota Grup (${members.length})',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      if (canManageNow)
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _showAddMemberDialog(latestGroup);
                          },
                          icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                          label: const Text('Tambah'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.55,
                    ),
                    child: members.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('Belum ada data anggota grup.'),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: members.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final m = members[index];
                              final uid = (m['uid'] ?? '').toString();
                              final name = (m['name'] ?? 'Anggota tau').toString();
                              final pin = (m['pin'] ?? '').toString();
                              final photo = (m['photoBase64'] ?? '').toString();
                              final isAdmin = m['isAdmin'] == true;
                              final isOwner = uid == ownerUid;

                              Widget avatar;
                              if (photo.isNotEmpty) {
                                try {
                                  avatar = CircleAvatar(
                                    radius: 18,
                                    backgroundImage: MemoryImage(base64Decode(photo)),
                                  );
                                } catch (_) {
                                  avatar = CircleAvatar(
                                    radius: 18,
                                    child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'A'),
                                  );
                                }
                              } else {
                                avatar = CircleAvatar(
                                  radius: 18,
                                  child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'A'),
                                );
                              }

                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: avatar,
                                title: Row(
                                  children: [
                                    Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
                                    if (isAdmin) ...[
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0098DA).withOpacity(0.16),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: const Color(0xFF0098DA)),
                                        ),
                                        child: const Text(
                                          'Admin',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF0098DA),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                subtitle: Text(pin.isNotEmpty ? 'PIN: $pin' : 'Anggota grup'),
                                trailing: canManageNow
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (!isAdmin)
                                            TextButton(
                                              onPressed: () async {
                                                try {
                                                  await _chatService.promoteMemberToAdmin(
                                                    groupId: widget.groupId,
                                                    targetUid: uid,
                                                  );
                                                  if (context.mounted) {
                                                    ScaffoldMessenger.of(context).showSnackBar(
                                                      SnackBar(content: Text('$name dijadikan admin grup.')),
                                                    );
                                                  }
                                                } catch (e) {
                                                  if (context.mounted) {
                                                    ScaffoldMessenger.of(context).showSnackBar(
                                                      SnackBar(content: Text('Gagal menjadikan admin: $e')),
                                                    );
                                                  }
                                                }
                                              },
                                              child: const Text('Jadikan Admin'),
                                            ),
                                          if (!isOwner && uid != _chatService.currentUid)
                                            IconButton(
                                              icon: const Icon(Icons.person_remove_rounded, color: Colors.redAccent),
                                              tooltip: 'Keluarkan Anggota',
                                              onPressed: () => _confirmRemoveMember(uid, name),
                                            ),
                                        ],
                                      )
                                    : null,
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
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

    return StreamBuilder<Map<String, dynamic>?>(
      stream: _chatService.streamGroupDetail(widget.groupId),
      builder: (context, groupSnap) {
        final groupData = groupSnap.data ?? <String, dynamic>{};
        final liveName = (groupData['name'] ?? _currentGroupName).toString();
        final photoB64 = (groupData['photoBase64'] ?? '').toString();
        final isAdmin = _chatService.isGroupAdminMap(groupData, myUid);
        final members = _extractMembers(groupData);

        Widget headerAvatar;
        if (photoB64.isNotEmpty) {
          try {
            headerAvatar = CircleAvatar(
              radius: 17,
              backgroundImage: MemoryImage(base64Decode(photoB64)),
            );
          } catch (_) {
            headerAvatar = const CircleAvatar(
              radius: 17,
              backgroundColor: Color(0xFFF27624),
              child: Icon(Icons.groups_2_rounded, size: 18, color: Colors.white),
            );
          }
        } else {
          headerAvatar = const CircleAvatar(
            radius: 17,
            backgroundColor: Color(0xFFF27624),
            child: Icon(Icons.groups_2_rounded, size: 18, color: Colors.white),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                headerAvatar,
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        liveName,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${members.length} anggota${isAdmin ? ' • Admin' : ''}',
                        style: const TextStyle(fontSize: 11, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.group_rounded),
                tooltip: 'Anggota Grup',
                onPressed: () => _showMembersSheet(groupData, isAdmin),
              ),
              PopupMenuButton<String>(
                tooltip: 'Menu Grup',
                icon: const Icon(Icons.arrow_drop_down_rounded, size: 28),
                onSelected: (value) async {
                  if (value == 'members') {
                    _showMembersSheet(groupData, isAdmin);
                  } else if (value == 'ping') {
                    await _send(isPing: true);
                  } else if (value == 'clear_local') {
                    await _confirmClearLocalGroupHistory();
                  } else if (value == 'change_photo') {
                    _showGroupPhotoSheet();
                  } else if (value == 'rename_group') {
                    _editGroupNameDialog(liveName);
                  } else if (value == 'add_member') {
                    _showAddMemberDialog(groupData);
                  } else if (value == 'delete_group') {
                    await _confirmDeleteGroup();
                  }
                },
                itemBuilder: (context) {
                  final items = <PopupMenuEntry<String>>[
                    const PopupMenuItem<String>(
                      value: 'members',
                      child: Row(
                        children: [
                          Icon(Icons.group_rounded, size: 20),
                          SizedBox(width: 10),
                          Text('Lihat & Kelola Anggota'),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'ping',
                      child: Row(
                        children: [
                          Icon(Icons.notifications_active_rounded, color: Color(0xFFF27624), size: 20),
                          SizedBox(width: 10),
                          Text('PING!!!'),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem<String>(
                      value: 'clear_local',
                      child: Row(
                        children: [
                          Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 20),
                          SizedBox(width: 10),
                          Text('Hapus Histori di HP Ini'),
                        ],
                      ),
                    ),
                  ];

                  if (isAdmin) {
                    items.addAll(const [
                      PopupMenuDivider(),
                      PopupMenuItem<String>(
                        value: 'change_photo',
                        child: Row(
                          children: [
                            Icon(Icons.camera_alt_rounded, color: Color(0xFF0098DA), size: 20),
                            SizedBox(width: 10),
                            Text('Ganti Foto Grup'),
                          ],
                        ),
                      ),
                      PopupMenuItem<String>(
                        value: 'rename_group',
                        child: Row(
                          children: [
                            Icon(Icons.edit_rounded, color: Color(0xFF0098DA), size: 20),
                            SizedBox(width: 10),
                            Text('Ganti Nama Grup'),
                          ],
                        ),
                      ),
                      PopupMenuItem<String>(
                        value: 'add_member',
                        child: Row(
                          children: [
                            Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF0098DA), size: 20),
                            SizedBox(width: 10),
                            Text('Tambah Anggota'),
                          ],
                        ),
                      ),
                      PopupMenuItem<String>(
                        value: 'delete_group',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                            SizedBox(width: 10),
                            Text('Hapus Grup'),
                          ],
                        ),
                      ),
                    ]);
                  }

                  return items;
                },
              ),
            ],
          ),
          body: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A2028),
                  border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.08))),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Anggota Grup (${members.length})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.white70,
                          ),
                        ),
                        if (isAdmin)
                          const Text(
                            'Kelola via menu ▾',
                            style: TextStyle(fontSize: 11, color: Color(0xFF0098DA)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (members.isEmpty)
                      const Text('Belum ada anggota terdaftar.', style: TextStyle(fontSize: 12, color: Colors.white54))
                    else
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: members.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final m = members[index];
                            final mName = (m['name'] ?? 'Anggota tau').toString();
                            final mAdmin = m['isAdmin'] == true;
                            return Chip(
                              visualDensity: VisualDensity.compact,
                              avatar: CircleAvatar(
                                backgroundColor: mAdmin ? const Color(0xFF0098DA) : const Color(0xFFF27624),
                                child: Text(
                                  mName.isNotEmpty ? mName[0].toUpperCase() : 'A',
                                  style: const TextStyle(fontSize: 11, color: Colors.white),
                                ),
                              ),
                              label: Text(
                                mAdmin ? '$mName (Admin)' : mName,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: StreamBuilder<List<Map<String, dynamic>>>(
                  stream: _chatService.streamGroupMessages(widget.groupId),
                  builder: (context, snapshot) {
                    final msgs = snapshot.data ?? [];
                    if (msgs.isEmpty) {
                      return const Center(
                        child: Text('Histori grup tersimpan lokal di HP. Mulai obrolan grup.'),
                      );
                    }
                    return ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.all(12),
                      itemCount: msgs.length,
                      itemBuilder: (context, index) {
                        final m = msgs[index];
                        final isMe = (m['senderUid'] ?? '').toString() == myUid;
                        final senderName = (m['senderName'] ?? 'Anggota').toString();
                        final text = (m['text'] ?? '').toString();
                        final isPing = m['isPing'] == true;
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
                            padding: const EdgeInsets.only(top: 4, bottom: 6),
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
                                    height: 100,
                                    decoration: BoxDecoration(
                                      color: Colors.black26,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Center(
                                      child: Text(
                                        'Foto antar-HP (tidak disimpan di server)',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 11.5, color: Colors.white70),
                                      ),
                                    ),
                                  ),
                          );
                        } else if (mediaType == 'video') {
                          mediaPreview = Container(
                            width: 220,
                            margin: const EdgeInsets.only(top: 4, bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.black38,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.play_circle_fill_rounded, color: Colors.amber, size: 28),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    hasLocalFile
                                        ? 'Video terkompresi lokal siap diputar'
                                        : 'Video antar-HP (tanpa upload server)',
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
                                    await _chatService.deleteGroupMessageLocalOnly(widget.groupId, msgId);
                                    if (!mounted) return;
                                    setState(() {});
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Pesan grup dihapus hanya di HP ini.')),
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
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (!isMe)
                                    Text(
                                      senderName,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.amber,
                                      ),
                                    ),
                                  mediaPreview,
                                  Text(
                                    text,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                      fontSize: isPing ? 16 : 14,
                                    ),
                                  ),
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                color: const Color(0xFF1A2028),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _msgCtrl,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: const InputDecoration(
                          hintText: 'Tulis pesan grup...',
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _compactingMedia ? null : _showMediaPickerSheet,
                      icon: const Icon(Icons.perm_media_rounded, size: 18, color: Color(0xFF0098DA)),
                      label: const Text(
                        'Media',
                        style: TextStyle(color: Color(0xFF0098DA), fontWeight: FontWeight.w600),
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
      },
    );
  }
}
