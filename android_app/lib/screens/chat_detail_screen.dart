import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import '../services/firebase_chat_service.dart';
import '../services/tau_notification_service.dart';
import '../widgets/chat_timeline_widget.dart';
import '../widgets/media_preview_widget.dart';
import 'user_profile_screen.dart';

class ChatDetailScreen extends StatefulWidget {
  final FirebaseChatService chatService;
  final Map<String, dynamic> contact;
  final void Function(Map<String, dynamic> contact)? onOpenContactProfile;

  const ChatDetailScreen({
    super.key,
    required this.chatService,
    required this.contact,
    this.onOpenContactProfile,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  final TextEditingController _msgController = TextEditingController();
  final Set<String> _selectedMsgIds = <String>{};
  bool _selectionMode = false;
  String _videoQuality = 'HD'; // 'HD' atau '480'
  final List<MediaPreviewItem> _previewItems = <MediaPreviewItem>[];

  String get _peerUid => (widget.contact['uid'] ?? '').toString().trim();
  String get _peerName => (widget.contact['name'] ?? 'Pengguna tau').toString();
  String get _peerPin => (widget.contact['pin'] ?? '').toString();

  @override
  void dispose() {
    _msgController.dispose();
    super.dispose();
  }

  Future<void> _sendText({bool isPing = false}) async {
    final text = _msgController.text.trim();
    if (!isPing && text.isEmpty) return;
    if (!isPing) _msgController.clear();

    await widget.chatService.sendMessage(
      peerUid: _peerUid,
      text: isPing ? 'PING!!!' : text,
      isPing: isPing,
    );
    if (isPing) {
      await TauNotificationService.instance.triggerPingVibration();
    }
  }

  Future<void> _sendLocationWithPermission() async {
    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Izin lokasi diperlukan untuk mengirim lokasi saat ini.')),
      );
      return;
    }
    final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
    await widget.chatService.sendLocationMessage(
      peerUid: _peerUid,
      latitude: pos.latitude,
      longitude: pos.longitude,
      label: 'Lokasi saat ini',
    );
  }

