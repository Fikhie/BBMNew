import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import '../services/firebase_chat_service.dart';
import '../services/local_store_service.dart';

class ChatListTab extends StatefulWidget {
  final FirebaseChatService chatService;
  final void Function(Map<String, dynamic> contact) onOpenChat;

  const ChatListTab({
    super.key,
    required this.chatService,
    required this.onOpenChat,
  });

  @override
  State<ChatListTab> createState() => _ChatListTabState();
}

class _ChatListTabState extends State<ChatListTab> {
  final TextEditingController _searchController = TextEditingController();
  final LocalStoreService _localStore = LocalStoreService.instance;
  final DatabaseReference _usersRef = FirebaseDatabase.instance.ref('users');

  StreamSubscription? _contactSub;
  StreamSubscription<DatabaseEvent>? _usersSub;

  String _query = '';
  bool _selectionMode = false;
  final Set<String> _selectedUids = <String>{};

  // Master data dari profil akun (/users) + cache lokal kontak
  Map<String, Map<String, dynamic>> _masterByUid = <String, Map<String, dynamic>>{};
  Map<String, Map<String, dynamic>> _masterByPin = <String, Map<String, dynamic>>{};

  @override
  void initState() {
    super.initState();
    _loadLocalContacts();
    _contactSub = _localStore.changes.listen((_) => _loadLocalContacts());
    _listenMasterProfiles();
  }

