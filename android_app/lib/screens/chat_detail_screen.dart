import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import '../services/firebase_chat_service.dart';
import '../services/tau_notification_service.dart';
import '../widgets/chat_timeline_widget.dart';
import '../widgets/media_preview_widget.dart';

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
  final TextEditingController _searchController = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final Set<String> _selectedMsgIds = <String>{};
  final Map<String, Map<String, dynamic>> _latestMsgMap = <String, Map<String, dynamic>>{};
  bool _selectionMode = false;
  bool _isSearching = false;
  String _searchQuery = '';
  final List<MediaPreviewItem> _previewItems = <MediaPreviewItem>[];

  String get _peerUid => (widget.contact['uid'] ?? '').toString().trim();
  String get _peerName => (widget.contact['name'] ?? 'Pengguna tau').toString();

  @override
  void dispose() {
    _msgController.dispose();
    _searchController.dispose();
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

  Future<String?> _compressMediaSilentlyToHdd(String sourcePath, {required bool isVideo}) async {
    try {
      final dir = await getTemporaryDirectory();
      final ext = isVideo ? 'mp4' : 'jpg';
      final targetPath = '${dir.path}/tau_silent_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final srcFile = File(sourcePath);
      if (!await srcFile.exists()) return sourcePath;
      await srcFile.copy(targetPath);
      return targetPath;
    } catch (_) {
      return sourcePath;
    }
  }

  Future<void> _pickAndSendPhotoSilent() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1024, maxHeight: 1024, imageQuality: 70);
    if (picked == null) return;
    final hddPath = await _compressMediaSilentlyToHdd(picked.path, isVideo: false);
    if (!mounted || hddPath == null) return;
    setState(() {
      _previewItems.add(
        MediaPreviewItem(
          id: 'img_${DateTime.now().millisecondsSinceEpoch}',
          type: 'image',
          filePath: hddPath,
          fileName: picked.name,
        ),
      );
    });
  }

  Future<void> _pickAndSendVideoSilent() async {
    final picked = await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 45));
    if (picked == null) return;
    final hddPath = await _compressMediaSilentlyToHdd(picked.path, isVideo: true);
    if (!mounted || hddPath == null) return;
    setState(() {
      _previewItems.add(
        MediaPreviewItem(
          id: 'vid_${DateTime.now().millisecondsSinceEpoch}',
          type: 'video',
          filePath: hddPath,
          fileName: picked.name,
          compressionQuality: '480',
        ),
      );
    });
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
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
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
              title: const Text('Foto', style: TextStyle(color: Colors.white)),
              onTap: () async {
                Navigator.pop(ctx);
                await _pickAndSendPhotoSilent();
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam, color: Colors.purpleAccent),
              title: const Text('Video', style: TextStyle(color: Colors.white)),
              onTap: () async {
                Navigator.pop(ctx);
                await _pickAndSendVideoSilent();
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

  void _openProfileWithoutUid() {
    if (widget.onOpenContactProfile != null) {
      widget.onOpenContactProfile!(widget.contact);
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF151E29),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_peerName, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Status: ${(widget.contact['statusMessage'] ?? '-').toString()}', style: const TextStyle(color: Colors.white70)),
            if ((widget.contact['pin'] ?? '').toString().isNotEmpty)
              Text('PIN: ${(widget.contact['pin'] ?? '').toString()}', style: const TextStyle(color: Colors.white70)),
          ],
        ),
      ),
    );
  }

  bool _canEditSingleSelected() {
    if (_selectedMsgIds.length != 1) return false;
    final id = _selectedMsgIds.first;
    final m = _latestMsgMap[id];
    if (m == null) return false;
    final senderUid = (m['senderUid'] ?? '').toString();
    if (senderUid != widget.chatService.currentUid) return false;
    final ts = ChatTimelineEntry.parseTimestampMs(m['timestampMs'] ?? m['timestamp'] ?? m['createdAt']);
    return DateTime.now().millisecondsSinceEpoch - ts < 60 * 1000;
  }

  Future<void> _editSelectedMessage() async {
    if (!_canEditSingleSelected()) return;
    final id = _selectedMsgIds.first;
    final m = _latestMsgMap[id]!;
    final ctrl = TextEditingController(text: (m['text'] ?? '').toString());
    final nextText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Pesan'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Simpan')),
        ],
      ),
    );
    if (nextText == null || nextText.isEmpty) return;
    try {
      await (widget.chatService as dynamic).editMessage(peerUid: _peerUid, messageId: id, text: nextText);
    } catch (_) {}
    setState(() {
      _selectedMsgIds.clear();
      _selectionMode = false;
    });
  }

  Future<void> _deleteSelectedMessagesSmart() async {
    final myUid = widget.chatService.currentUid;
    final localOnlyIds = <String>{};
    for (final id in _selectedMsgIds) {
      final m = _latestMsgMap[id];
      final isMe = m != null && (m['senderUid'] ?? '').toString() == myUid;
      if (isMe) {
        try {
          await widget.chatService.deleteMessageForEveryone(peerUid: _peerUid, messageId: id);
        } catch (_) {}
      } else {
        localOnlyIds.add(id);
      }
    }
    if (localOnlyIds.isNotEmpty) {
      await widget.chatService.deleteMessagesForMeOnly(_peerUid, localOnlyIds);
    }
    setState(() {
      _selectedMsgIds.clear();
      _selectionMode = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = _canEditSingleSelected();

    return Scaffold(
      backgroundColor: const Color(0xFF0D131A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF151E29),
        leading: _selectionMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() {
                  _selectedMsgIds.clear();
                  _selectionMode = false;
                }),
              )
            : null,
        title: _selectionMode
            ? Text('${_selectedMsgIds.length} dipilih')
            : InkWell(
                onTap: _openProfileWithoutUid,
                child: Text(_peerName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
        actions: [
          if (!_selectionMode) ...[
            IconButton(
              icon: Icon(_isSearching ? Icons.close_rounded : Icons.search_rounded),
              tooltip: 'Cari Pesan',
              onPressed: () => setState(() {
                _isSearching = !_isSearching;
                if (!_isSearching) {
                  _searchQuery = '';
                  _searchController.clear();
                }
              }),
            ),
            IconButton(
              icon: const Icon(Icons.vibration),
              tooltip: 'Kirim PING',
              onPressed: () => _sendText(isPing: true),
            ),
          ] else
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (value) async {
                if (value == 'delete') {
                  await _deleteSelectedMessagesSmart();
                } else if (value == 'copy') {
                  final texts = _selectedMsgIds
                      .map((id) => (_latestMsgMap[id]?['text'] ?? '').toString())
                      .where((t) => t.isNotEmpty)
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: texts));
                  setState(() {
                    _selectedMsgIds.clear();
                    _selectionMode = false;
                  });
                } else if (value == 'edit') {
                  await _editSelectedMessage();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'delete', child: Text('Hapus pesan')),
                const PopupMenuItem(value: 'copy', child: Text('Salin pesan')),
                if (_selectedMsgIds.length == 1 && canEdit) const PopupMenuItem(value: 'edit', child: Text('Edit pesan')),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (_isSearching)
            Container(
              color: const Color(0xFF151E29),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Cari pesan...',
                  hintStyle: TextStyle(color: Colors.white54),
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim().toLowerCase()),
              ),
            ),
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
                        final rawMsgs = (msgSnap.data ?? const [])
                            .where((m) => !hiddenIds.contains((m['id'] ?? '').toString()))
                            .toList();
                        _latestMsgMap
                          ..clear()
                          ..addEntries(rawMsgs.map((m) => MapEntry((m['id'] ?? '').toString(), m)));

                        final filteredMsgs = _searchQuery.isEmpty
                            ? rawMsgs
                            : rawMsgs.where((m) => (m['text'] ?? '').toString().toLowerCase().contains(_searchQuery)).toList();

                        final entries = <ChatTimelineEntry>[
                          ...filteredMsgs.map((m) => ChatTimelineEntry.fromMap(m, currentUid: widget.chatService.currentUid)),
                          ...(callSnap.data ?? const [])
                              .map((c) => ChatTimelineEntry.fromMap(c, currentUid: widget.chatService.currentUid)),
                        ];
                        return ChatChronologicalTimeline(
                          entries: entries,
                          selectedIds: _selectedMsgIds,
                          onLongPressEntry: (entry) => setState(() {
                            _selectionMode = true;
                            if (!_selectedMsgIds.remove(entry.id)) {
                              _selectedMsgIds.add(entry.id);
                            } else if (_selectedMsgIds.isEmpty) {
                              _selectionMode = false;
                            }
                          }),
                          onTapEntry: (entry) {
                            if (!_selectionMode) return;
                            setState(() {
                              if (!_selectedMsgIds.remove(entry.id)) {
                                _selectedMsgIds.add(entry.id);
                              }
                              if (_selectedMsgIds.isEmpty) _selectionMode = false;
                            });
                          },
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
