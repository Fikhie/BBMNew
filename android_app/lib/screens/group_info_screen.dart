import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/firebase_chat_service.dart';

class GroupInfoScreen extends StatefulWidget {
  final String groupId;
  final String initialGroupName;
  final String? initialPhotoBase64;
  final List<Map<String, dynamic>> initialMembers;
  final List<String> initialAdminPins;
  final String currentUserPin;
  final String currentUserName;

  const GroupInfoScreen({
    super.key,
    required this.groupId,
    required this.initialGroupName,
    this.initialPhotoBase64,
    this.initialMembers = const [],
    this.initialAdminPins = const [],
    required this.currentUserPin,
    required this.currentUserName,
  });

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final ImagePicker _imagePicker = ImagePicker();

  late String _groupName;
  String? _photoBase64;
  late List<Map<String, dynamic>> _members;
  late Set<String> _adminPins;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _groupName = widget.initialGroupName.trim().isEmpty ? 'Grup tau' : widget.initialGroupName.trim();
    _photoBase64 = widget.initialPhotoBase64;
    _members = widget.initialMembers.map((m) => Map<String, dynamic>.from(m)).toList();
    _adminPins = widget.initialAdminPins
        .map((p) => p.trim().toUpperCase())
        .where((p) => p.isNotEmpty)
        .toSet();
    if (_adminPins.isEmpty && widget.currentUserPin.trim().isNotEmpty) {
      _adminPins.add(widget.currentUserPin.trim().toUpperCase());
    }
  }

  String _normalizePin(dynamic raw) {
    return (raw ?? '').toString().trim().toUpperCase();
  }

  String _memberPin(Map<String, dynamic> m) {
    final p = _normalizePin(m['pin'] ?? m['userPin'] ?? m['id'] ?? m['uid'] ?? '');
    return p;
  }

  String _memberName(Map<String, dynamic> m) {
    final n = (m['name'] ?? m['displayName'] ?? m['username'] ?? _memberPin(m)).toString().trim();
    return n.isEmpty ? 'Anggota' : n;
  }

  bool _isAdmin(String pin) {
    final norm = _normalizePin(pin);
    if (norm.isEmpty) return false;
    if (_adminPins.contains(norm)) return true;
    final match = _members.where((m) => _memberPin(m) == norm).toList();
    if (match.isNotEmpty) {
      final role = (match.first['role'] ?? '').toString().toLowerCase();
      if (match.first['isAdmin'] == true || role == 'admin' || role == 'owner') {
        return true;
      }
    }
    return false;
  }

  bool get _currentUserIsAdmin {
    if (_isAdmin(widget.currentUserPin)) return true;
    if (_adminPins.isEmpty && _members.isEmpty) return true;
    return false;
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
    );
  }

  Uint8List? _decodePhoto(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  Future<void> _renameGroup() async {
    final ctrl = TextEditingController(text: _groupName);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti Nama Group'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 50,
          decoration: const InputDecoration(
            labelText: 'Nama Group Baru',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    if (newName == null || newName.isEmpty || newName == _groupName) return;

    setState(() => _isBusy = true);
    try {
      await (_chatService as dynamic).updateGroupName(widget.groupId, newName);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _groupName = newName;
      _isBusy = false;
    });
    _showSnack('Nama group diubah menjadi "$_groupName".');
  }

  Future<void> _changeGroupPhoto() async {
    final sourceChoice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Ganti Foto Group',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Pilih dari Galeri Foto'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded),
              title: const Text('Ambil Foto dari Kamera'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('Pilih File Gambar'),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
          ],
        ),
      ),
    );

    if (sourceChoice == null || !mounted) return;

    Uint8List? bytes;
    try {
      if (sourceChoice == 'gallery' || sourceChoice == 'camera') {
        final picked = await _imagePicker.pickImage(
          source: sourceChoice == 'camera' ? ImageSource.camera : ImageSource.gallery,
          imageQuality: 65,
          maxWidth: 720,
        );
        if (picked != null) {
          bytes = await picked.readAsBytes();
        }
      } else if (sourceChoice == 'file') {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          withData: true,
        );
        if (result != null && result.files.isNotEmpty && result.files.first.bytes != null) {
          bytes = result.files.first.bytes!;
        }
      }
    } catch (e) {
      _showSnack('Gagal mengambil gambar: $e', isError: true);
      return;
    }

    if (bytes == null || bytes.isEmpty || !mounted) return;
    final encoded = base64Encode(bytes);

    setState(() => _isBusy = true);
    try {
      await (_chatService as dynamic).updateGroupPhoto(widget.groupId, encoded);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _photoBase64 = encoded;
      _isBusy = false;
    });
    _showSnack('Foto group berhasil diperbarui.');
  }

  Future<void> _addMemberToGroup() async {
    final ctrl = TextEditingController();
    final rawPin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Anggota ke Group'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          maxLength: 16,
          decoration: const InputDecoration(
            hintText: 'Masukkan PIN anggota (contoh: TAU123456)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Tambah'),
          ),
        ],
      ),
    );

    if (rawPin == null || rawPin.isEmpty) return;
    final cleanPin = _normalizePin(rawPin);
    if (cleanPin.isEmpty) return;

    final alreadyExists = _members.any((m) => _memberPin(m) == cleanPin);
    if (alreadyExists) {
      _showSnack('PIN $cleanPin sudah menjadi anggota group.');
      return;
    }

    setState(() => _isBusy = true);
    try {
      await (_chatService as dynamic).addGroupMember(widget.groupId, cleanPin);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _members.add({
        'pin': cleanPin,
        'name': cleanPin,
        'isAdmin': false,
      });
      _isBusy = false;
    });
    _showSnack('Anggota dengan PIN $cleanPin ditambahkan ke group.');
  }

  Future<void> _removeMemberFromGroup() async {
    final removable = _members
        .where((m) => _memberPin(m).isNotEmpty && _memberPin(m) != _normalizePin(widget.currentUserPin))
        .toList();

    if (removable.isEmpty) {
      _showSnack('Tidak ada anggota lain yang bisa dihapus.');
      return;
    }

    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Pilih Anggota untuk Dihapus'),
        children: removable.map((m) {
          final pin = _memberPin(m);
          final name = _memberName(m);
          return SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, m),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_remove_rounded, color: Colors.redAccent),
              title: Text(name),
              subtitle: Text('PIN: $pin'),
            ),
          );
        }).toList(),
      ),
    );

    if (selected == null) return;
    final targetPin = _memberPin(selected);

    setState(() => _isBusy = true);
    try {
      await (_chatService as dynamic).removeGroupMember(widget.groupId, targetPin);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _members.removeWhere((m) => _memberPin(m) == targetPin);
      _adminPins.remove(targetPin);
      _isBusy = false;
    });
    _showSnack('Anggota ${_memberName(selected)} ($targetPin) dihapus dari group.');
  }

  Future<void> _promoteToAdmin() async {
    final candidates = _members
        .where((m) => _memberPin(m).isNotEmpty && !_isAdmin(_memberPin(m)))
        .toList();

    if (candidates.isEmpty) {
      _showSnack('Semua anggota group sudah menjadi admin.');
      return;
    }

    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Jadikan Admin Group'),
        children: candidates.map((m) {
          final pin = _memberPin(m);
          final name = _memberName(m);
          return SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, m),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.admin_panel_settings_rounded, color: Color(0xFF0098DA)),
              title: Text(name),
              subtitle: Text('PIN: $pin'),
            ),
          );
        }).toList(),
      ),
    );

    if (selected == null) return;
    final targetPin = _memberPin(selected);

    setState(() => _isBusy = true);
    try {
      await (_chatService as dynamic).promoteGroupAdmin(widget.groupId, targetPin);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _adminPins.add(targetPin);
      for (final m in _members) {
        if (_memberPin(m) == targetPin) {
          m['isAdmin'] = true;
          m['role'] = 'admin';
        }
      }
      _isBusy = false;
    });
    _showSnack('${_memberName(selected)} ($targetPin) sekarang menjadi admin.');
  }

  Future<void> _deleteGroup() async {
    if (!_currentUserIsAdmin) {
      _showSnack('Hanya admin group yang dapat menghapus group.', isError: true);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Group'),
        content: Text('Yakin ingin menghapus group "$_groupName"? Tindakan ini tidak dapat dibatalkan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isBusy = true);
    try {
      await (_chatService as dynamic).deleteGroup(widget.groupId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      _showSnack('Gagal menghapus group: $e', isError: true);
      return;
    }

    if (!mounted) return;
    setState(() => _isBusy = false);
    _showSnack('Group "$_groupName" dihapus.');
    Navigator.pop(context, {'deleted': true, 'groupId': widget.groupId});
  }

  Future<void> _onTriangleMenuSelected(String action) async {
    switch (action) {
      case 'rename':
        await _renameGroup();
        break;
      case 'photo':
        await _changeGroupPhoto();
        break;
      case 'add_member':
        await _addMemberToGroup();
        break;
      case 'remove_member':
        await _removeMemberFromGroup();
        break;
      case 'make_admin':
        await _promoteToAdmin();
        break;
      case 'delete_group':
        await _deleteGroup();
        break;
    }
  }

  Widget _buildTriangleMenuButton() {
    final isAdmin = _currentUserIsAdmin;

    return PopupMenuButton<String>(
      tooltip: 'Menu Pengaturan Group',
      onSelected: _onTriangleMenuSelected,
      itemBuilder: (context) {
        final items = <PopupMenuEntry<String>>[
          const PopupMenuItem<String>(
            value: 'rename',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.edit_rounded),
              title: Text('Ganti nama group'),
            ),
          ),
          const PopupMenuItem<String>(
            value: 'photo',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.photo_camera_rounded),
              title: Text('Ganti foto'),
            ),
          ),
          const PopupMenuItem<String>(
            value: 'add_member',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.person_add_rounded),
              title: Text('Tambah anggota'),
            ),
          ),
          const PopupMenuItem<String>(
            value: 'remove_member',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.person_remove_rounded, color: Colors.redAccent),
              title: Text('Hapus anggota'),
            ),
          ),
          const PopupMenuItem<String>(
            value: 'make_admin',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.admin_panel_settings_rounded, color: Color(0xFF0098DA)),
              title: Text('Jadikan admin'),
            ),
          ),
        ];

        if (isAdmin) {
          items.add(const PopupMenuDivider());
          items.add(
            const PopupMenuItem<String>(
              value: 'delete_group',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
                title: Text('Hapus group', style: TextStyle(color: Colors.redAccent)),
              ),
            ),
          );
        }

        return items;
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF0098DA).withOpacity(0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF0098DA).withOpacity(0.35)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.arrow_drop_down_rounded, size: 22, color: Color(0xFF0098DA)),
            SizedBox(width: 2),
            Text(
              'Opsi',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0098DA),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final decodedBytes = _decodePhoto(_photoBase64);

    return WillPopScope(
      onWillPop: () async {
        Navigator.pop(context, {
          'groupName': _groupName,
          'photoBase64': _photoBase64,
          'members': _members,
          'adminPins': _adminPins.toList(),
        });
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Profil Group'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () {
              Navigator.pop(context, {
                'groupName': _groupName,
                'photoBase64': _photoBase64,
                'members': _members,
                'adminPins': _adminPins.toList(),
              });
            },
          ),
        ),
        body: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        CircleAvatar(
                          radius: 34,
                          backgroundColor: const Color(0xFF0098DA).withOpacity(0.16),
                          backgroundImage: decodedBytes != null ? MemoryImage(decodedBytes) : null,
                          child: decodedBytes == null
                              ? const Icon(Icons.groups_rounded, size: 34, color: Color(0xFF0098DA))
                              : null,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _groupName,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  _buildTriangleMenuButton(),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'ID: ${widget.groupId} • ${_members.length} anggota',
                                style: const TextStyle(fontSize: 12, color: Colors.grey),
                              ),
                              if (_currentUserIsAdmin)
                                const Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Status Anda: Admin Group',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF0098DA),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Anggota Group (${_members.length})',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (_members.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Belum ada data anggota group.'),
                    ),
                  )
                else
                  ..._members.map((m) {
                    final pin = _memberPin(m);
                    final name = _memberName(m);
                    final admin = _isAdmin(pin);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          child: Text(
                            name.isNotEmpty ? name[0].toUpperCase() : '?',
                          ),
                        ),
                        title: Text(name),
                        subtitle: Text(pin.isNotEmpty ? 'PIN: $pin' : 'Anggota group'),
                        trailing: admin
                            ? Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0098DA).withOpacity(0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'Admin',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0098DA),
                                  ),
                                ),
                              )
                            : null,
                      ),
                    );
                  }),
              ],
            ),
            if (_isBusy)
              Container(
                color: Colors.black38,
                child: const Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}