  @override
  void dispose() {
    _contactSub?.cancel();
    _usersSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  String _normPin(String raw) => raw.replaceAll(RegExp(r'[^0-9A-Za-z]'), '').toUpperCase();

  String _extractName(Map<String, dynamic>? m) {
    if (m == null) return '';
    for (final k in const ['name', 'displayName', 'username', 'peerName']) {
      final v = (m[k] ?? '').toString().trim();
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  String _extractPhoto(Map<String, dynamic>? m) {
    if (m == null) return '';
    for (final k in const ['photoBase64', 'peerPhotoBase64', 'avatarBase64', 'photo', 'avatar']) {
      final v = (m[k] ?? '').toString().trim();
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  Future<void> _loadLocalContacts() async {
    try {
      final list = await _localStore.getContacts();
      final byUid = Map<String, Map<String, dynamic>>.from(_masterByUid);
      final byPin = Map<String, Map<String, dynamic>>.from(_masterByPin);
      for (final c in list) {
        final copy = Map<String, dynamic>.from(c);
        final uid = (copy['uid'] ?? copy['peerUid'] ?? '').toString().trim();
        final pin = _normPin((copy['pin'] ?? copy['peerPin'] ?? '').toString());
        if (uid.isNotEmpty) byUid.putIfAbsent(uid, () => copy);
        if (pin.isNotEmpty) byPin.putIfAbsent(pin, () => copy);
      }
      if (!mounted) return;
      setState(() {
        _masterByUid = byUid;
        _masterByPin = byPin;
      });
    } catch (_) {}
  }

  void _listenMasterProfiles() {
    _usersSub = _usersRef.onValue.listen((event) async {
      if (!event.snapshot.exists || event.snapshot.value is! Map) return;
      final raw = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      final byUid = Map<String, Map<String, dynamic>>.from(_masterByUid);
      final byPin = Map<String, Map<String, dynamic>>.from(_masterByPin);
      final toCache = <Map<String, dynamic>>[];

      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final uid = entry.key.toString().trim();
        final map = Map<String, dynamic>.from(entry.value as Map);
        final name = _extractName(map);
        final pin = (map['pin'] ?? '').toString().trim();
        final photo = _extractPhoto(map);
        final mood = (map['statusMessage'] ?? map['mood'] ?? 'Online').toString().trim();

        final profile = <String, dynamic>{
          'uid': uid,
          'peerUid': uid,
          'name': name,
          'peerName': name,
          'pin': pin,
          'peerPin': pin,
          'photoBase64': photo,
          'peerPhotoBase64': photo,
          'statusMessage': mood,
          'mood': mood,
        };

        // /users/<uid> adalah sumber induk: selalu menimpa data lama
        if (uid.isNotEmpty) byUid[uid] = profile;
        final nPin = _normPin(pin);
        if (nPin.isNotEmpty) byPin[nPin] = profile;
        if (uid.isNotEmpty && name.isNotEmpty) toCache.add(profile);
      }

      if (toCache.isNotEmpty) {
        await _localStore.upsertContacts(toCache);
      }

      if (!mounted) return;
      setState(() {
        _masterByUid = byUid;
        _masterByPin = byPin;
      });
    });
  }

  Uint8List? _tryDecodeBase64(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final cleaned = trimmed.contains(',') ? trimmed.split(',').last.trim() : trimmed;
      final normalized = cleaned.replaceAll(RegExp(r'\s+'), '');
      return base64Decode(normalized);
    } catch (_) {
      return null;
    }
  }

  void _toggleSelection(String uid) {
    setState(() {
      if (_selectedUids.contains(uid)) {
        _selectedUids.remove(uid);
        if (_selectedUids.isEmpty) _selectionMode = false;
      } else {
        _selectionMode = true;
        _selectedUids.add(uid);
      }
    });
  }

  Future<void> _deleteSelectedChatsOnly() async {
    if (_selectedUids.isEmpty) return;
    final targets = List<String>.from(_selectedUids);
    await widget.chatService.hideChatPeers(targets);
    if (!mounted) return;
    setState(() {
      _selectedUids.clear();
      _selectionMode = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${targets.length} chat dihapus (kontak tetap ada).')),
    );
  }

  Map<String, dynamic>? _matchMaster(String uid, String pin) {
    if (uid.isNotEmpty && _masterByUid.containsKey(uid)) {
      return _masterByUid[uid];
    }
    final norm = _normPin(pin);
    if (norm.isNotEmpty && _masterByPin.containsKey(norm)) {
      return _masterByPin[norm];
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (_selectionMode)
          Container(
            color: const Color(0xFF172230),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => setState(() {
                    _selectedUids.clear();
                    _selectionMode = false;
                  }),
                ),
                Text('${_selectedUids.length} dipilih', style: const TextStyle(color: Colors.white)),
                const Spacer(),
                TextButton.icon(
                  onPressed: _deleteSelectedChatsOnly,
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  label: const Text('Hapus', style: TextStyle(color: Colors.redAccent)),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: 'Cari nama atau PIN...',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        Expanded(
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: widget.chatService.streamChatList(),
            builder: (context, snapshot) {
              final rawItems = snapshot.data ?? const <Map<String, dynamic>>[];

              final enriched = rawItems.map((item) {
                final uid = (item['peerUid'] ?? item['uid'] ?? '').toString().trim();
                final basePin = (item['peerPin'] ?? item['pin'] ?? '').toString().trim();
                final baseName = _extractName(item).isNotEmpty ? _extractName(item) : 'Pengguna';
                final basePhoto = _extractPhoto(item);

                final master = _matchMaster(uid, basePin);
                final masterName = _extractName(master);
                final masterPin = (master?['pin'] ?? '').toString().trim();
                final masterPhoto = _extractPhoto(master);
                final masterMood = (master?['statusMessage'] ?? master?['mood'] ?? '').toString().trim();

                final name = masterName.isNotEmpty ? masterName : baseName;
                final pin = masterPin.isNotEmpty ? masterPin : basePin;
                final photo = masterPhoto.isNotEmpty ? masterPhoto : basePhoto;

                return <String, dynamic>{
                  ...item,
                  'uid': uid,
                  'peerUid': uid,
                  'name': name,
                  'peerName': name,
                  'pin': pin,
                  'peerPin': pin,
                  'photoBase64': photo,
                  'peerPhotoBase64': photo,
                  if (masterMood.isNotEmpty) 'statusMessage': masterMood,
                };
              }).where((row) {
                if (_query.isEmpty) return true;
                final name = (row['name'] ?? '').toString().toLowerCase();
                final pin = (row['pin'] ?? '').toString().toLowerCase();
                return name.contains(_query) || pin.contains(_query);
              }).toList();

              if (enriched.isEmpty) {
                return ListView(
                  physics: const ClampingScrollPhysics(),
                  children: const [
                    SizedBox(height: 180),
                    Center(child: Text('Belum ada percakapan.')),
                  ],
                );
              }

              return ListView.separated(
                physics: const ClampingScrollPhysics(),
                itemCount: enriched.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final row = enriched[index];
                  final uid = (row['uid'] ?? '').toString();
                  final name = (row['name'] ?? 'Pengguna').toString();
                  final pin = (row['pin'] ?? '').toString();
                  final photoRaw = (row['photoBase64'] ?? '').toString();
                  final lastMsg = (row['lastMessage'] ?? '').toString();
                  final isSelected = _selectedUids.contains(uid);
                  final photoBytes = _tryDecodeBase64(photoRaw);
                  final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'T';

                  return ListTile(
                    selected: isSelected,
                    selectedTileColor: const Color(0xFF0098DA).withOpacity(0.14),
                    leading: CircleAvatar(
                      backgroundColor: const Color(0xFF0098DA),
                      backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                      child: photoBytes == null
                          ? Text(
                              initial,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                            )
                          : null,
                    ),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      lastMsg.isNotEmpty ? lastMsg : 'PIN: $pin',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: isSelected
                        ? const Icon(Icons.check_circle, color: Color(0xFF0098DA))
                        : null,
                    onLongPress: () => _toggleSelection(uid),
                    onTap: () {
                      if (_selectionMode) {
                        _toggleSelection(uid);
                      } else {
                        widget.onOpenChat(row);
                      }
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
