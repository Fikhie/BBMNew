import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../services/firebase_chat_service.dart';
import 'call_screen.dart';
import 'chat_screen.dart';
import 'pin_barcode_screen.dart';

class TauContactListScreen extends StatefulWidget {
  final String myName;
  final String myPin;

  const TauContactListScreen({
    super.key,
    required this.myName,
    required this.myPin,
  });

  @override
  State<TauContactListScreen> createState() => _TauContactListScreenState();
}

class _TauContactListScreenState extends State<TauContactListScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();

  Widget _buildAvatar(String name, String photoBase64) {
    if (photoBase64.isNotEmpty) {
      try {
        return CircleAvatar(
          radius: 20,
          backgroundImage: MemoryImage(base64Decode(photoBase64)),
        );
      } catch (_) {}
    }
    return CircleAvatar(
      radius: 20,
      backgroundColor: const Color(0xFF0098DA),
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : 'T',
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
      ),
    );
  }

  Future<void> _openContactProfileSheet(Map<String, dynamic> contact) async {
    final name = (contact['name'] ?? 'Kontak').toString();
    final pin = (contact['pin'] ?? '').toString();
    final uid = (contact['uid'] ?? '').toString();
    final statusMsg = (contact['statusMessage'] ?? 'Aktif di tau').toString();

    await showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _buildAvatar(name, (contact['photoBase64'] ?? '').toString()),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                        Text('PIN: $pin', style: const TextStyle(color: Color(0xFF0098DA), fontSize: 12)),
                        Text(statusMsg, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (value) async {
                      Navigator.pop(ctx);
                      if (value == 'chat') {
                        await _chatService.unhideChatPeer(uid);
                        if (!mounted) return;
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ChatScreen(peerUid: uid, peerName: name, peerPin: pin),
                          ),
                        );
                      } else if (value == 'call') {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CallScreen(peerUid: uid, peerName: name, peerPin: pin),
                          ),
                        );
                      } else if (value == 'barcode') {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PinBarcodeScreen(
                              pin: pin.isNotEmpty ? pin : widget.myPin,
                              displayName: name,
                            ),
                          ),
                        );
                      } else if (value == 'delete') {
                        await _chatService.deleteContact(uid);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Kontak "$name" dihapus.')),
                        );
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'chat', child: Text('Chat')),
                      PopupMenuItem(value: 'call', child: Text('Telpon')),
                      PopupMenuItem(value: 'barcode', child: Text('Tampilkan PIN / Barcode')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Hapus Kontak', style: TextStyle(color: Colors.redAccent)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _chatService.unhideChatPeer(uid);
                        if (!mounted) return;
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ChatScreen(peerUid: uid, peerName: name, peerPin: pin),
                          ),
                        );
                      },
                      icon: const Icon(Icons.chat_bubble_rounded, size: 18),
                      label: const Text('Chat'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CallScreen(peerUid: uid, peerName: name, peerPin: pin),
                          ),
                        );
                      },
                      icon: const Icon(Icons.call_rounded, size: 18),
                      label: const Text('Telpon'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamContacts(),
      builder: (context, snapshot) {
        final contacts = snapshot.data ?? [];
        if (contacts.isEmpty) {
          return const Center(child: Text('Daftar kontak masih kosong.'));
        }
        return ListView.separated(
          itemCount: contacts.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final c = contacts[index];
            final name = (c['name'] ?? 'Kontak').toString();
            final pin = (c['pin'] ?? '').toString();
            final uid = (c['uid'] ?? '').toString();
            final photo = (c['photoBase64'] ?? '').toString();
            final isPending = c['isPending'] == true ||
                (c['friendStatus'] ?? '').toString().toLowerCase() == 'pending';

            return ListTile(
              leading: _buildAvatar(name, photo),
              title: Row(
                children: [
                  Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
                  if (isPending) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF27624).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFF27624)),
                      ),
                      child: const Text(
                        'Pending',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFF27624)),
                      ),
                    ),
                  ],
                ],
              ),
              subtitle: Text(isPending ? 'Menunggu konfirmasi • PIN: $pin' : 'PIN: $pin'),
              trailing: IconButton(
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: () => _openContactProfileSheet(c),
              ),
              onTap: () => _openContactProfileSheet(c),
              onLongPress: () async {
                await _chatService.unhideChatPeer(uid);
                if (!mounted) return;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ChatScreen(peerUid: uid, peerName: name, peerPin: pin),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
