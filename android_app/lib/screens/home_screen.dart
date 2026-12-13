import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../db/local_db.dart';
import '../services/pin_service.dart';
import '../services/socket_service.dart';
import 'chat_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _myPin = 'MEMUAT...';
  List> _contacts = [];

  @override
  void initState() {
    super.initState();
    _initHome();

    // Segarkan daftar kontak jika ada pesan masuk dari PIN baru
    SocketService.instance.onMessage.listen((msg) async {
      final peerPin = (msg['peerPin'] ?? '').toString();
      if (peerPin.isNotEmpty) {
        final existing = await LocalDb.instance.getContacts();
        final found = existing.any((c) => c['pin'] == peerPin);
        if (!found) {
          await LocalDb.instance.upsertContact(
            pin: peerPin,
            name: 'PIN $peerPin',
            statusMsg: 'Pesan baru masuk',
          );
        }
        _loadContacts();
      }
    });
  }

  Future<void> _initHome() async {
    final pin = await PinService.getOrCreateMyPin();
    setState(() => _myPin = pin);
    await _loadContacts();
  }

  Future<void> _loadContacts() async {
    final data = await LocalDb.instance.getContacts();
    if (mounted) {
      setState(() => _contacts = data);
    }
  }

  Future<void> _showAddContactDialog() async {
    final pinCtrl = TextEditingController();
    final nameCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Kontak (PIN 9 Karakter)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pinCtrl,
              maxLength: 9,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'PIN Teman (9 karakter)',
                hintText: 'Contoh: 8F2K9M4LP',
              ),
            ),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nama Panggilan',
                hintText: 'Contoh: Budi',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () async {
              final targetPin = pinCtrl.text.trim().toUpperCase();
              if (!PinService.isValidPin(targetPin)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('PIN harus 9 karakter huruf/angka')),
                );
                return;
              }
              final displayName = nameCtrl.text.trim().isEmpty
                  ? 'PIN $targetPin'
                  : nameCtrl.text.trim();

              await LocalDb.instance.upsertContact(
                pin: targetPin,
                name: displayName,
              );
              if (ctx.mounted) Navigator.pop(ctx);
              _loadContacts();
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('BBM Lokal'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          // Kartu PIN 9 karakter milik sendiri
          Container(
            width: double.infinity,
            color: const Color(0xFF1E293B),
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'PIN ANDA',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _myPin,
                      style: const TextStyle(
                        color: Colors.lightBlueAccent,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.copy, color: Colors.white),
                  tooltip: 'Salin PIN',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _myPin));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('PIN disalin ke clipboard')),
                    );
                  },
                ),
              ],
            ),
          ),

          // Daftar kontak
          Expanded(
            child: _contacts.isEmpty
                ? const Center(
                    child: Text(
                      'Belum ada kontak.\nTekan tombol + untuk menambah PIN 9 karakter.',
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.separated(
                    itemCount: _contacts.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final contact = _contacts[index];
                      final pin = contact['pin'].toString();
                      final name = contact['name'].toString();
                      final statusMsg = (contact['status_msg'] ?? '').toString();

                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.blueGrey,
                          child: Text(
                            name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          statusMsg.isNotEmpty ? statusMsg : 'PIN: $pin',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Text(
                          pin,
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ChatScreen(
                                peerPin: pin,
                                peerName: name,
                              ),
                            ),
                          );
                          _loadContacts();
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddContactDialog,
        child: const Icon(Icons.person_add),
      ),
    );
  }
}
