import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../services/firebase_chat_service.dart';
import 'pin_barcode_screen.dart';

class TauContactListScreen extends StatefulWidget {
  final List<Map<String, dynamic>> initialContacts;
  final void Function(Map<String, dynamic> contact)? onOpenChat;
  final void Function(Map<String, dynamic> contact)? onCallContact;

  const TauContactListScreen({
    super.key,
    this.initialContacts = const [],
    this.onOpenChat,
    this.onCallContact,
  });

  @override
  State<TauContactListScreen> createState() => _TauContactListScreenState();
}

class _TauContactListScreenState extends State<TauContactListScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  late List<Map<String, dynamic>> _contacts;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _contacts = widget.initialContacts.map((c) => Map<String, dynamic>.from(c)).toList();
  }

  String _contactPin(Map<String, dynamic> contact) {
    return (contact['pin'] ?? contact['userPin'] ?? contact['id'] ?? '').toString().trim().toUpperCase();
  }

  String _contactName(Map<String, dynamic> contact) {
    final name = (contact['name'] ?? contact['displayName'] ?? contact['username'] ?? _contactPin(contact))
        .toString()
        .trim();
    return name.isEmpty ? 'Kontak tau' : name;
  }

  String? _contactPhotoBase64(Map<String, dynamic> contact) {
    final raw = contact['photoBase64'] ?? contact['avatarBase64'] ?? contact['photo'];
    if (raw == null) return null;
    final str = raw.toString().trim();
    return str.isEmpty ? null : str;
  }

  Uint8List? _decodeBytes(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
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

  Future<void> _openContactProfile(Map<String, dynamic> contact) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ContactProfileDetailScreen(
          contact: contact,
          onChatPressed: () async {
            if (widget.onOpenChat != null) {
              widget.onOpenChat!(contact);
            } else {
              _showSnack('Membuka chat dengan ${_contactName(contact)}...');
            }
          },
          onCallPressed: () async {
            if (widget.onCallContact != null) {
              widget.onCallContact!(contact);
            } else {
              _showSnack('Memulai panggilan ke ${_contactName(contact)}...');
            }
          },
          onDeletePressed: () async {
            final pin = _contactPin(contact);
            setState(() => _isBusy = true);
            try {
              await (_chatService as dynamic).deleteContactByPin(pin);
            } catch (_) {}
            if (!mounted) return;
            setState(() {
              _contacts.removeWhere((c) => _contactPin(c) == pin);
              _isBusy = false;
            });
            _showSnack('${_contactName(contact)} dihapus dari daftar kontak.');
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Daftar Kontak'),
      ),
      body: Stack(
        children: [
          _contacts.isEmpty
              ? const Center(
                  child: Text('Belum ada kontak tersimpan.'),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _contacts.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final contact = _contacts[index];
                    final pin = _contactPin(contact);
                    final name = _contactName(contact);
                    final photoBytes = _decodeBytes(_contactPhotoBase64(contact));

                    // Daftar kontak bersih: tanpa tombol chat/delete langsung di baris daftar.
                    // Menekan kotak/baris kontak membuka profil kontak.
                    return InkWell(
                      onTap: () => _openContactProfile(contact),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 24,
                              backgroundColor: const Color(0xFF0098DA).withOpacity(0.14),
                              backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                              child: photoBytes == null
                                  ? Text(
                                      name.isNotEmpty ? name[0].toUpperCase() : '?',
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    pin.isNotEmpty ? 'PIN: $pin' : 'Kontak tau',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, color: Colors.grey),
                          ],
                        ),
                      ),
                    );
                  },
                ),
          if (_isBusy)
            Container(
              color: Colors.black38,
              child: const Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}

class ContactProfileDetailScreen extends StatelessWidget {
  final Map<String, dynamic> contact;
  final Future<void> Function() onChatPressed;
  final Future<void> Function() onDeletePressed;
  final Future<void> Function() onCallPressed;

  const ContactProfileDetailScreen({
    super.key,
    required this.contact,
    required this.onChatPressed,
    required this.onDeletePressed,
    required this.onCallPressed,
  });

  String get _pin =>
      (contact['pin'] ?? contact['userPin'] ?? contact['id'] ?? 'TAU000001').toString().trim().toUpperCase();

  String get _displayName {
    final raw = (contact['name'] ?? contact['displayName'] ?? contact['username'] ?? _pin).toString().trim();
    return raw.isEmpty ? 'Kontak tau' : raw;
  }

  String? get _photoBase64 {
    final raw = contact['photoBase64'] ?? contact['avatarBase64'] ?? contact['photo'];
    if (raw == null) return null;
    final str = raw.toString().trim();
    return str.isEmpty ? null : str;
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

  Future<void> _showPinOrBarcodeDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN / Barcode Kontak'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _displayName,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.black26),
              ),
              child: Column(
                children: [
                  const Icon(Icons.qr_code_2_rounded, size: 84, color: Colors.black87),
                  const SizedBox(height: 8),
                  Text(
                    'TAU_PIN:$_pin',
                    style: const TextStyle(
                      color: Colors.black87,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PinBarcodeScreen(
                    pin: _pin,
                    displayName: _displayName,
                  ),
                ),
              );
            },
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text('Buka Layar Barcode'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleMenuSelection(BuildContext context, String action) async {
    switch (action) {
      case 'chat':
        Navigator.pop(context);
        await onChatPressed();
        break;
      case 'delete':
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Hapus Kontak'),
            content: Text('Hapus "$_displayName" ($_pin) dari daftar kontak?'),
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
        if (confirm == true) {
          if (context.mounted) Navigator.pop(context);
          await onDeletePressed();
        }
        break;
      case 'call':
        await onCallPressed();
        break;
      case 'pin_barcode':
        await _showPinOrBarcodeDialog(context);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final photoBytes = _decodePhoto(_photoBase64);
    final statusText = (contact['status'] ?? contact['bio'] ?? 'Aktif di tau').toString().trim();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profil Kontak'),
        actions: [
          // Menu titik 3 di dalam profil kontak: Chat, Hapus, Telp, Tampilkan PIN atau Barcode
          PopupMenuButton<String>(
            tooltip: 'Opsi Kontak',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) => _handleMenuSelection(context, value),
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'chat',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.chat_rounded, color: Color(0xFF0098DA)),
                  title: Text('Chat'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'call',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.call_rounded, color: Colors.green),
                  title: Text('Telp'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'pin_barcode',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.qr_code_2_rounded, color: Color(0xFF0098DA)),
                  title: Text('Tampilkan PIN atau Barcode'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'delete',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                  title: Text('Hapus', style: TextStyle(color: Colors.redAccent)),
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 44,
                    backgroundColor: const Color(0xFF0098DA).withOpacity(0.15),
                    backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                    child: photoBytes == null
                        ? Text(
                            _displayName.isNotEmpty ? _displayName[0].toUpperCase() : '?',
                            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                          )
                        : null,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _displayName,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'PIN: $_pin',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0098DA),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    statusText.isEmpty ? 'Aktif di tau' : statusText,
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Ketuk ikon titik tiga (⋮) di pojok kanan atas untuk Chat, Hapus, Telp, atau Tampilkan PIN atau Barcode.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
