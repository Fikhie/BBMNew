import 'package:flutter/material.dart';
import '../services/firebase_chat_service.dart';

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
  String _query = '';
  bool _selectionMode = false;
  final Set<String> _selectedUids = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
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
    // Hanya menyembunyikan/menghapus dari daftar chat; TIDAK menghapus master /contacts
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
                  label: const Text('Hapus Chat', style: TextStyle(color: Colors.redAccent)),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: 'Cari chat atau pesan...',
                hintStyle: const TextStyle(color: Colors.white54),
                prefixIcon: const Icon(Icons.search, color: Colors.white54),
                filled: true,
                fillColor: const Color(0xFF151E29),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),
        Expanded(
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: widget.chatService.streamChatList(),
            builder: (context, snapshot) {
              final items = snapshot.data ?? const <Map<String, dynamic>>[];
              final filtered = _query.isEmpty
                  ? items
                  : items.where((c) {
                      final name = (c['name'] ?? '').toString().toLowerCase();
                      final pin = (c['pin'] ?? '').toString().toLowerCase();
                      final status = (c['statusMessage'] ?? '').toString().toLowerCase();
                      return name.contains(_query) || pin.contains(_query) || status.contains(_query);
                    }).toList();

              if (filtered.isEmpty) {
                return const Center(child: Text('Belum ada chat.', style: TextStyle(color: Colors.white54)));
              }

              return ListView.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
                itemBuilder: (context, index) {
                  final contact = filtered[index];
                  final uid = (contact['uid'] ?? '').toString();
                  final name = (contact['name'] ?? 'Pengguna tau').toString();
                  final selected = _selectedUids.contains(uid);

                  return ListTile(
                    selected: selected,
                    selectedTileColor: Colors.teal.withOpacity(0.18),
                    leading: CircleAvatar(
                      backgroundColor: const Color(0xFF233244),
                      child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'T', style: const TextStyle(color: Colors.white)),
                    ),
                    title: Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: StreamBuilder<Map<String, dynamic>?>(
                      stream: widget.chatService.streamChatSummary(uid),
                      builder: (context, sumSnap) {
                        final last = (sumSnap.data?['lastMessage'] ?? contact['statusMessage'] ?? '').toString();
                        return Text(last, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60));
                      },
                    ),
                    trailing: _selectionMode ? Checkbox(value: selected, onChanged: (_) => _toggleSelection(uid)) : null,
                    onLongPress: () => _toggleSelection(uid),
                    onTap: () {
                      if (_selectionMode) {
                        _toggleSelection(uid);
                      } else {
                        widget.onOpenChat(contact);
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
