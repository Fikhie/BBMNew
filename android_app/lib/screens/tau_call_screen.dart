import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/call_signaling_service.dart';
import '../widgets/tau_bubble_avatar.dart';

class TauCallScreen extends StatefulWidget {
  final String myUid;
  final String myName;
  final String targetTitle;
  final String targetPhotoBase64;
  final bool isVideo;
  final String? peerUid;
  final String? groupId;
  final bool incoming;

  const TauCallScreen({
    super.key,
    required this.myUid,
    required this.myName,
    required this.targetTitle,
    this.targetPhotoBase64 = '',
    required this.isVideo,
    this.peerUid,
    this.groupId,
    this.incoming = false,
  });

  @override
  State<TauCallScreen> createState() => _TauCallScreenState();
}

class _TauCallScreenState extends State<TauCallScreen> {
  final CallSignalingService _signaling = CallSignalingService.instance;

  StreamSubscription<Map<String, dynamic>?>? _directSub;
  Timer? _durationTimer;

  bool _muted = false;
  bool _speakerOn = true;
  bool _cameraEnabled = true;
  bool _frontCamera = true;
  bool _connected = false;
  int _seconds = 0;
  String _statusText = 'Memanggil...';

  bool get _isGroup => widget.groupId != null && widget.groupId!.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _cameraEnabled = widget.isVideo;
    _initCall();
  }

  Future<void> _initCall() async {
    final perms = <Permission>[Permission.microphone];
    if (widget.isVideo) perms.add(Permission.camera);
    final statuses = await perms.request();
    final micOk = statuses[Permission.microphone]?.isGranted ?? false;
    if (!micOk && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Izin mikrofon diperlukan untuk panggilan.')),
      );
    }

    if (_isGroup) {
      await _signaling.joinGroupCall(
        groupId: widget.groupId!,
        uid: widget.myUid,
        name: widget.myName,
        isVideo: widget.isVideo,
      );
      _onConnected();
      return;
    }

    final peerUid = widget.peerUid ?? '';
    if (peerUid.isEmpty) {
      _onConnected();
      return;
    }

    if (!widget.incoming) {
      await _signaling.startDirectCall(
        callerUid: widget.myUid,
        callerName: widget.myName,
        calleeUid: peerUid,
        calleeName: widget.targetTitle,
        isVideo: widget.isVideo,
      );
    } else {
      if (mounted) setState(() => _statusText = 'Panggilan masuk...');
    }

    _directSub = _signaling.watchDirectCall(widget.myUid, peerUid).listen((data) async {
      if (!mounted || data == null) return;
      final status = (data['status'] ?? '').toString();
      if (status == 'ended' || status == 'declined' || status == 'rejected') {
        await _hangup(remoteEnded: true);
      } else if (status == 'connected' && !_connected) {
        _onConnected();
      }
    });
  }

  void _onConnected() {
    if (_connected) return;
    if (mounted) {
      setState(() {
        _connected = true;
        _statusText = 'Terhubung';
      });
    }
    _durationTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
  }

  Future<void> _acceptIncoming() async {
    final peerUid = widget.peerUid ?? '';
    if (peerUid.isEmpty) return;
    await _signaling.acceptDirectCall(widget.myUid, peerUid);
    _onConnected();
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    if (mounted) setState(() => _muted = next);
    if (_isGroup) {
      await _signaling.setGroupParticipantState(
        groupId: widget.groupId!,
        uid: widget.myUid,
        muted: next,
      );
    }
  }

  Future<void> _toggleCamera() async {
    final next = !_cameraEnabled;
    if (mounted) setState(() => _cameraEnabled = next);
    if (_isGroup) {
      await _signaling.setGroupParticipantState(
        groupId: widget.groupId!,
        uid: widget.myUid,
        isVideo: next,
      );
    }
  }

  void _switchCamera() {
    if (!mounted) return;
    setState(() => _frontCamera = !_frontCamera);
  }

  void _toggleSpeaker() {
    if (!mounted) return;
    setState(() => _speakerOn = !_speakerOn);
  }

  Future<void> _hangup({bool remoteEnded = false}) async {
    _durationTimer?.cancel();
    _durationTimer = null;
    await _directSub?.cancel();

    if (_isGroup) {
      await _signaling.leaveGroupCall(groupId: widget.groupId!, uid: widget.myUid);
    } else if (!remoteEnded && widget.peerUid != null && widget.peerUid!.isNotEmpty) {
      await _signaling.endDirectCall(
        widget.myUid,
        widget.peerUid!,
        status: (widget.incoming && !_connected) ? 'declined' : 'ended',
      );
    }

    if (mounted) Navigator.of(context).maybePop();
  }

  String _formatDuration(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _durationTimer?.cancel();
    _directSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showIncomingButtons = widget.incoming && !_connected && !_isGroup;

    return Scaffold(
      backgroundColor: const Color(0xFF0C1219),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(widget.isVideo ? 'Video Call' : 'Panggilan Suara'),
        centerTitle: true,
        actions: [
          if (widget.isVideo)
            IconButton(
              icon: const Icon(Icons.cameraswitch_rounded),
              tooltip: 'Ganti Kamera',
              onPressed: _switchCamera,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 10),
            Text(
              widget.targetTitle,
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              _connected ? _formatDuration(_seconds) : _statusText,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Expanded(child: _buildStage()),
            if (showIncomingButtons)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _ActionCircle(
                      icon: Icons.call_end_rounded,
                      label: 'Tolak',
                      color: Colors.redAccent,
                      onTap: () => _hangup(),
                    ),
                    _ActionCircle(
                      icon: Icons.call_rounded,
                      label: 'Terima',
                      color: Colors.green,
                      onTap: _acceptIncoming,
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _ActionCircle(
                      icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                      label: _muted ? 'Unmute' : 'Mute',
                      color: _muted ? Colors.orange : const Color(0xFF233040),
                      onTap: _toggleMute,
                    ),
                    if (widget.isVideo)
                      _ActionCircle(
                        icon: _cameraEnabled ? Icons.videocam_rounded : Icons.videocam_off_rounded,
                        label: _cameraEnabled ? 'Kamera' : 'Off',
                        color: !_cameraEnabled ? Colors.orange : const Color(0xFF233040),
                        onTap: _toggleCamera,
                      ),
                    _ActionCircle(
                      icon: _speakerOn ? Icons.volume_up_rounded : Icons.hearing_rounded,
                      label: _speakerOn ? 'Speaker' : 'Earpiece',
                      color: _speakerOn ? const Color(0xFF0098DA) : const Color(0xFF233040),
                      onTap: _toggleSpeaker,
                    ),
                    _ActionCircle(
                      icon: Icons.call_end_rounded,
                      label: 'Tutup',
                      color: Colors.redAccent,
                      onTap: () => _hangup(),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStage() {
    if (_isGroup) {
      return _buildGroupParticipantsGrid();
    }

    if (widget.isVideo) {
      return Stack(
        children: [
          Positioned.fill(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF141E2B),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TauBubbleAvatar(
                    name: widget.targetTitle,
                    photoBase64: widget.targetPhotoBase64,
                    size: 112,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _cameraEnabled ? 'Kamera ${_frontCamera ? 'Depan' : 'Belakang'} Aktif' : 'Kamera Mati',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Center(
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: _connected ? Colors.tealAccent : const Color(0xFF0098DA),
            width: 3,
          ),
        ),
        child: TauBubbleAvatar(
          name: widget.targetTitle,
          photoBase64: widget.targetPhotoBase64,
          size: 132,
        ),
      ),
    );
  }

  Widget _buildGroupParticipantsGrid() {
    return StreamBuilder<Map<String, dynamic>>(
      stream: _signaling.watchGroupParticipants(widget.groupId!),
      builder: (context, snap) {
        final map = snap.data ?? const <String, dynamic>{};
        final items = map.values.toList();
        if (items.isEmpty) {
          return const Center(child: Text('Menunggu peserta...', style: TextStyle(color: Colors.white70)));
        }
        return GridView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.0,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final p = items[i] is Map ? Map<String, dynamic>.from(items[i] as Map) : <String, dynamic>{};
            final pName = (p['name'] ?? 'Peserta').toString();
            final pMuted = p['muted'] == true;
            return Container(
              decoration: BoxDecoration(
                color: const Color(0xFF172230),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TauBubbleAvatar(name: pName, photoBase64: '', size: 64),
                  const SizedBox(height: 8),
                  Text(pName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (pMuted) const Icon(Icons.mic_off_rounded, color: Colors.orangeAccent, size: 16),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ActionCircle extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ActionCircle({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(32),
          child: Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ],
    );
  }
}
