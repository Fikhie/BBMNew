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
  Stream<List>>? _messagesStream;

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

  void _handleIncomingSound(List> msgs, String myUid) {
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

  void _markUnreadMessages(List> msgs, String myUid) {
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
          : (mediaType == 'video' ? 'Video: $mediaName' : 'File:$mediaName');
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
    await _chatService.sendMessage(peerUid: widget.peerUid, text: 'Kontak: $_resolvedPeerName (PIN:$_resolvedPeerPin)', mediaType: 'contact');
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