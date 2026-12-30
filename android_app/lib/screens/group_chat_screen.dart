import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:vibration/vibration.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';

class GroupChatScreen extends StatefulWidget {
  final String groupId;
  final String groupName;
  final String? groupDescription;
  final String? myName;

  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    this.groupDescription,
    this.myName,
  });

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  int _lastCount = 0;
  String _lastMsgId = '';
  bool _initialScrolled = false;

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  String? _playingMsgId;
  final Set<String> _notifiedMsgIds = {};
  bool _initializedStream = false;

  bool _showMoreMenu = false;
  bool _isSearching = false;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  late String _groupName;
  String _groupDesc = '';
  String _groupPhotoBase64 = '';
  Map<String, dynamic> _groupMembers = {};
  Map<String, dynamic> _groupAdmins = {};
  String _groupOwnerUid = '';
  StreamSubscription?>? _groupMetaSub;

  @override
  void initState() {
    super.initState();
    _groupName = widget.groupName;
    _groupDesc = (widget.groupDescription ?? '').trim();
    _groupMetaSub = _chatService.streamGroupById(widget.groupId).listen((data) {
      if (!mounted || data == null) return;
      setState(() {
        final n = (data['name'] ?? '').toString().trim();
        if (n.isNotEmpty) _groupName = n;
        _groupDesc = (data['description'] ?? '').toString().trim();
        _groupPhotoBase64 = (data['photoBase64'] ?? '').toString().trim();
        _groupOwnerUid = (data['ownerUid'] ?? '').toString().trim();
        if (data['members'] is Map) {
          _groupMembers = Map<String, dynamic>.from(data['members'] as Map);
        } else {
          _groupMembers = {};
        }
        if (data['admins'] is Map) {
          _groupAdmins = Map<String, dynamic>.from(data['admins'] as Map);
        } else {
          _groupAdmins = {};
        }
      });
    });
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

  bool _isNearBottom() {
    if (!_scrollCtrl.hasClients) return true;
    return _scrollCtrl.position.pixels <= 240;
  }

  void _scrollToBottom({bool animated = true, bool force = false}) {
    void jumpOrAnimate() {
      if (!_scrollCtrl.hasClients) return;
      if (!animated) {
        _scrollCtrl.jumpTo(0.0);
      } else {
        _scrollCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (force || !_initialScrolled || _isNearBottom()) {
        jumpOrAnimate();
        Future.delayed(const Duration(milliseconds: 60), () {
          if (mounted) jumpOrAnimate();
        });
      }
    });
  }

  void _handleIncomingSound(List> msgs, String myUid) {
    final currentIds = msgs
        .map((m) => (m['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet();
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
      final uniqueKey = 'group:${widget.groupId}:$msgId';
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

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();
    setState(() {
      _showMoreMenu = false;
    });
    try {
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: text,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      _msgCtrl.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Pesan grup gagal terkirim: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _sendPhoto() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 72,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'Foto',
        mediaType: 'photo',
        mediaBase64: base64Encode(bytes),
        mediaName: picked.name,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim foto: $e')),
      );
    }
  }

  Future<void> _sendVideo() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 30),
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      if (bytes.lengthInBytes > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran video terlalu besar (maks. ~2.5 MB).')),
        );
        return;
      }
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'Video: ${picked.name}',
        mediaType: 'video',
        mediaBase64: base64Encode(bytes),
        mediaName: picked.name,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim video: $e')),
      );
    }
  }

  Future<void> _sendFile() async {
    setState(() => _showMoreMenu = false);
    try {
      final result = await FilePicker.platform.pickFiles(withData: true);
      if (result == null || result.files.isEmpty) return;
      final pf = result.files.first;
      List<int>? rawBytes = pf.bytes;
      if (rawBytes == null && pf.path != null) {
        rawBytes = await File(pf.path!).readAsBytes();
      }
      if (rawBytes == null || rawBytes.isEmpty) return;
      if (rawBytes.length > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2.5 MB).')),
        );
        return;
      }
      await _chatService.sendGroupMessage(
        groupId: widget.groupId,
        senderName: widget.myName,
        text: 'File: ${pf.name}',
        mediaType: 'file',
        mediaBase64: base64Encode(rawBytes),
        mediaName: pf.name,
      );
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim file: $e')),
      );
    }
  }

  Future<void> _sendPing() async {
    setState(() => _showMoreMenu = false);
    if (await Vibration.hasVibrator() ?? false) {
      Vibration.vibrate(duration: 350);
    }
    await _chatService.sendGroupMessage(
      groupId: widget.groupId,
      senderName: widget.myName,
      text: 'PING!!!',
      isPing: true,
    );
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
        await _chatService.sendGroupMessage(