import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class UserProfileScreen extends StatelessWidget {
  final String authorName;
  final String authorPin;
  final String authorUid;
  final String mood;
  final String photoBase64;
  final bool isOwnProfile;
  final VoidCallback? onStartChat;

  const UserProfileScreen({
    super.key,
    required this.authorName,
    this.authorPin = '',
    this.authorUid = '',
    this.mood = '',
    this.photoBase64 = '',
    this.isOwnProfile = false,
    this.onStartChat,
  });

  Uint8List? _tryDecodeBase64(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  Color _colorFromName(String name) {
    const palette = [
      Color(0xFF0098DA),
      Color(0xFFF27624),
      Color(0xFF10B981),
      Color(0xFF6366F1),
      Color(0xFFEC4899),
    ];
    if (name.isEmpty) return palette.first;
    var hash = 0;
    for (final code in name.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }

  void _copyToClipboard(BuildContext context, String label, String value) {
    if (value.trim().isEmpty || value.trim() == '-') return;
    Clipboard.setData(ClipboardData(text: value.trim()));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label disalin ke clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayName = authorName.trim().isEmpty ? 'Pengguna tau' : authorName.trim();
    final initial = displayName[0].toUpperCase();
    final photoBytes = _tryDecodeBase64(photoBase64);
    final avatarColor = _colorFromName(displayName);
    final pinText = authorPin.trim().isEmpty ? '-' : authorPin.trim().toUpperCase();
    final uidText = authorUid.trim().isEmpty ? '-' : authorUid.trim();
    final moodText = mood.trim().isEmpty ? 'Online' : mood.trim();

    return Scaffold(
      backgroundColor: const Color(0xFF10151C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF18202C),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(isOwnProfile ? 'Profil Saya' : 'Profil $displayName'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 50,
                  backgroundColor: avatarColor,
                  backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                  child: photoBytes == null
                      ? Text(
                          initial,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 34,
                            fontWeight: FontWeight.bold,
                          ),
                        )
                      : null,
                ),
                const SizedBox(height: 14),
                Text(
                  displayName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A2636),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF0098DA)),
                  ),
                  child: Text(
                    'Mode: $moodText',
                    style: const TextStyle(
                      color: Color(0xFF0098DA),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF18202C),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF283548)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Informasi Akun',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                _ProfileInfoRow(
                  icon: Icons.pin_outlined,
                  label: 'PIN',
                  value: pinText,
                  onCopy: pinText != '-'
                      ? () => _copyToClipboard(context, 'PIN', pinText)
                      : null,
                ),
                const Divider(height: 20, color: Color(0xFF263244)),
                _ProfileInfoRow(
                  icon: Icons.badge_outlined,
                  label: 'UID',
                  value: uidText,
                  onCopy: uidText != '-'
                      ? () => _copyToClipboard(context, 'UID', uidText)
                      : null,
                ),
              ],
            ),
          ),
          if (!isOwnProfile && onStartChat != null) ...[
            const SizedBox(height: 18),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0098DA),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onStartChat,
              icon: const Icon(Icons.chat_bubble_outline_rounded),
              label: const Text(
                'Kirim Pesan',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileInfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onCopy;

  const _ProfileInfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFF0098DA), size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (onCopy != null)
          IconButton(
            icon: const Icon(Icons.copy_rounded, color: Color(0xFF94A3B8), size: 18),
            tooltip: 'Salin $label',
            onPressed: onCopy,
          ),
      ],
    );
  }
}
