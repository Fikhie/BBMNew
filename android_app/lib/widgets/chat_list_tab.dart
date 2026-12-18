import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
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
  StreamSubscription? _contactSub;
  String _query = '';
  bool _selectionMode = false;
  final Set<String> _selectedUids = <String>{};
  int _refreshTick = 0;

  @override
  void initState() {
    super.initState();
    _contactSub = _localStore.changes.listen((_) {
      if (mounted) setState(() => _refreshTick++);
    });
  }

  @override
  void dispose() {
    _contactSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Uint8List? _tryDecodeBase64(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleRefresh() async {
    await Future.delayed(const Duration(milliseconds: 250));
    if (mounted) setState(() => _refreshTick++);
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
          child: RefreshIndicator(
            onRefresh: _handleRefresh,
            child: StreamBuilder<List<Map<String, dynamic>>>(
              key: ValueKey('chat_list_$_refreshTick'),
              stream: widget.chatService.streamChatList(),
              builder: (context, snapshot) {
                final rawItems = snapshot.data ?? const <Map<String, dynamic>>[];
                final filtered = rawItems.where((item) {
                  if (_query.isEmpty) return true;
                  final name = (item['peerName'] ?? item['name'] ?? '').toString().toLowerCase();
                  final pin = (item['peerPin'] ?? item['pin'] ?? '').toString().toLowerCase();
                  return name.contains(_query) || pin.contains(_query);
                }).toList();

                if (filtered.isEmpty) {
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [
                      SizedBox(height: 180),
                      Center(child: Text('Belum ada percakapan. Tarik ke bawah untuk refresh.')),
                    ],
                  );
                }

                return ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = filtered[index];
                    final uid = (item['peerUid'] ?? item['uid'] ?? '').toString();
                    final baseName = (item['peerName'] ?? item['name'] ?? 'Pengguna').toString();
                    final basePin = (item['peerPin'] ?? item['pin'] ?? '').toString();
                    final basePhoto = (item['photoBase64'] ?? item['peerPhotoBase64'] ?? '').toString();
                    final lastMsg = (item['lastMessage'] ?? '').toString();
                    final isSelected = _selectedUids.contains(uid);

                    return FutureBuilder<Map<String, dynamic>?>(
                      future: _localStore.findContact(uid: uid, pin: basePin),
                      builder: (context, cSnap) {
                        final master = cSnap.data;
                        final name = (master?['name'] ?? '').toString().trim().isNotEmpty
                            ? master!['name'].toString().trim()
                            : baseName;
                        final pin = (master?['pin'] ?? '').toString().trim().isNotEmpty
                            ? master!['pin'].toString().trim()
                            : basePin;
                        final photoRaw = (master?['photoBase64'] ?? '').toString().trim().isNotEmpty
                            ? master!['photoBase64'].toString().trim()
                            : basePhoto;
                        final photoBytes = _tryDecodeBase64(photoRaw);
                        final initial = name.isNotEmpty ? name[0].toUpperCase() : 'T';

                        return ListTile(
                          selected: isSelected,
                          selectedTileColor: const Color(0xFF0098DA).withOpacity(0.14),
                          leading: CircleAvatar(
                            backgroundColor: const Color(0xFF0098DA),
                            backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                            child: photoBytes == null
                                ? Text(initial, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))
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
                              widget.onOpenChat({
                                ...item,
                                'uid': uid,
                                'peerUid': uid,
                                'name': name,
                                'peerName': name,
                                'pin': pin,
                                'peerPin': pin,
                                'photoBase64': photoRaw,
                                'peerPhotoBase64': photoRaw,
                              });
                            }
                          },
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
