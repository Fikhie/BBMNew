import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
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

  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;

  StreamSubscription<Map<String, dynamic>?>? _directSub;
  StreamSubscription<Map<String, dynamic>>? _iceSub;
  Timer? _durationTimer;

  bool _renderersReady = false;
  bool _muted = false;
  bool _speakerOn = true;
  bool _cameraEnabled = true;
  bool _connected = false;
  bool _offerCreated = false;
  bool _answerCreated = false;
  bool _remoteDescSet = false;
  int _seconds = 0;
  String _statusText = 'Memanggil...';

  final List<RTCIceCandidate> _pendingRemoteCandidates = [];
  final Set<String> _processedCandidateIds = {};

  bool get _isGroup => widget.groupId != null && widget.groupId!.trim().isNotEmpty;

  static const Map<String, dynamic> _rtcConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
  };

  @override
  void initState() {
    super.initState();
    _cameraEnabled = widget.isVideo;
    _initCall();
  }

  Future<void> _initCall() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
    if (mounted) setState(() => _renderersReady = true);

    final perms = <Permission>[Permission.microphone];
    if (widget.isVideo) perms.add(Permission.camera);
    final statuses = await perms.request();
    final micOk = statuses[Permission.microphone]?.isGranted ?? false;
    if (!micOk) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Izin mikrofon diperlukan untuk panggilan realtime.')),
        );
      }
      return;
    }

    await _initLocalMedia();
    await Helper.setSpeakerphoneOn(_speakerOn);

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

    await _setupPeerConnection(peerUid);

    if (!widget.incoming) {
      await _signaling.startDirectCall(
        callerUid: widget.myUid,
        callerName: widget.myName,
        calleeUid: peerUid,
        calleeName: widget.targetTitle,
        isVideo: widget.isVideo,
      );
      await _createAndSendOffer(peerUid);
    } else {
      setState(() => _statusText = 'Panggilan masuk...');
    }

    _iceSub = _signaling
        .watchDirectIceCandidates(widget.myUid, peerUid, remoteUid: peerUid)
        .listen((data) async {
      final id = (data['id'] ?? '').toString();
      if (id.isNotEmpty && !_processedCandidateIds.add(id)) return;
      final candStr = (data['candidate'] ?? '').toString();
      if (candStr.isEmpty) return;
      final candidate = RTCIceCandidate(
        candStr,
        data['sdpMid']?.toString(),
        data['sdpMLineIndex'] is int
            ? data['sdpMLineIndex'] as int
            : int.tryParse('${data['sdpMLineIndex']}'),
      );
      if (_remoteDescSet && _peerConnection != null) {
        await _peerConnection!.addCandidate(candidate);
      } else {
        _pendingRemoteCandidates.add(candidate);
      }
    });

    _directSub = _signaling.watchDirectCall(widget.myUid, peerUid).listen((data) async {
      if (!mounted || data == null) return;
      final status = (data['status'] ?? '').toString();
      if (status == 'ended' || status == 'declined' || status == 'rejected') {
        await _hangup(remoteEnded: true);
        return;
      }

      if (!widget.incoming && !_answerCreated && data['answer'] is Map) {
        final ans = Map<String, dynamic>.from(data['answer'] as Map);
        final sdp = (ans['sdp'] ?? '').toString();
        final type = (ans['type'] ?? 'answer').toString();
        if (sdp.isNotEmpty && _peerConnection != null) {
          _answerCreated = true;
          await _peerConnection!.setRemoteDescription(RTCSessionDescription(sdp, type));
          _remoteDescSet = true;
          await _flushPendingCandidates();
          _onConnected();
        }
      }

      if (status == 'connected' && !_connected) {
        _onConnected();
      }
    });
  }

  Future<void> _initLocalMedia() async {
    final mediaConstraints = <String, dynamic>{
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': widget.isVideo
          ? {
              'facingMode': 'user',
              'width': {'ideal': 640},
              'height': {'ideal': 480},
              'frameRate': {'ideal': 24},
            }
          : false,
    };

    final stream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
    _localStream = stream;
    _localRenderer.srcObject = stream;
    if (mounted) setState(() {});
  }

  Future<void> _setupPeerConnection(String peerUid) async {
    final pc = await createPeerConnection(_rtcConfig);
    _peerConnection = pc;

    final local = _localStream;
    if (local != null) {
      for (final track in local.getTracks()) {
        await pc.addTrack(track, local);
      }
    }

    pc.onIceCandidate = (RTCIceCandidate cand) {
      if (cand.candidate == null) return;
      unawaited(
        _signaling.addDirectIceCandidate(
          widget.myUid,
          peerUid,
          senderUid: widget.myUid,
          candidate: {
            'candidate': cand.candidate,
            'sdpMid': cand.sdpMid,
            'sdpMLineIndex': cand.sdpMLineIndex,
          },
        ),
      );
    };

    pc.onTrack = (RTCTrackEvent event) {
      if (event.streams.isNotEmpty) {
        _remoteRenderer.srcObject = event.streams.first;
        _onConnected();
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _onConnected();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        if (mounted) setState(() => _statusText = 'Koneksi terputus');
      }
    };
  }

  Future<void> _createAndSendOffer(String peerUid) async {
    if (_offerCreated || _peerConnection == null) return;
    _offerCreated = true;
    final offer = await _peerConnection!.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': widget.isVideo,
    });
    await _peerConnection!.setLocalDescription(offer);
    await _signaling.setDirectDescription(
      widget.myUid,
      peerUid,
      role: 'offer',
      sdp: offer.sdp ?? '',
      type: offer.type ?? 'offer',
    );
  }

  Future<void> _acceptIncoming() async {
    final peerUid = widget.peerUid ?? '';
    if (peerUid.isEmpty || _peerConnection == null) return;
    await _signaling.acceptDirectCall(widget.myUid, peerUid);

    final snap = await _signaling.directCallRef(widget.myUid, peerUid).get();
    final raw = snap.value;
    if (raw is Map && raw['offer'] is Map) {
      final offerMap = Map<String, dynamic>.from(raw['offer'] as Map);
      final sdp = (offerMap['sdp'] ?? '').toString();
      final type = (offerMap['type'] ?? 'offer').toString();
      if (sdp.isNotEmpty) {
        await _peerConnection!.setRemoteDescription(RTCSessionDescription(sdp, type));
        _remoteDescSet = true;
        await _flushPendingCandidates();
        final answer = await _peerConnection!.createAnswer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': widget.isVideo,
        });
        await _peerConnection!.setLocalDescription(answer);
        await _signaling.setDirectDescription(
          widget.myUid,
          peerUid,
          role: 'answer',
          sdp: answer.sdp ?? '',
          type: answer.type ?? 'answer',
        );
      }
    }
    _onConnected();
  }

  Future<void> _flushPendingCandidates() async {
    if (_peerConnection == null || _pendingRemoteCandidates.isEmpty) return;
    for (final c in List<RTCIceCandidate>.from(_pendingRemoteCandidates)) {
      await _peerConnection!.addCandidate(c);
    }
    _pendingRemoteCandidates.clear();
  }

  void _onConnected() {
    if (_connected) return;
    if (mounted) {
      setState(() {
        _connected = true;
        _statusText = 'Terhubung (Realtime)';
      });
    }
    _durationTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    final audioTracks = _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[];
    for (final t in audioTracks) {
      t.enabled = !next;
    }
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
    final videoTracks = _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
    for (final t in videoTracks) {
      t.enabled = next;
    }
    if (mounted) setState(() => _cameraEnabled = next);
    if (_isGroup) {
      await _signaling.setGroupParticipantState(
        groupId: widget.groupId!,
        uid: widget.myUid,
        isVideo: next,
      );
    }
  }

  Future<void> _switchCamera() async {
    final videoTracks = _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (videoTracks.isNotEmpty) {
      await Helper.switchCamera(videoTracks.first);
    }
  }

  Future<void> _toggleSpeaker() async {
    final next = !_speakerOn;
    await Helper.setSpeakerphoneOn(next);
    if (mounted) setState(() => _speakerOn = next);
  }

  Future<void> _hangup({bool remoteEnded = false}) async {
    _durationTimer?.cancel();
    _durationTimer = null;
    await _directSub?.cancel();
    await _iceSub?.cancel();

    if (_isGroup) {
      await _signaling.leaveGroupCall(groupId: widget.groupId!, uid: widget.myUid);
    } else if (!remoteEnded && widget.peerUid != null && widget.peerUid!.isNotEmpty) {
      await _signaling.endDirectCall(
        widget.myUid,
        widget.peerUid!,
        status: (widget.incoming && !_connected) ? 'declined' : 'ended',
      );
    }

    try {
      for (final t in _localStream?.getTracks() ?? const <MediaStreamTrack>[]) {
        t.stop();
      }
      await _localStream?.dispose();
      await _peerConnection?.close();
    } catch (_) {}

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
    _iceSub?.cancel();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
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

    if (widget.isVideo && _renderersReady) {
      return Stack(
        children: [
          Positioned.fill(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF141E2B),
                borderRadius: BorderRadius.circular(18),
              ),
              clipBehavior: Clip.antiAlias,
              child: RTCVideoView(_remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
            ),
          ),
          if (_cameraEnabled)
            Positioned(
              right: 26,
              bottom: 16,
              width: 112,
              height: 156,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white30, width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: RTCVideoView(
                  _localRenderer,
                  mirror: true,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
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
