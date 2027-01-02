import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/local_store_service.dart';
import '../services/sound_service.dart';
import '../widgets/tau_media_viewer.dart';
import 'call_screen.dart';
import 'emoji_picker_bar.dart';
import 'user_profile_screen.dart';

class ChatScreen extends StatefulWidget {
  final String peerUid;
  final String peerName;
  final String peerPin;
  final String? peerPhotoBase64;

  const ChatScreen({
    super.key,
    required this.peerUid,
    required this.peerName,
    required this.peerPin,
    this.peerPhotoBase64,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final LocalStoreService _localStore = LocalStoreService.instance;
  final SoundService _soundService = SoundService();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  int _lastCount = 0;
  String _lastMsgId = '';
  bool _initialScrolled = false;
  bool _showScrollToBottom = false;
  final Set<String> _markedReadIds = {};
  StreamSubscription<void>? _contactSub;
  StreamSubscription<void>? _playerCompleteSub;

  late String _resolvedPeerName;
  late String _resolvedPeerPin;
  String _resolvedPeerPhotoBase64 = '';
  String _resolvedPeerMood = 'Online';

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  String? _playingMsgId;
  final Set<String> _notifiedMsgIds = {};
  bool _initializedStream = false;

  bool _showEmoji = false;
  bool _showMoreMenu = false;

  // Pending media preview (tidak pernah terkirim saat dihapus)
  String? _pendingMediaType;
  String? _pendingMediaName;
  String? _pendingMediaBase64;
  bool _isSendingMedia = false;

  final Set<String> _selectedMsgIds = <String>{};
  final Map<String, Map<String, dynamic>> _latestMsgMap = <String, Map<String, dynamic>>{};
  bool _isDeletingMsgs = false;
  Stream<List<Map<String, dynamic>>>? _messagesStream;

  bool get _isSelectionMode => _selectedMsgIds.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _resolvedPeerName = widget.peerName;
    _resolvedPeerPin = widget.peerPin;
    _resolvedPeerPhotoBase64 = (widget.peerPhotoBase64 ?? '').trim();
    _messagesStream = _chatService.streamMessages(widget.peerUid);
    _scrollCtrl.addListener(_onScrollChanged);
    _playerCompleteSub = _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playingMsgId = null);
    });
    _syncPeerFromMasterContact();
    _contactSub = _localStore.changes.listen((_) => _syncPeerFromMasterContact());
  }

  Future<void> _syncPeerFromMasterContact() async {
    final c = await _localStore.findContact(uid: widget.peerUid, pin: widget.peerPin);
    if (!mounted || c == null) return;
    final name = (c['name'] ?? '').toString().trim();
    final pin = (c['pin'] ?? '').toString().trim();
    final photo = (c['photoBase64'] ?? '').toString().trim();
    final mood = (c['statusMessage'] ?? '').toString().trim();
    if (name != _resolvedPeerName ||
        pin != _resolvedPeerPin ||
        photo != _resolvedPeerPhotoBase64 ||
        (mood.isNotEmpty && mood != _resolvedPeerMood)) {
      setState(() {
        if (name.isNotEmpty) _resolvedPeerName = name;
        if (pin.isNotEmpty) _resolvedPeerPin = pin;
        if (photo.isNotEmpty) _resolvedPeerPhotoBase64 = photo;
        if (mood.isNotEmpty) _resolvedPeerMood = mood;
      });
    }
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients) return;
    final shouldShow = _scrollCtrl.position.pixels > 240;
    if (shouldShow != _showScrollToBottom && mounted) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  void _openPeerProfile() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          authorName: _resolvedPeerName,
          authorPin: _resolvedPeerPin,
          authorUid: widget.peerUid,
          mood: _resolvedPeerMood,
          photoBase64: _resolvedPeerPhotoBase64,
        ),
      ),
    );
  }

  void _toggleMsgSelection(String msgId) {
    if (msgId.trim().isEmpty || _isDeletingMsgs) return;
    setState(() {
      if (!_selectedMsgIds.remove(msgId)) {
        _selectedMsgIds.add(msgId);
      }
    });
  }

  void _clearMsgSelection() {
    if (_selectedMsgIds.isEmpty) return;
    setState(() => _selectedMsgIds.clear());
  }

  Future<void> _deleteSelectedMessages() async {
    if (_selectedMsgIds.isEmpty || _isDeletingMsgs) return;
    final ids = _selectedMsgIds.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Pesan'),
        content: Text('Hapus ${ids.length} pesan terpilih?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isDeletingMsgs = true);
    try {
      await _chatService.deleteMessages(widget.peerUid, ids);
      if (!mounted) return;
      _clearMsgSelection();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${ids.length} pesan berhasil dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus pesan: $e')),
      );
    } finally {
      if (mounted) setState(() => _isDeletingMsgs = false);
    }
  }

  void _handleIncomingSound(List<Map<String, dynamic>> msgs, String myUid) {
    final currentIds = msgs.map((m) => (m['id'] ?? '').toString()).where((id) => id.isNotEmpty).toSet();
    if (!_initializedStream) {
      _notifiedMsgIds.addAll(currentIds);
      _initializedStream = true;
      return;
    }

    for (final m in msgs) {
      final msgId = (m['id'] ?? '').toString();
      final senderUid = (m['senderUid'] ?? '').toString();
      if (msgId.isEmpty || senderUid == myUid || _notifiedMsgIds.contains(msgId)) continue;
      _notifiedMsgIds.add(msgId);
      final uniqueKey = '${widget.peerUid}:$msgId';
      if (!FirebaseChatService.canPlayNotificationForMessage(uniqueKey)) continue;
      final isPing = m['isPing'] == true;
      if (isPing) {
        Vibration.hasVibrator().then((v) {
          if (v == true) Vibration.vibrate(duration: 350);
        });
      }
      _soundService.playChatNotification(isPing: isPing);
    }
  }

  void _markUnreadMessages(List<Map<String, dynamic>> msgs, String myUid) {
    for (final m in msgs) {
      final msgId = (m['id'] ?? '').toString();
      final senderUid = (m['senderUid'] ?? '').toString();
      final status = (m['status'] ?? 'D').toString();
      if (msgId.isEmpty || senderUid == myUid || status != 'D') continue;
      if (_markedReadIds.contains(msgId)) continue;
      _markedReadIds.add(msgId);
      _chatService.markMessageRead(widget.peerUid, msgId);
    }
  }

  void _insertEmoji(String emoji) {
    final text = _msgCtrl.text;
    final sel = _msgCtrl.selection;
    if (sel.isValid && sel.start >= 0 && sel.end >= 0) {
      final next = text.replaceRange(sel.start, sel.end, emoji);
      _msgCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + emoji.length),
      );
    } else {
      _msgCtrl.text = '$text$emoji';
      _msgCtrl.selection = TextSelection.collapsed(offset: _msgCtrl.text.length);
    }
  }

  bool _isNearBottom() {
    if (!_scrollCtrl.hasClients) return true;
    return _scrollCtrl.position.pixels <= 240;
  }

  void _scrollToBottom({bool animated = true, bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      if (!force && _initialScrolled && !_isNearBottom()) return;
      if (!animated || force) {
        _scrollCtrl.jumpTo(0.0);
      } else {
        _scrollCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _clearPendingMedia() {
    setState(() {
      _pendingMediaType = null;
      _pendingMediaName = null;
      _pendingMediaBase64 = null;
    });
  }

  Future<void> _sendPendingMedia() async {
    if (_pendingMediaBase64 == null || _pendingMediaBase64!.isEmpty || _isSendingMedia) return;
    final mediaType = _pendingMediaType ?? 'file';
    final mediaName = _pendingMediaName ?? 'lampiran';
    final mediaBase64 = _pendingMediaBase64!;
    final caption = _msgCtrl.text.trim();

    setState(() => _isSendingMedia = true);
    try {
      await _chatService.unhideChatPeer(widget.peerUid);
      final defaultLabel = mediaType == 'photo'
          ? 'Foto'
          : (mediaType == 'video' ? 'Video: $mediaName' : 'File: $mediaName');
      await _chatService.sendMessage(
        peerUid: widget.peerUid,
        text: caption.isNotEmpty ? caption : defaultLabel,
        mediaType: mediaType,
        mediaBase64: mediaBase64,
        mediaName: mediaName,
      );
      _msgCtrl.clear();
      _clearPendingMedia();
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim lampiran: $e'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _isSendingMedia = false);
    }
  }

  Future<void> _sendText() async {
    if (_pendingMediaBase64 != null && _pendingMediaBase64!.isNotEmpty) {
      await _sendPendingMedia();
      return;
    }
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();
    setState(() {
      _showEmoji = false;
      _showMoreMenu = false;
    });
    try {
      await _chatService.unhideChatPeer(widget.peerUid);
      await _chatService.sendMessage(peerUid: widget.peerUid, text: text);
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      _msgCtrl.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pesan gagal terkirim: $e'), backgroundColor: Colors.redAccent),
      );
    }
  }

  Future<void> _sendPhoto() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 72);
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      if (!mounted) return;
      setState(() {
        _pendingMediaType = 'photo';
        _pendingMediaName = picked.name;
        _pendingMediaBase64 = base64Encode(bytes);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal memilih foto: $e')));
    }
  }

  Future<void> _sendVideo() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 30));
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      if (bytes.lengthInBytes > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ukuran video terlalu besar (maks. ~2.5 MB).')));
        return;
      }
      if (!mounted) return;
      setState(() {
        _pendingMediaType = 'video';
        _pendingMediaName = picked.name;
        _pendingMediaBase64 = base64Encode(bytes);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal memilih video: $e')));
    }
  }

  Future<void> _sendFile() async {
    setState(() => _showMoreMenu = false);
    try {
      final result = await FilePicker.platform.pickFiles(withData: true);
      if (result == null || result.files.isEmpty) return;
      final pf = result.files.first;
      final Uint8List? rawBytes = pf.bytes ??
          (pf.path != null ? await File(pf.path!).readAsBytes() : null);
      if (rawBytes == null || rawBytes.isEmpty) return;
      if (rawBytes.length > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2.5 MB).')));
        return;
      }
      final Uint8List bytes = rawBytes;
      final String encoded = base64Encode(bytes);
      if (!mounted) return;
      setState(() {
        _pendingMediaType = 'file';
        _pendingMediaName = pf.name;
        _pendingMediaBase64 = encoded;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal memilih file: $e')));
    }
  }

  Future<void> _sendPing() async {
    setState(() => _showMoreMenu = false);
    if (await Vibration.hasVibrator() ?? false) Vibration.vibrate(duration: 350);
    await _chatService.unhideChatPeer(widget.peerUid);
    await _chatService.sendMessage(peerUid: widget.peerUid, text: 'PING!!!', isPing: true);
    _scrollToBottom(force: true);
  }

  Future<void> _sendLocationInfo() async {
    setState(() => _showMoreMenu = false);
    await _chatService.unhideChatPeer(widget.peerUid);
    await _chatService.sendMessage(peerUid: widget.peerUid, text: 'Lokasi: Berbagi lokasi pengguna tau', mediaType: 'location');
    _scrollToBottom(force: true);
  }

  Future<void> _sendContactInfo() async {
    setState(() => _showMoreMenu = false);
    await _chatService.unhideChatPeer(widget.peerUid);
    await _chatService.sendMessage(peerUid: widget.peerUid, text: 'Kontak: $_resolvedPeerName (PIN: $_resolvedPeerPin)', mediaType: 'contact');
    _scrollToBottom(force: true);
  }

  Future<void> _toggleVoiceRecord() async {
    if (_isRecording) {
      _recordTimer?.cancel();
      final path = await _recorder.stop();
      final duration = _recordSec < 1 ? 1 : _recordSec;
      setState(() {
        _isRecording = false;
        _recordSec = 0;
      });
      if (path != null && File(path).existsSync()) {
        final bytes = await File(path).readAsBytes();
        await _chatService.unhideChatPeer(widget.peerUid);
        await _chatService.sendMessage(
          peerUid: widget.peerUid,
          text: 'Pesan suara (${duration}s)',
          audioBase64: base64Encode(bytes),
          audioDurationSec: duration,
        );
        _scrollToBottom(force: true);
      }
      return;
    }

    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Izin mikrofon diperlukan untuk mengirim voice.')));
      return;
    }

    final dir = await getTemporaryDirectory();
    final filePath = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100), path: filePath);
    setState(() {
      _isRecording = true;
      _recordSec = 0;
      _showMoreMenu = false;
    });
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recordSec++);
    });
  }

  Future<void> _playVoice(String msgId, String audioBase64) async {
    if (audioBase64.isEmpty) return;
    try {
      if (_playingMsgId == msgId) {
        await _player.stop();
        setState(() => _playingMsgId = null);
        return;
      }
      final bytes = base64Decode(audioBase64);
      final dir = await getTemporaryDirectory();
      final tempFile = File('${dir.path}/play_$msgId.m4a');
      await tempFile.writeAsBytes(bytes, flush: true);
      setState(() => _playingMsgId = msgId);
      await _player.play(DeviceFileSource(tempFile.path));
    } catch (_) {
      if (!mounted) return;
      setState(() => _playingMsgId = null);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gagal memutar pesan suara.')));
    }
  }

  void _openCall(bool isVideo) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen(peerUid: widget.peerUid, peerName: _resolvedPeerName, peerPin: _resolvedPeerPin, isVideo: isVideo),
      ),
    );
  }

  Future<void> _deleteCurrentChat() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Chat'),
        content: Text('Hapus seluruh percakapan dengan "$_resolvedPeerName"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _chatService.deleteChat(widget.peerUid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Percakapan berhasil dihapus.')));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal menghapus chat: $e')));
    }
  }

  Widget _buildMoreMenuPopup(bool isDark) {
    final menuBg = isDark ? const Color(0xFF1C2430) : Colors.white;
    final textCol = isDark ? Colors.white : const Color(0xFF12161C);
    return Align(
      alignment: Alignment.bottomRight,
      child: Container(
        margin: const EdgeInsets.only(right: 12, bottom: 8),
        width: 190,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: menuBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              decoration: BoxDecoration(color: const Color(0xFFF27624), borderRadius: BorderRadius.circular(10)),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _sendPing,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.notifications_active_rounded, color: Colors.white, size: 20),
                      SizedBox(width: 10),
                      Text('PING!!!', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(Icons.location_on_rounded, color: textCol, size: 20), title: Text('Lokasi', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)), onTap: _sendLocationInfo),
            ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(Icons.perm_contact_cal_rounded, color: textCol, size: 20), title: Text('Kontak', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)), onTap: _sendContactInfo),
            ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(Icons.audiotrack_rounded, color: textCol, size: 20), title: Text('Audio', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)), onTap: _toggleVoiceRecord),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingMediaBanner(bool isDark) {
    if (_pendingMediaBase64 == null || _pendingMediaBase64!.isEmpty) return const SizedBox.shrink();
    final kind = _pendingMediaType ?? 'file';
    Uint8List? previewBytes;
    if (kind == 'photo' || kind == 'video') {
      try {
        previewBytes = base64Decode(_pendingMediaBase64!);
      } catch (_) {}
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1A222D) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF0098DA).withOpacity(0.5)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: kind == 'photo' && previewBytes != null
                ? Image.memory(previewBytes, width: 52, height: 52, fit: BoxFit.cover)
                : Container(
                    width: 52,
                    height: 52,
                    color: const Color(0xFF0098DA).withOpacity(0.18),
                    child: Icon(
                      kind == 'video' ? Icons.videocam_rounded : Icons.insert_drive_file_rounded,
                      color: const Color(0xFF0098DA),
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _pendingMediaName ?? 'Lampiran',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                Text(
                  'Siap dikirim (hapus preview tidak mengirim pesan)',
                  style: TextStyle(fontSize: 11, color: isDark ? Colors.white60 : Colors.black54),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.redAccent),
            tooltip: 'Batal lampiran',
            onPressed: _isSendingMedia ? null : _clearPendingMedia,
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionTile({required IconData icon, required String label, required Color circleColor, required VoidCallback onTap, bool isActive = false}) {
    final isDark = appThemeService.isDarkMode;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: circleColor, shape: BoxShape.circle, border: isActive ? Border.all(color: Colors.white, width: 2) : null),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(height: 4),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : Colors.black87)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _playerCompleteSub?.cancel();
    _contactSub?.cancel();
    _scrollCtrl.removeListener(_onScrollChanged);
    _recordTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = _chatService.currentUid;
    final isDark = appThemeService.isDarkMode;
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;
    final actionRowBg = isDark ? const Color(0xFF141920) : const Color(0xFFF3F6F9);
    final photoBytes = TauMediaViewerHelper.decodeCachedBase64('peer_${widget.peerUid}', _resolvedPeerPhotoBase64);
    final initial = _resolvedPeerName.trim().isNotEmpty ? _resolvedPeerName.trim()[0].toUpperCase() : 'T';

    return Scaffold(
      appBar: _isSelectionMode
          ? AppBar(
              leading: IconButton(icon: const Icon(Icons.close_rounded), tooltip: 'Batal pilih', onPressed: _isDeletingMsgs ? null : _clearMsgSelection),
              title: Text('${_selectedMsgIds.length} pesan dipilih'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.copy_rounded),
                  tooltip: 'Salin Pesan Terpilih',
                  onPressed: () {
                    final texts = _selectedMsgIds
                        .map((id) => (_latestMsgMap[id]?['text'] ?? '').toString())
                        .where((t) => t.isNotEmpty)
                        .join('\n');
                    Clipboard.setData(ClipboardData(text: texts));
                    _clearMsgSelection();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Pesan terpilih disalin.')),
                    );
                  },
                ),
                IconButton(
                  icon: _isDeletingMsgs ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.delete_rounded, color: Colors.redAccent),
                  tooltip: 'Hapus Pesan Terpilih',
                  onPressed: _isDeletingMsgs ? null : _deleteSelectedMessages,
                ),
              ],
            )
          : AppBar(
              title: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: _openPeerProfile,
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFF0098DA),
                      backgroundImage: photoBytes != null ? MemoryImage(photoBytes) : null,
                      child: photoBytes == null ? Text(initial, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)) : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_resolvedPeerName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                          Text('PIN: $_resolvedPeerPin', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white70)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                IconButton(icon: const Icon(Icons.call), tooltip: 'Telpon', onPressed: () => _openCall(false)),
                IconButton(icon: const Icon(Icons.videocam), tooltip: 'Video Call', onPressed: () => _openCall(true)),
                IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Hapus Chat', onPressed: _deleteCurrentChat),
              ],
            ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _messagesStream,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return ListView(
                          physics: const ClampingScrollPhysics(),
                          children: [SizedBox(height: MediaQuery.of(context).size.height * 0.55, child: Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('Gagal memuat pesan: ${snapshot.error}', textAlign: TextAlign.center))))],
                        );
                      }
                      final msgs = snapshot.data ?? const <Map<String, dynamic>>[];
                      _latestMsgMap
                        ..clear()
                        ..addEntries(msgs.map((m) => MapEntry((m['id'] ?? '').toString(), m)));
                      if (msgs.isNotEmpty) {
                        final newestId = (msgs.last['id'] ?? '').toString();
                        final newestSender = (msgs.last['senderUid'] ?? '').toString();
                        final hasNewMsg = !_initialScrolled || msgs.length != _lastCount || (newestId.isNotEmpty && newestId != _lastMsgId);
                        if (hasNewMsg) {
                          final isFirstLoad = !_initialScrolled;
                          final shouldForce = isFirstLoad || newestSender == myUid;
                          final shouldAnimate = !isFirstLoad && newestSender != myUid;
                          _lastCount = msgs.length;
                          _lastMsgId = newestId;
                          _initialScrolled = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _handleIncomingSound(msgs, myUid);
                            _markUnreadMessages(msgs, myUid);
                            _scrollToBottom(animated: shouldAnimate, force: shouldForce);
                          });
                        } else {
                          WidgetsBinding.instance.addPostFrameCallback((_) => _markUnreadMessages(msgs, myUid));
                        }
                      }
                      if (msgs.isEmpty) {
                        return ListView(
                          physics: const ClampingScrollPhysics(),
                          children: [SizedBox(height: MediaQuery.of(context).size.height * 0.55, child: const Center(child: Text('Mulai percakapan, kirim foto/video/file, atau buka menu Lainnya.')))],
                        );
                      }
                      return ListView.builder(
                        controller: _scrollCtrl,
                        reverse: true,
                        physics: const ClampingScrollPhysics(),
                        padding: const EdgeInsets.all(12),
                        itemCount: msgs.length,
                        itemBuilder: (context, index) {
                          final m = msgs[msgs.length - 1 - index];
                          final msgId = (m['id'] ?? '').toString();
                          final senderUid = (m['senderUid'] ?? '').toString();
                          final isMe = senderUid == myUid;
                          final text = (m['text'] ?? '').toString();
                          final isPing = m['isPing'] == true;
                          final kind = TauMediaViewerHelper.normalizeMediaType(m);
                          final audioBase64 = (m['audioBase64'] ?? '').toString();
                          final mediaBase64 = TauMediaViewerHelper.extractBase64(m);
                          final mediaUrl = TauMediaViewerHelper.extractMediaUrl(m);
                          final durationSec = (m['audioDurationSec'] ?? 0).toString();
                          final status = (m['status'] ?? 'D').toString();
                          final isChecked = _selectedMsgIds.contains(msgId);

                          Widget contentWidget;
                          if (kind == 'voice') {
                            contentWidget = InkWell(
                              onTap: () => _playVoice(msgId, audioBase64),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(_playingMsgId == msgId ? Icons.stop_circle : Icons.play_circle_fill, color: Colors.white),
                                  const SizedBox(width: 8),
                                  Text('Voice (${durationSec}s)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            );
                          } else if (kind == 'photo') {
                            final imgBytes = mediaBase64.isNotEmpty
                                ? TauMediaViewerHelper.decodeCachedBase64('chat_$msgId', mediaBase64)
                                : null;
                            contentWidget = GestureDetector(
                              onTap: () {
                                if (_isSelectionMode) {
                                  _toggleMsgSelection(msgId);
                                } else {
                                  TauMediaViewerHelper.openMediaViewer(context, message: m, cacheKey: 'chat_$msgId');
                                }
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: imgBytes != null
                                        ? Image.memory(imgBytes, width: 210, fit: BoxFit.cover, gaplessPlayback: true)
                                        : (mediaUrl.isNotEmpty
                                            ? Image.network(mediaUrl, width: 210, fit: BoxFit.cover, gaplessPlayback: true)
                                            : Container(
                                                width: 210,
                                                height: 130,
                                                color: Colors.black26,
                                                alignment: Alignment.center,
                                                child: const Icon(Icons.broken_image_rounded, color: Colors.white70),
                                              )),
                                  ),
                                  if (text.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(text, style: const TextStyle(color: Colors.white, fontSize: 12)),
                                  ],
                                ],
                              ),
                            );
                          } else if (kind == 'video') {
                            final thumbBytes = mediaBase64.isNotEmpty
                                ? TauMediaViewerHelper.decodeCachedBase64('chat_vid_$msgId', mediaBase64)
                                : null;
                            contentWidget = GestureDetector(
                              onTap: () {
                                if (_isSelectionMode) {
                                  _toggleMsgSelection(msgId);
                                } else {
                                  TauMediaViewerHelper.openMediaViewer(context, message: m, cacheKey: 'chat_vid_$msgId');
                                }
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: thumbBytes != null
                                            ? Image.memory(thumbBytes, width: 210, height: 135, fit: BoxFit.cover, gaplessPlayback: true)
                                            : Container(
                                                width: 210,
                                                height: 135,
                                                color: Colors.black45,
                                              ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.all(10),
                                        decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
                                      ),
                                    ],
                                  ),
                                  if (text.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(text, style: const TextStyle(color: Colors.white, fontSize: 12)),
                                  ],
                                ],
                              ),
                            );
                          } else {
                            contentWidget = Text(
                              text,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: isPing ? FontWeight.w900 : FontWeight.normal,
                                fontSize: isPing ? 16 : 14,
                              ),
                            );
                          }

                          return InkWell(
                            key: ValueKey('chat_msg_$msgId'),
                            onLongPress: () => _toggleMsgSelection(msgId),
                            onTap: () {
                              if (_isSelectionMode) {
                                _toggleMsgSelection(msgId);
                              } else if (_showMoreMenu) {
                                setState(() => _showMoreMenu = false);
                              }
                            },
                            child: Container(
                              color: isChecked ? const Color(0xFF0098DA).withOpacity(0.14) : Colors.transparent,
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
                                children: [
                                  if (_isSelectionMode && !isMe)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Icon(
                                        isChecked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        color: isChecked ? const Color(0xFF0098DA) : Colors.grey,
                                        size: 20,
                                      ),
                                    ),
                                  Flexible(
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                                      decoration: BoxDecoration(
                                        color: isPing ? const Color(0xFFF27624) : (isMe ? const Color(0xFF005C8A) : const Color(0xFF232A35)),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          contentWidget,
                                          if (isMe) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              status,
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: status == 'R' ? Colors.lightGreenAccent : Colors.white70,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (_isSelectionMode && isMe)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: Icon(
                                        isChecked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        color: isChecked ? const Color(0xFF0098DA) : Colors.grey,
                                        size: 20,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                if (_showScrollToBottom)
                  Positioned(
                    right: 14,
                    bottom: 14,
                    child: FloatingActionButton.small(
                      heroTag: 'chat_scroll_bottom',
                      backgroundColor: const Color(0xFF0098DA),
                      foregroundColor: Colors.white,
                      tooltip: 'Ke pesan terbaru',
                      onPressed: () => _scrollToBottom(animated: true, force: true),
                      child: const Icon(Icons.keyboard_arrow_down_rounded),
                    ),
                  ),
                if (_showMoreMenu) _buildMoreMenuPopup(isDark),
              ],
            ),
          ),
          if (_isRecording)
            Container(
              width: double.infinity,
              color: Colors.red.withOpacity(0.2),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Text('Merekam voice... ${_recordSec}s (tekan ikon mic lagi untuk kirim)', style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
            ),
          _buildPendingMediaBanner(isDark),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: inputBarBg,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: isDark ? const Color(0xFF12161C) : const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(24)),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgCtrl,
                            textInputAction: TextInputAction.send,
                            onTap: () {
                              if (_showEmoji || _showMoreMenu) setState(() { _showEmoji = false; _showMoreMenu = false; });
                            },
                            onSubmitted: (_) => _sendText(),
                            decoration: const InputDecoration(hintText: 'Tulis pesan...', border: InputBorder.none),
                          ),
                        ),
                        IconButton(icon: Icon(_isRecording ? Icons.stop_rounded : Icons.mic_rounded), color: _isRecording ? Colors.redAccent : const Color(0xFF0098DA), tooltip: 'Voice', onPressed: _toggleVoiceRecord),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: const Color(0xFF0098DA),
                  child: IconButton(
                    icon: _isSendingMedia
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                    onPressed: _isSendingMedia ? null : _sendText,
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: actionRowBg,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                _buildQuickActionTile(icon: Icons.emoji_emotions_rounded, label: 'Emoji', circleColor: const Color(0xFFEAB308), isActive: _showEmoji, onTap: () { FocusScope.of(context).unfocus(); setState(() { _showEmoji = !_showEmoji; _showMoreMenu = false; }); }),
                _buildQuickActionTile(icon: Icons.photo_rounded, label: 'Foto', circleColor: const Color(0xFFF27624), onTap: _sendPhoto),
                _buildQuickActionTile(icon: Icons.videocam_rounded, label: 'Video', circleColor: const Color(0xFF0098DA), onTap: _sendVideo),
                _buildQuickActionTile(icon: Icons.attach_file_rounded, label: 'File', circleColor: const Color(0xFF10B981), onTap: _sendFile),
                _buildQuickActionTile(icon: Icons.more_horiz_rounded, label: 'Lainnya', circleColor: isDark ? const Color(0xFF334155) : const Color(0xFF64748B), isActive: _showMoreMenu, onTap: () { FocusScope.of(context).unfocus(); setState(() { _showMoreMenu = !_showMoreMenu; _showEmoji = false; }); }),
              ],
            ),
          ),
          if (_showEmoji) EmojiPickerBar(isDark: isDark, onEmojiSelected: _insertEmoji),
        ],
      ),
    );
  }
}