  Future<void> _openContactPickerToSend() async {
    final contacts = await widget.chatService.streamContacts().first;
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF151E29),
        title: const Text('Kirim Kontak', style: TextStyle(color: Colors.white)),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: contacts.length,
            itemBuilder: (_, i) {
              final c = contacts[i];
              return ListTile(
                title: Text((c['name'] ?? '').toString(), style: const TextStyle(color: Colors.white)),
                subtitle: Text((c['pin'] ?? '').toString(), style: const TextStyle(color: Colors.white54)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await widget.chatService.sendContactCardMessage(peerUid: _peerUid, sharedContact: c);
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _showAttachmentSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF151E29),
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo, color: Colors.lightBlueAccent),
              title: const Text('Foto (Tanpa batas ukuran)', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                setState(() {
                  _previewItems.add(
                    MediaPreviewItem(
                      id: 'img_${DateTime.now().millisecondsSinceEpoch}',
                      type: 'image',
                      filePath: '',
                      fileName: 'foto.jpg',
                    ),
                  );
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam, color: Colors.purpleAccent),
              title: Text('Video (Kompres $_videoQuality)', style: TextStyle(color: Colors.white)),
              trailing: DropdownButton<String>(
                value: _videoQuality,
                dropdownColor: const Color(0xFF1E2A3A),
                items: const [
                  DropdownMenuItem(value: 'HD', child: Text('HD', style: TextStyle(color: Colors.white))),
                  DropdownMenuItem(value: '480', child: Text('480p', style: TextStyle(color: Colors.white))),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _videoQuality = v);
                },
              ),
              onTap: () {
                Navigator.pop(ctx);
                setState(() {
                  _previewItems.add(
                    MediaPreviewItem(
                      id: 'vid_${DateTime.now().millisecondsSinceEpoch}',
                      type: 'video',
                      filePath: '',
                      fileName: 'video_${_videoQuality}.mp4',
                      compressionQuality: _videoQuality,
                    ),
                  );
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.location_on, color: Colors.greenAccent),
              title: const Text('Lokasi saat ini', style: TextStyle(color: Colors.white)),
              onTap: () async {
                Navigator.pop(ctx);
                await _sendLocationWithPermission();
              },
            ),
            ListTile(
              leading: const Icon(Icons.person_pin, color: Colors.amberAccent),
              title: const Text('Kontak', style: TextStyle(color: Colors.white)),
              onTap: () async {
                Navigator.pop(ctx);
                await _openContactPickerToSend();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D131A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF151E29),
        title: _selectionMode
            ? Text('${_selectedMsgIds.length} dipilih')
            : InkWell(
                onTap: () {
                  if (widget.onOpenContactProfile != null) {
                    widget.onOpenContactProfile!(widget.contact);
                    return;
                  }
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => UserProfileScreen(
                        authorName: _peerName,
                        authorPin: _peerPin,
                        authorUid: _peerUid,
                        mood: (widget.contact['statusMessage'] ?? 'Online').toString(),
                        photoBase64: (widget.contact['photoBase64'] ?? '').toString(),
                      ),
                    ),
                  );
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_peerName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    if (_peerPin.isNotEmpty) Text('PIN: $_peerPin', style: const TextStyle(fontSize: 11, color: Colors.white60)),
                  ],
                ),
              ),
        actions: [
          if (!_selectionMode)
            IconButton(
              icon: const Icon(Icons.vibration),
              tooltip: 'Kirim PING',
              onPressed: () => _sendText(isPing: true),
            )
          else
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (value) async {
                if (value == 'copy') {
                  Clipboard.setData(ClipboardData(text: _selectedMsgIds.join(', ')));
                } else if (value == 'delete_me') {
                  await widget.chatService.deleteMessagesForMeOnly(_peerUid, _selectedMsgIds);
                } else if (value == 'delete_all') {
                  for (final id in _selectedMsgIds) {
                    try {
                      await widget.chatService.deleteMessageForEveryone(peerUid: _peerUid, messageId: id);
                    } catch (_) {}
                  }
                }
                setState(() {
                  _selectedMsgIds.clear();
                  _selectionMode = false;
                });
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'copy', child: Text('Copy')),
                PopupMenuItem(value: 'forward', child: Text('Teruskan')),
                PopupMenuItem(value: 'edit', child: Text('Edit Pesan')),
                PopupMenuItem(value: 'delete_me', child: Text('Hapus Pesan (HP Ini)')),
                PopupMenuItem(value: 'delete_all', child: Text('Hapus untuk Semua')),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          MediaPreviewBar(
            items: _previewItems,
            onSendAll: () async {
              for (final item in List<MediaPreviewItem>.from(_previewItems)) {
                await widget.chatService.sendMessage(
                  peerUid: _peerUid,
                  text: item.fileName,
                  mediaType: item.type,
                  mediaBase64: item.base64Data ?? '',
                  mediaName: item.fileName,
                );
              }
              setState(() => _previewItems.clear());
            },
            onClearAll: () => setState(() => _previewItems.clear()),
            onForwardSelected: (_) {},
            onSaveSelected: (_) {},
            onDeleteSelected: (targets) {
              final ids = targets.map((e) => e.id).toSet();
              setState(() => _previewItems.removeWhere((e) => ids.contains(e.id)));
            },
          ),
          Expanded(
            child: StreamBuilder<Set<String>>(
              stream: widget.chatService.streamHiddenMessageIds(_peerUid),
              builder: (context, hiddenSnap) {
                final hiddenIds = hiddenSnap.data ?? const <String>{};
                return StreamBuilder<List<Map<String, dynamic>>>(
                  stream: widget.chatService.streamMessages(_peerUid),
                  builder: (context, msgSnap) {
                    return StreamBuilder<List<Map<String, dynamic>>>(
                      stream: widget.chatService.streamCallLogs(_peerUid),
                      builder: (context, callSnap) {
                        final entries = <ChatTimelineEntry>[
                          ...(msgSnap.data ?? const [])
                              .where((m) => !hiddenIds.contains((m['id'] ?? '').toString()))
                              .map((m) => ChatTimelineEntry.fromMap(m, currentUid: widget.chatService.currentUid)),
                          ...(callSnap.data ?? const [])
                              .map((c) => ChatTimelineEntry.fromMap(c, currentUid: widget.chatService.currentUid)),
                        ];
                        return ChatChronologicalTimeline(
                          entries: entries,
                          selectedIds: _selectedMsgIds,
                          onLongPressEntry: (entry) => setState(() {
                            _selectionMode = true;
                            if (!_selectedMsgIds.remove(entry.id)) _selectedMsgIds.add(entry.id);
                          }),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            child: Row(
              children: [
                IconButton(icon: const Icon(Icons.attach_file, color: Colors.white70), onPressed: _showAttachmentSheet),
                Expanded(
                  child: TextField(
                    controller: _msgController,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Tulis pesan...',
                      hintStyle: TextStyle(color: Colors.white54),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: Colors.tealAccent),
                  onPressed: () => _sendText(isPing: false),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
