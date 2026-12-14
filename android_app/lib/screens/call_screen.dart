import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../services/firebase_chat_service.dart';
import '../services/sound_service.dart';

class CallScreen extends StatefulWidget {
  final String peerUid;
  final String peerName;
  final String peerPin;
  final bool isVideo;

  const CallScreen({
    super.key,
    required this.peerUid,
    required this.peerName,
    required this.peerPin,
    required this.isVideo,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();

  MediaStream? _localStream;
  String? _callId;
  String _callStatus = 'Menghubungkan...';
  bool _isMuted = false;
  bool _isSpeakerOn = true;
  bool _isCameraOff = false;
  int _seconds = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _initCall();
  }

  Future<void> _initCall() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
    await _soundService.startCallRingtone();

    try {
      final mediaConstraints = <String, dynamic>{
        'audio': true,
        'video': widget.isVideo
            ? {
                'facingMode': 'user',
                'width': 640,
                'height': 480,
                'frameRate': 24,
              }
            : false,
      };
      final stream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
      _localStream = stream;
      _localRenderer.srcObject = stream;
    } catch (_) {
      // Tetap lanjutkan tampilan panggilan meski izin kamera/mikrofon belum diberikan
    }

    final id = await _chatService.startCall(
      peerUid: widget.peerUid,
      peerName: widget.peerName,
      callType: widget.isVideo ? 'video' : 'audio',
    );

    if (!mounted) return;
    setState(() {
      _callId = id;
      _callStatus = widget.isVideo ? 'Video Call Aktif (Menunggu lawan)' : 'Panggilan Suara Aktif';
    });

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
  }

  String _formatDuration(int totalSec) {
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _toggleMute() {
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = _isMuted;
      }
    }
    setState(() => _isMuted = !_isMuted);
  }

  void _toggleCamera() {
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getVideoTracks()) {
        track.enabled = _isCameraOff;
      }
    }
    setState(() => _isCameraOff = !_isCameraOff);
  }

  Future<void> _hangUp() async {
    await _soundService.stopCallRingtone();
    if (_callId != null) {
      await _chatService.updateCallStatus(_callId!, 'ended');
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _soundService.stopCallRingtone();
    _localStream?.getTracks().forEach((t) => t.stop());
    _localStream?.dispose();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF10141A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF171D26),
        title: Text(widget.isVideo ? 'Video Call — ${widget.peerName}' : 'Telpon — ${widget.peerName}'),
      ),
      body: Column(
        children: [
          Expanded(
            child: widget.isVideo && !_isCameraOff
                ? Stack(
                    children: [
                      Container(
                        width: double.infinity,
                        color: Colors.black,
                        child: RTCVideoView(_localRenderer, mirror: true),
                      ),
                      Positioned(
                        top: 16,
                        left: 16,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            '$_callStatus  •  ${_formatDuration(_seconds)}',
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  )
                : Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircleAvatar(
                          radius: 46,
                          backgroundColor: const Color(0xFF0098DA),
                          child: Text(
                            widget.peerName.isNotEmpty ? widget.peerName[0].toUpperCase() : 'T',
                            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          widget.peerName,
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'PIN: ${widget.peerPin}',
                          style: const TextStyle(color: Color(0xFF0098DA)),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '$_callStatus  •  ${_formatDuration(_seconds)}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            color: const Color(0xFF181E27),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton.filledTonal(
                  onPressed: _toggleMute,
                  icon: Icon(_isMuted ? Icons.mic_off : Icons.mic),
                ),
                if (widget.isVideo)
                  IconButton.filledTonal(
                    onPressed: _toggleCamera,
                    icon: Icon(_isCameraOff ? Icons.videocam_off : Icons.videocam),
                  ),
                IconButton.filledTonal(
                  onPressed: () => setState(() => _isSpeakerOn = !_isSpeakerOn),
                  icon: Icon(_isSpeakerOn ? Icons.volume_up : Icons.volume_down),
                ),
                FloatingActionButton(
                  backgroundColor: Colors.redAccent,
                  onPressed: _hangUp,
                  child: const Icon(Icons.call_end, color: Colors.white),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
