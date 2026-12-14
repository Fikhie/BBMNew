import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../db/local_db.dart';
import '../services/auth_service.dart';
import '../services/firebase_chat_service.dart';
import '../services/pin_service.dart';
import 'auth_screen.dart';
import 'chat_screen.dart';
import 'pin_barcode_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _myPin = 'MEMUAT...';
  String _myName = 'BBM User';
  String _myEmail = '-';
  String _statusMsg = 'Available - BBM Classic';
  bool _connected = FirebaseChatService.instance.isConnected;
  int _selectedTab = 0;
  List<Map<String, dynamic>> _contacts = [];

  @override
  void initState() {
    super.initState();
    _initHome();

    FirebaseChatService.instance.onConnectionChanged.listen((isConn) {
      if (mounted) {
        setState(() => _connected = isConn);
      }
    });

    FirebaseChatService.instance.onMessage.listen((msg) async {
      final peerPin = (msg['peerPin'] ?? '').toString().toUpperCase();
      if (peerPin.isNotEmpty) {
        final existing = await LocalDb.instance.getContacts();
        final found = existing.any((c) => c['pin'] == peerPin);
        if (!found) {
          final remoteName = await AuthService.lookupContactNameByPin(peerPin);
          await LocalDb.instance.upsertContact(
            pin: peerPin,
            name: remoteName ?? 'PIN $peerPin',
            statusMsg: 'Pesan baru masuk',
          );
        }
        _loadContacts();
      }
    });
  }

  Future<void> _initHome() async {
    final profile = await AuthService.getProfile();
    final pin = profile['pin'] ?? '---------';
    await FirebaseChatService.instance.startForMyPin(pin);

    if (!mounted) return;
    setState(() {
      _myName = profile['name'] ?? 'BBM User';
      _myEmail = profile['email'] ?? '-';
      _myPin = pin;
      _statusMsg = profile['statusMsg'] ?? 'Available - BBM Classic';
      _connected = FirebaseChatService.instance.isConnected;
    });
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
        backgroundColor: const Color(0xFF1E232B),
        title: const Text(
          'Invite PIN (9 Karakter)',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pinCtrl,
              maxLength: 9,
              textCapitalization: TextCapitalization.characters,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'PIN Teman (9 karakter)',
                labelStyle: TextStyle(color: Colors.white70),
                hintText: 'Contoh: 8F2K9M4LP',
                hintStyle: TextStyle(color: Colors.white38),
              ),
            ),
            TextField(
              controller: nameCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Nama Kontak (opsional)',
                labelStyle: TextStyle(color: Colors.white70),
                hintText: 'Kosongkan untuk cek otomatis',
                hintStyle: TextStyle(color: Colors.white38),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal', style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0098DA),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final targetPin = pinCtrl.text.trim().toUpperCase();
              if (!PinService.isValidPin(targetPin)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('PIN harus 9 karakter huruf/angka')),
                );
                return;
              }
              final customName = nameCtrl.text.trim();
              final remoteName = customName.isEmpty
                  ? await AuthService.lookupContactNameByPin(targetPin)
                  : null;
              final displayName = customName.isNotEmpty
                  ? customName
                  : (remoteName ?? 'PIN $targetPin');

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

  Future<void> _openBarcodeMode() async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PinBarcodeScreen(
          myPin: _myPin,
          myName: _myName,
        ),
      ),
    );
    if (added == true) {
      _loadContacts();
    }
  }

  Future<void> _editStatusMessage() async {
    final ctrl = TextEditingController(text: _statusMsg);
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E232B),
        title: const Text('Personal Message', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Tulis status BBM Anda...',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal', style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0098DA),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              await AuthService.updateStatusMsg(ctrl.text);
              if (ctx.mounted) Navigator.pop(ctx);
              _initHome();
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  Widget _buildClassicHeader() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF2B313C), Color(0xFF1A1E24)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        border: Border(bottom: BorderSide(color: Color(0xFF3E4654))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFF14171C),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _connected ? Colors.lightGreenAccent : Colors.orangeAccent,
                width: 1.5,
              ),
            ),
            child: Image.asset('assets/icon/app_icon.png'),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _myName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _connected
                            ? Colors.green.withValues(alpha: 0.25)
                            : Colors.orange.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        _connected ? 'ONLINE' : 'SYNC',
                        style: TextStyle(
                          color: _connected ? Colors.lightGreenAccent : Colors.orangeAccent,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                GestureDetector(
                  onTap: _editStatusMessage,
                  child: Text(
                    _statusMsg,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      'PIN: $_myPin',
                      style: const TextStyle(
                        color: Colors.lightBlueAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: _myPin));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('PIN disalin')),
                        );
                      },
                      child: const Icon(Icons.copy, size: 15, color: Colors.white70),
                    ),
                    const SizedBox(width: 10),
                    InkWell(
                      onTap: _openBarcodeMode,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0098DA),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.qr_code_2, size: 14, color: Colors.white),
                            SizedBox(width: 4),
                            Text(
                              'BARCODE',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatsAndContactsList() {
    if (_contacts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.people_outline, size: 48, color: Colors.white38),
              const SizedBox(height: 10),
              const Text(
                'Belum ada kontak BBM.',
                style: TextStyle(color: Colors.white70, fontSize: 15),
              ),
              const SizedBox(height: 6),
              const Text(
                'Tekan tombol + untuk menambah PIN 9 karakter atau buka BARCODE untuk scan/tampilkan kode PIN.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: _contacts.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF282E38)),
      itemBuilder: (context, index) {
        final contact = _contacts[index];
        final pin = contact['pin'].toString();
        final name = contact['name'].toString();
        final statusMsg = (contact['status_msg'] ?? '').toString();

        return ListTile(
          tileColor: const Color(0xFF181C22),
          leading: CircleAvatar(
            backgroundColor: const Color(0xFF0098DA),
            child: Text(
              name.isNotEmpty ? name[0].toUpperCase() : '?',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
          title: Text(
            name,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            statusMsg.isNotEmpty ? statusMsg : 'PIN: $pin',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
          trailing: Text(
            pin,
            style: const TextStyle(
              fontSize: 11,
              color: Colors.lightBlueAccent,
              fontWeight: FontWeight.w600,
            ),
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
    );
  }

  Widget _buildProfileTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF1E232B),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF343B46)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('PROFIL AKUN', style: TextStyle(color: Colors.white54, fontSize: 11)),
              const SizedBox(height: 8),
              Text('Nama: $_myName', style: const TextStyle(color: Colors.white, fontSize: 15)),
              const SizedBox(height: 4),
              Text('Email: $_myEmail', style: const TextStyle(color: Colors.white70, fontSize: 14)),
              const SizedBox(height: 4),
              Text(
                'PIN 9 Karakter: $_myPin',
                style: const TextStyle(
                  color: Colors.lightBlueAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ElevatedButton.icon(
          onPressed: _openBarcodeMode,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0098DA),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          icon: const Icon(Icons.qr_code_2),
          label: const Text('Mode Barcode / QR PIN'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () async {
            await AuthService.logout();
            if (!mounted) return;
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const AuthScreen()),
            );
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: const BorderSide(color: Colors.redAccent),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          icon: const Icon(Icons.logout),
          label: const Text('Keluar / Ganti Akun'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF14171C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101318),
        foregroundColor: Colors.white,
        title: Row(
          children: [
            Image.asset('assets/icon/app_icon.png', width: 26, height: 26),
            const SizedBox(width: 8),
            const Text('BBM', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Barcode PIN',
            icon: const Icon(Icons.qr_code_2, color: Colors.lightBlueAccent),
            onPressed: _openBarcodeMode,
          ),
          IconButton(
            tooltip: 'Tambah Kontak PIN',
            icon: const Icon(Icons.person_add, color: Colors.white),
            onPressed: _showAddContactDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildClassicHeader(),
          Expanded(
            child: _selectedTab == 2 ? _buildProfileTab() : _buildChatsAndContactsList(),
          ),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedTab,
        backgroundColor: const Color(0xFF101318),
        selectedItemColor: const Color(0xFF0098DA),
        unselectedItemColor: Colors.white54,
        onTap: (idx) => setState(() => _selectedTab = idx),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.chat_bubble), label: 'Chats'),
          BottomNavigationBarItem(icon: Icon(Icons.contacts), label: 'Contacts'),
          BottomNavigationBarItem(icon: Icon(Icons.account_circle), label: 'Me'),
        ],
      ),
    );
  }
}
