import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import 'chat_screen.dart';
import 'contact_requests_screen.dart';

class ChatListTab extends StatefulWidget {
  final VoidCallback? onOpenContactsTab;

  const ChatListTab({super.key, this.onOpenContactsTab});

  @override
  State<ChatListTab> createState() => _ChatListTabState();
}

class _ChatListTabState extends State<ChatListTab> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _selectedUids = {};
  String _searchQuery = '';
  bool _isDeleting = false;

  bool get _isSelectionMode => _selectedUids.isNotEmpty;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleSelect(String uid) {
    if (uid.trim().isEmpty || _isDeleting) return;
    setState(() {
      if (_selectedUids.contains(uid)) {
        _selectedUids.remove(uid);
      } else {
        _selectedUids.add(uid);
      }
    });
  }

  void _clearSelection() {
    if (_selectedUids.isEmpty) return;
    setState(() {
      _selectedUids.clear();
    });
  }

  Future<void> _deleteSelectedChats() async {
    if (_selectedUids.isEmpty || _isDeleting) return;
    final uids = _selectedUids.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Chat'),
        content: Text('Hapus ${uids.length} percakapan terpilih dari daftar chat?'),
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
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isDeleting = true);
    try {
      await _chatService.deleteMultipleChats(uids);
      if (!mounted) return;
      _clearSelection();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${uids.length} chat berhasil dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus chat: $e')),
      );
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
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

  @override
  Widget build(BuildContext context) {
    final isDark = appThemeService.isDarkMode;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Cari chat atau PIN...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              isDense: true,
              filled: true,
              fillColor: isDark ? const Color(0xFF161C24) : const Color(0xFFF1F5F9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (val) => setState(() => _searchQuery = val.trim().toLowerCase()),
          ),
        ),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: _chatService.streamIncomingContactRequests(),
          builder: (context, reqSnap) {
            final pendingCount = (reqSnap.data ?? const <Map<String, dynamic>>[]).length;
            if (pendingCount <= 0) return const SizedBox.shrink();
            return Container(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF27624).withOpacity(0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFF27624).withOpacity(0.45)),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFFF27624)),
                title: Text(
                  '$pendingCount permintaan kontak menunggu',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                subtitle: const Text('Ketuk untuk terima, tolak, atau lewati.', style: TextStyle(fontSize: 11)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ContactRequestsScreen()),
                  );
                },
              ),
            );
          },
        ),
        if (_isSelectionMode)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: isDark ? const Color(0xFF1D2633) : const Color(0xFFE6F4FA),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Batal pilih',
                  onPressed: _isDeleting ? null : _clearSelection,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${_selectedUids.length} chat dipilih',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton.icon(
                  onPressed: _isDeleting ? null : _deleteSelectedChats,
                  icon: _isDeleting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_rounded, color: Colors.redAccent),
                  label: const Text('Hapus', style: TextStyle(color: Colors.redAccent)),
                ),
              ],
            ),
          ),
        Expanded(
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _chatService.streamChatList(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'Gagal memuat daftar chat: ${snapshot.error}',
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }

              final allChats = snapshot.data ?? const <Map<String, dynamic>>[];
              final chats = _searchQuery.isEmpty
                  ? allChats
                  : allChats.where((c) {
                      final name = (c['name'] ?? '').toString().toLowerCase();
                      final pin = (c['pin'] ?? '').toString().toLowerCase();
                      return name.contains(_searchQuery) || pin.contains(_searchQuery);
                    }).toList();

              if (chats.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 52,
                          color: isDark ? Colors.white38 : Colors.black38,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isEmpty ? 'Belum ada percakapan aktif.' : 'Tidak ada chat yang cocok.',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (_searchQuery.isEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Tambahkan kontak lewat PIN atau mulai chat dari tab Kontak.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                          if (widget.onOpenContactsTab != null) ...[
                            const SizedBox(height: 14),
                            ElevatedButton.icon(
                              onPressed: widget.onOpenContactsTab,
                              icon: const Icon(Icons.contacts_rounded, size: 18),
                              label: const Text('Buka Kontak'),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: chats.length,
                itemBuilder: (context, index) {
                  final c = chats[index];
                  final uid = (c['uid'] ?? '').toString().trim();
                  final name = (c['name'] ?? 'Pengguna tau').toString().trim();
                  final pin = (c['pin'] ?? '').toString().trim();
                  final photoRaw = (c['photoBase64'] ?? '').toString().trim();
                  final photoBytes = _tryDecodeBase64(photoRaw);
                  final isSelected = _selectedUids.contains(uid);
                  final initial = name.isNotEmpty ? name[0].toUpperCase() : 'T';

                  return ListTile(
                    selected: isSelected,
                    selectedTileColor: const Color(0xFF0098DA).withOpacity(0.12),
                    onLongPress: () => _toggleSelect(uid),
                    onTap: () {
                      if (_isSelectionMode) {
                        _toggleSelect(uid);
                        return;
                      }
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ChatScreen(
                            peerUid: uid,
                            peerName: name.isEmpty ? 'Pengguna tau' : name,
                            peerPin: pin,
                            peerPhotoBase64: photoRaw,
                          ),
                        ),
                      );
                    },
                    leading: Stack(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: const Color(0xFF0098DA),
                          backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                          child: photoBytes == null
                              ? Text(
                                  initial,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                )
                              : null,
                        ),
                        if (_isSelectionMode)
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Icon(
                              isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                              size: 20,
                              color: isSelected ? const Color(0xFF0098DA) : Colors.grey,
                            ),
                          ),
                      ],
                    ),
                    title: Text(
                      name.isEmpty ? 'Pengguna tau' : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: StreamBuilder<Map<String, dynamic>?>(
                      stream: _chatService.streamChatSummary(uid),
                      builder: (context, sumSnap) {
                        final summary = sumSnap.data;
                        final lastMsg = (summary?['lastMessage'] ?? '').toString().trim();
                        final isSentByMe = summary?['isSentByMe'] == true;
                        final status = (summary?['status'] ?? '').toString().toUpperCase();
                        final isRead = summary?['isRead'] == true;

                        if (lastMsg.isEmpty) {
                          return Text(
                            pin.isNotEmpty ? 'PIN: $pin' : 'Ketuk untuk mulai chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          );
                        }

                        return Row(
                          children: [
                            if (isSentByMe && status.isNotEmpty) ...[
                              Text(
                                '$status ',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: isRead ? const Color(0xFF10B981) : Colors.blueGrey,
                                ),
                              ),
                            ],
                            Expanded(
                              child: Text(
                                lastMsg,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    trailing: pin.isNotEmpty
                        ? Text(
                            pin,
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? Colors.white54 : Colors.black45,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : null,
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
