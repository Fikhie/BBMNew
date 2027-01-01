import 'dart:async';
import 'dart:convert';
import 'dart:io';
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
import '../widgets/tau_bubble_avatar.dart';
import '../widgets/tau_media_viewer.dart';
import 'tau_call_screen.dart';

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

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  String? _playingMsgId;
  final Set<String> _notifiedMsgIds = {};
  final Set<String> _selectedGroupMsgIds = <String>{};
  final Set<String> _hiddenGroupMsgIds = <String>{};
  final Map<String, Map<String, dynamic>> _deletedGroupMsgs = <String, Map<String, dynamic>>{};
  final Map<String, Map<String, dynamic>> _editedGroupMsgs = <String, Map<String, dynamic>>{};
  final Map<String, Map<String, dynamic>> _latestGroupMsgMap = <String, Map<String, dynamic>>{};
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
  StreamSubscription<Map<String, dynamic>?>? _groupMetaSub;
  Stream<List<Map<String, dynamic>>>? _groupMessagesStream;

  @override
  void initState() {
    super.initState();
    _groupName = widget.groupName;
    _groupDesc = (widget.groupDescription ?? '').trim();
    _groupMessagesStream = _chatService.streamGroupMessages(widget.groupId);
    _scrollCtrl.addListener(_onScrollChanged);
    _groupMetaSub = _chatService.streamGroupById(widget.groupId).listen((data) {
      if (!mounted || data == null) return;
      final n = (data['name'] ?? '').toString().trim();
      final desc = (data['description'] ?? '').toString().trim();
      final photo = (data['photoBase64'] ?? '').toString().trim();
      final owner = (data['ownerUid'] ?? '').toString().trim();
      final members = data['members'] is Map ? Map<String, dynamic>.from(data['members'] as Map) : <String, dynamic>{};
      final admins = data['admins'] is Map ? Map<String, dynamic>.from(data['admins'] as Map) : <String, dynamic>{};
      final changed = (n.isNotEmpty && n != _groupName) ||
          desc != _groupDesc ||
          photo != _groupPhotoBase64 ||
          owner != _groupOwnerUid ||
          members.toString() != _groupMembers.toString() ||
          admins.toString() != _groupAdmins.toString();
      if (!changed) return;
      setState(() {
        if (n.isNotEmpty) _groupName = n;
        _groupDesc = desc;
        _groupPhotoBase64 = photo;
        _groupOwnerUid = owner;
        _groupMembers = members;
        _groupAdmins = admins;
      });
    });
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients) return;
    final shouldShow = _scrollCtrl.position.pixels > 240;
    if (shouldShow != _showScrollToBottom && mounted) setState(() => _showScrollToBottom = shouldShow);
  }

  bool _isNearBottom() => !_scrollCtrl.hasClients || _scrollCtrl.position.pixels <= 240;

  void _scrollToBottom({bool animated = true, bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      if (!force && _initialScrolled && !_isNearBottom()) return;
      if (!animated) {
        _scrollCtrl.jumpTo(0.0);
      } else {
        _scrollCtrl.animateTo(0.0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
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
    setState(() => _showMoreMenu = false);
    try {
      await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: text);
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      _msgCtrl.text = text;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Pesan grup gagal terkirim: $e'), backgroundColor: Colors.redAccent));
    }
  }

  Future<String> _compressToHddSilently(String srcPath, {required bool isVideo}) async {
    try {
      final dir = await getTemporaryDirectory();
      final ext = isVideo ? 'mp4' : 'jpg';
      final dest = '${dir.path}/tau_grp_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final f = File(srcPath);
      if (await f.exists()) {
        await f.copy(dest);
        return dest;
      }
    } catch (_) {}
    return srcPath;
  }

  Future<void> _sendPhoto() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 72);
      if (picked == null) return;
      final hddPath = await _compressToHddSilently(picked.path, isVideo: false);
      final bytes = await File(hddPath).readAsBytes();
      await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: 'Foto', mediaType: 'photo', mediaBase64: base64Encode(bytes), mediaName: picked.name);
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal mengirim foto: $e')));
    }
  }

  Future<void> _sendVideo() async {
    setState(() => _showMoreMenu = false);
    try {
      final picked = await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 30));
      if (picked == null) return;
      final hddPath = await _compressToHddSilently(picked.path, isVideo: true);
      final bytes = await File(hddPath).readAsBytes();
      if (bytes.lengthInBytes > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ukuran video terlalu besar (maks. ~2.5 MB).')));
        return;
      }
      await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: 'Video: ${picked.name}', mediaType: 'video', mediaBase64: base64Encode(bytes), mediaName: picked.name);
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal mengirim video: $e')));
    }
  }

  Future<void> _sendFile() async {
    setState(() => _showMoreMenu = false);
    try {
      final result = await FilePicker.platform.pickFiles(withData: true);
      if (result == null || result.files.isEmpty) return;
      final pf = result.files.first;
      List<int>? rawBytes = pf.bytes;
      if (rawBytes == null && pf.path != null) rawBytes = await File(pf.path!).readAsBytes();
      if (rawBytes == null || rawBytes.isEmpty) return;
      if (rawBytes.length > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2.5 MB).')));
        return;
      }
      await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: 'File: ${pf.name}', mediaType: 'file', mediaBase64: base64Encode(rawBytes), mediaName: pf.name);
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal mengirim file: $e')));
    }
  }

  bool get _isGroupSelectionMode => _selectedGroupMsgIds.isNotEmpty;

  void _toggleGroupSelect(String msgId) {
    if (msgId.trim().isEmpty) return;
    setState(() {
      if (!_selectedGroupMsgIds.remove(msgId)) {
        _selectedGroupMsgIds.add(msgId);
      }
    });
  }

  bool _canEditSingleGroupMessage() {
    if (_selectedGroupMsgIds.length != 1) return false;
    final id = _selectedGroupMsgIds.first;
    final m = _latestGroupMsgMap[id];
    if (m == null) return false;
    if ((m['senderUid'] ?? '').toString() != _chatService.currentUid) return false;
    if (_deletedGroupMsgs.containsKey(id)) return false;
    final rawTs = m['timestampMs'] ?? m['timestamp'] ?? m['createdAt'];
    int ts = 0;
    if (rawTs is int) ts = rawTs > 9999999999 ? rawTs : rawTs * 1000;
    if (rawTs is String) ts = int.tryParse(rawTs) ?? 0;
    if (ts <= 0) return true;
    return DateTime.now().millisecondsSinceEpoch - ts < 60 * 1000;
  }

  Future<void> _editSelectedGroupMessage() async {
    if (!_canEditSingleGroupMessage()) return;
    final id = _selectedGroupMsgIds.first;
    final current = (_editedGroupMsgs[id]?['text'] ?? _latestGroupMsgMap[id]?['text'] ?? '').toString();
    final ctrl = TextEditingController(text: current);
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
    setState(() {
      _editedGroupMsgs[id] = {'text': nextText, 'isEdited': true};
      _selectedGroupMsgIds.clear();
    });
  }

  Future<void> _deleteSelectedGroupMessages() async {
    final myUid = _chatService.currentUid;
    setState(() {
      for (final id in _selectedGroupMsgIds) {
        final m = _latestGroupMsgMap[id];
        final isMe = m != null && (m['senderUid'] ?? '').toString() == myUid;
        if (isMe) {
          _deletedGroupMsgs[id] = {'isDeletedForEveryone': true};
        } else {
          _hiddenGroupMsgIds.add(id);
        }
      }
      _selectedGroupMsgIds.clear();
    });
  }

  Future<void> _sendPing() async {
    setState(() => _showMoreMenu = false);
    if (await Vibration.hasVibrator() ?? false) Vibration.vibrate(duration: 350);
    await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: 'PING!!!', isPing: true);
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
        await _chatService.sendGroupMessage(groupId: widget.groupId, senderName: widget.myName, text: 'Pesan suara (${duration}s)', audioBase64: base64Encode(bytes), audioDurationSec: duration);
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
    final filePath = '${dir.path}/group_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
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
      final tempFile = File('${dir.path}/group_play_$msgId.m4a');
      await tempFile.writeAsBytes(bytes, flush: true);
      setState(() => _playingMsgId = msgId);
      await _player.play(DeviceFileSource(tempFile.path));
      _player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playingMsgId = null);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _playingMsgId = null);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gagal memutar pesan suara.')));
    }
  }

  void _showMemberProfileWithoutUid(String name, String pin, String statusText) {
    final isDark = appThemeService.isDarkMode;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1A2028) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  TauBubbleAvatar(name: name, photoBase64: '', size: 54),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                        if (pin.isNotEmpty)
                          Text('PIN: $pin', style: const TextStyle(fontSize: 12, color: Color(0xFF0098DA))),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Status: $statusText', style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMoreMenuPopup(bool isDark) {
    final menuBg = isDark ? const Color(0xFF1C2430) : Colors.white;
    final textCol = isDark ? Colors.white : const Color(0xFF12161C);
    return Align(
      alignment: Alignment.bottomLeft,
      child: Container(
        margin: const EdgeInsets.only(left: 12, bottom: 8),
        width: 190,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(color: menuBg, borderRadius: BorderRadius.circular(14), border: Border.all(color: isDark ? Colors.white12 : Colors.black12), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 4))]),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(Icons.photo_rounded, color: textCol, size: 20), title: Text('Foto', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)), onTap: _sendPhoto),
            ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(Icons.videocam_rounded, color: textCol, size: 20), title: Text('Video', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)), onTap: _sendVideo),
            ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(Icons.attach_file_rounded, color: textCol, size: 20), title: Text('File', style: TextStyle(color: textCol, fontWeight: FontWeight.w600)), onTap: _sendFile),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScrollChanged);
    _groupMetaSub?.cancel();
    _recordTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
    _msgCtrl.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final myUid = _chatService.currentUid;
    final isDark = appThemeService.isDarkMode;
    final inputBarBg = isDark ? const Color(0xFF1A2028) : Colors.white;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: _isGroupSelectionMode
            ? Text('${_selectedGroupMsgIds.length} pesan dipilih')
            : Row(
                children: [
                  TauBubbleAvatar(name: _groupName, photoBase64: _groupPhotoBase64, size: 36, fallbackIcon: const Icon(Icons.groups_rounded, color: Colors.white, size: 18)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_groupName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                        Text(_groupDesc.isNotEmpty ? _groupDesc : 'Grup tau', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white70)),
                      ],
                    ),
                  ),
                ],
              ),
        leading: _isGroupSelectionMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _selectedGroupMsgIds.clear()),
              )
            : null,
        actions: _isGroupSelectionMode
            ? [
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (val) async {
                    if (val == 'delete') {
                      await _deleteSelectedGroupMessages();
                    } else if (val == 'copy') {
                      final texts = _selectedGroupMsgIds
                          .map((id) => (_editedGroupMsgs[id]?['text'] ?? _latestGroupMsgMap[id]?['text'] ?? '').toString())
                          .where((t) => t.isNotEmpty)
                          .join('\n');
                      Clipboard.setData(ClipboardData(text: texts));
                      setState(() => _selectedGroupMsgIds.clear());
                    } else if (val == 'edit') {
                      await _editSelectedGroupMessage();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'delete', child: Text('Hapus pesan')),
                    const PopupMenuItem(value: 'copy', child: Text('Salin pesan')),
                    if (_canEditSingleGroupMessage()) const PopupMenuItem(value: 'edit', child: Text('Edit pesan')),
                  ],
                ),
              ]
            : [
                IconButton(
                  icon: const Icon(Icons.call_rounded, color: Colors.tealAccent),
                  tooltip: 'Telepon Grup',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TauCallScreen(
                        myUid: _chatService.currentUid,
                        myName: widget.myName ?? 'Saya',
                        targetTitle: _groupName,
                        groupId: widget.groupId,
                        isVideo: false,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.videocam_rounded, color: Colors.lightBlueAccent),
                  tooltip: 'VC Grup',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TauCallScreen(
                        myUid: _chatService.currentUid,
                        myName: widget.myName ?? 'Saya',
                        targetTitle: _groupName,
                        groupId: widget.groupId,
                        isVideo: true,
                      ),
                    ),
                  ),
                ),
                IconButton(icon: Icon(_isSearching ? Icons.close_rounded : Icons.search_rounded), tooltip: _isSearching ? 'Tutup Pencarian' : 'Cari Pesan', onPressed: () { setState(() { _isSearching = !_isSearching; if (!_isSearching) { _searchQuery = ''; _searchCtrl.clear(); } }); }),
                IconButton(icon: const Icon(Icons.vibration_rounded, color: Color(0xFFF27624)), tooltip: 'PING!!! Grup', onPressed: _sendPing),
              ],
      ),
      body: Column(
        children: [
          if (_isSearching)
            Container(
              color: inputBarBg,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Cari pesan atau nama pengirim...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty ? IconButton(icon: const Icon(Icons.clear_rounded, size: 18), onPressed: () { _searchCtrl.clear(); setState(() => _searchQuery = ''); }) : null,
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                ),
                onChanged: (val) => setState(() => _searchQuery = val.trim().toLowerCase()),
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _groupMessagesStream,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return ListView(physics: const ClampingScrollPhysics(), children: [SizedBox(height: MediaQuery.of(context).size.height * 0.55, child: Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('Gagal memuat pesan grup: ${snapshot.error}', textAlign: TextAlign.center))))]);
                      }
                      final rawMsgs = snapshot.data ?? const <Map<String, dynamic>>[];
                      if (rawMsgs.isNotEmpty) {
                        final newestId = (rawMsgs.last['id'] ?? '').toString();
                        final newestSender = (rawMsgs.last['senderUid'] ?? '').toString();
                        final hasNewMsg = !_initialScrolled || rawMsgs.length != _lastCount || (newestId.isNotEmpty && newestId != _lastMsgId);
                        if (hasNewMsg) {
                          final shouldForce = !_initialScrolled || newestSender == myUid;
                          final shouldAnimate = _initialScrolled;
                          _lastCount = rawMsgs.length;
                          _lastMsgId = newestId;
                          _initialScrolled = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _handleIncomingSound(rawMsgs, myUid);
                            if (_searchQuery.isEmpty) _scrollToBottom(animated: shouldAnimate, force: shouldForce);
                          });
                        }
                      }
                      final msgs = _searchQuery.isEmpty ? rawMsgs : rawMsgs.where((m) => (m['text'] ?? '').toString().toLowerCase().contains(_searchQuery) || (m['senderName'] ?? '').toString().toLowerCase().contains(_searchQuery)).toList();
                      if (msgs.isEmpty) {
                        return ListView(physics: const ClampingScrollPhysics(), children: [SizedBox(height: MediaQuery.of(context).size.height * 0.55, child: const Center(child: Text('Belum ada pesan di grup ini. Mulai obrolan pertama.')))]);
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
                          final senderName = (m['senderName'] ?? 'Anggota').toString();
                          final isMe = senderUid == myUid;
                          final text = (m['text'] ?? '').toString();
                          final isPing = m['isPing'] == true;
                          final kind = TauMediaViewerHelper.normalizeMediaType(m);
                          final audioBase64 = (m['audioBase64'] ?? '').toString();
                          final mediaBase64 = TauMediaViewerHelper.extractBase64(m);
                          final mediaUrl = TauMediaViewerHelper.extractMediaUrl(m);
                          final durationSec = (m['audioDurationSec'] ?? 0).toString();
                          final isPending = m['pendingSync'] == true;

                          Widget contentWidget;
                          if (kind == 'voice') {
                            contentWidget = InkWell(onTap: () => _playVoice(msgId, audioBase64), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(_playingMsgId == msgId ? Icons.stop_circle : Icons.play_circle_fill, color: Colors.white), const SizedBox(width: 8), Text('Voice (${durationSec}s)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))]));
                          } else if (kind == 'photo') {
                            final imgBytes = mediaBase64.isNotEmpty
                                ? TauMediaViewerHelper.decodeCachedBase64('grp_${widget.groupId}_$msgId', mediaBase64)
                                : null;
                            contentWidget = GestureDetector(
                              onTap: () {
                                if (_isGroupSelectionMode) {
                                  _toggleGroupSelect(msgId);
                                } else {
                                  TauMediaViewerHelper.openMediaViewer(context, message: m, cacheKey: 'grp_${widget.groupId}_$msgId');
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
                                ? TauMediaViewerHelper.decodeCachedBase64('grp_vid_${widget.groupId}_$msgId', mediaBase64)
                                : null;
                            contentWidget = GestureDetector(
                              onTap: () {
                                if (_isGroupSelectionMode) {
                                  _toggleGroupSelect(msgId);
                                } else {
                                  TauMediaViewerHelper.openMediaViewer(context, message: m, cacheKey: 'grp_vid_${widget.groupId}_$msgId');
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
                            contentWidget = Text(text, style: TextStyle(color: Colors.white, fontWeight: isPing ? FontWeight.w900 : FontWeight.normal, fontSize: isPing ? 16 : 14));
                          }

                          if (_hiddenGroupMsgIds.contains(msgId)) return const SizedBox.shrink();
                          _latestGroupMsgMap[msgId] = m;
                          final isDeleted = _deletedGroupMsgs.containsKey(msgId) || m['isDeletedForEveryone'] == true;
                          final isEdited = _editedGroupMsgs.containsKey(msgId) || m['isEdited'] == true;
                          final effectiveText = isDeleted
                              ? 'pesan ini di hapus'
                              : (_editedGroupMsgs[msgId]?['text']?.toString() ?? text);
                          final isSelected = _selectedGroupMsgIds.contains(msgId);
                          final isRead = m['isRead'] == true || (m['status'] ?? '').toString().toUpperCase() == 'R';
                          final statusLabel = isRead ? 'R' : 'D';

                          final displayWidget = isDeleted
                              ? Text(effectiveText, style: const TextStyle(color: Colors.white60, fontStyle: FontStyle.italic))
                              : contentWidget;

                          return InkWell(
                            key: ValueKey('grp_msg_$msgId'),
                            onLongPress: isDeleted ? null : () => _toggleGroupSelect(msgId),
                            onTap: () {
                              if (_showMoreMenu) {
                                setState(() => _showMoreMenu = false);
                                return;
                              }
                              if (_isGroupSelectionMode && !isDeleted) {
                                _toggleGroupSelect(msgId);
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
                                children: [
                                  if (_isGroupSelectionMode && !isMe)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Icon(
                                        isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        color: isSelected ? const Color(0xFF0098DA) : Colors.grey,
                                        size: 20,
                                      ),
                                    ),
                                  Flexible(
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? Colors.teal
                                            : (isPing ? const Color(0xFFF27624) : (isMe ? const Color(0xFF005C8A) : const Color(0xFF232A35))),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                        children: [
                                          if (!isMe)
                                            Padding(
                                              padding: const EdgeInsets.only(bottom: 3),
                                              child: GestureDetector(
                                                onTap: () => _showMemberProfileWithoutUid(
                                                  senderName,
                                                  (m['senderPin'] ?? '').toString(),
                                                  'Anggota grup',
                                                ),
                                                child: Text(senderName, style: const TextStyle(color: Colors.lightBlueAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                                              ),
                                            ),
                                          displayWidget,
                                          if (!isDeleted) ...[
                                            const SizedBox(height: 4),
                                            Builder(
                                              builder: (_) {
                                                final rawTs = m['timestampMs'] ?? m['timestamp'] ?? m['createdAt'];
                                                int ts = 0;
                                                if (rawTs is int) ts = rawTs > 9999999999 ? rawTs : rawTs * 1000;
                                                if (rawTs is String) ts = int.tryParse(rawTs) ?? 0;
                                                final dt = ts > 0 ? DateTime.fromMillisecondsSinceEpoch(ts).toLocal() : DateTime.now();
                                                final clock = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
                                                return Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    if (isEdited)
                                                      const Padding(
                                                        padding: EdgeInsets.only(right: 6),
                                                        child: Text('di edit', style: TextStyle(fontSize: 10, fontStyle: FontStyle.italic, color: Colors.white70)),
                                                      ),
                                                    Text(clock, style: const TextStyle(fontSize: 10, color: Colors.white60)),
                                                    if (isMe) ...[
                                                      const SizedBox(width: 5),
                                                      Text(
                                                        isPending ? 'D' : statusLabel,
                                                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isRead ? Colors.tealAccent : Colors.amberAccent),
                                                      ),
                                                    ],
                                                  ],
                                                );
                                              },
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (_isGroupSelectionMode && isMe)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: Icon(
                                        isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        color: isSelected ? const Color(0xFF0098DA) : Colors.grey,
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
                      heroTag: 'group_scroll_bottom',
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
              child: Text('Merekam voice grup... ${_recordSec}s (tekan ikon mic lagi untuk kirim)', style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
            ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: inputBarBg,
              child: Row(
                children: [
                  IconButton(icon: const Icon(Icons.attach_file_rounded), color: const Color(0xFF0098DA), tooltip: 'Lampiran', onPressed: () { FocusScope.of(context).unfocus(); setState(() => _showMoreMenu = !_showMoreMenu); }),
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
                              onTap: () { if (_showMoreMenu) setState(() => _showMoreMenu = false); },
                              onSubmitted: (_) => _sendText(),
                              decoration: const InputDecoration(hintText: 'Tulis pesan grup...', border: InputBorder.none),
                            ),
                          ),
                          IconButton(icon: Icon(_isRecording ? Icons.stop_rounded : Icons.mic_rounded), color: _isRecording ? Colors.redAccent : const Color(0xFF0098DA), tooltip: 'Voice', onPressed: _toggleVoiceRecord),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(backgroundColor: const Color(0xFF0098DA), child: IconButton(icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20), onPressed: _sendText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
