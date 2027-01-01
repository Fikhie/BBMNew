import 'dart:async';
import 'package:material_ui/material_ui.dart';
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
    this.isVideo = false,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final SoundService _soundService = SoundService();

  String _callId = '';
  String _statusText = 'Menghubungkan panggilan...';
  bool _muted = false;
  bool _speakerOn = true;
  bool _connected = false;
  bool _logRecorded = false;
  int _seconds = 0;
  Timer? _timer;
  StreamSubscription? _callSub;

  @override
  void initState() {
    super.initState();
    _initCall();
  }

  Future<void> _recordCallOnce(String direction) async {
    if (_logRecorded) return;
    _logRecorded = true;
    try {
      await _chatService.recordCallLog(
        peerUid: widget.peerUid,
        callType: widget.isVideo ? 'video' : 'audio',
        direction: direction,
        durationSec: _seconds,
      );
    } catch (_) {}
  }

  Future<void> _initCall() async {
    try {
      final id = await _chatService.startCall(
        peerUid: widget.peerUid,
        peerName: widget.peerName,
        callType: widget.isVideo ? 'video' : 'audio',
      );
      if (!mounted) return;
      setState(() {
        _callId = id;
        _statusText = widget.isVideo ? 'Memanggil Video...' : 'Memanggil Suara...';
      });

      _callSub = _chatService.callRef(id).onValue.listen((event) async {
        if (!mounted || !event.snapshot.exists || event.snapshot.value == null) return;
        final data = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
        final st = (data['status'] ?? '').toString();
        if (st == 'accepted') {
          _connected = true;
          if (_timer == null) {
            _timer = Timer.periodic(const Duration(seconds: 1), (_) {
              if (mounted) setState(() => _seconds++);
            });
          }
          setState(() => _statusText = 'Terhubung');
        } else if (st == 'rejected' || st == 'ended') {
          await _recordCallOnce(_connected ? 'outgoing' : 'missed');
          if (!mounted) return;
          setState(() => _statusText = 'Panggilan berakhir');
          Future.delayed(const Duration(milliseconds: 600), () {
            if (mounted && Navigator.canPop(context)) Navigator.pop(context);
          });
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusText = 'Gagal memulai panggilan: $e');
    }
  }

  String _formatDuration(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _hangup() async {
    _timer?.cancel();
    await _soundService.stopCallRingtone();
    await _recordCallOnce(_connected ? 'outgoing' : 'missed');
    if (_callId.isNotEmpty) {
      try {
        await _chatService.updateCallStatus(_callId, 'ended');
      } catch (_) {}
    }
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _callSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(widget.isVideo ? 'Video Call tau' : 'Telpon tau'),
      ),
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const SizedBox(height: 24),
            Column(
              children: [
                CircleAvatar(
                  radius: 48,
                  backgroundColor: const Color(0xFF0098DA),
                  child: Text(
                    widget.peerName.isNotEmpty ? widget.peerName[0].toUpperCase() : 'T',
                    style: const TextStyle(fontSize: 36, color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  widget.peerName,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                if (widget.peerPin.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('PIN: ${widget.peerPin}', style: const TextStyle(color: Colors.white70)),
                ],
                const SizedBox(height: 10),
                Text(
                  _statusText == 'Terhubung' ? 'Terhubung • ${_formatDuration(_seconds)}' : _statusText,
                  style: const TextStyle(fontSize: 15, color: Color(0xFF38BDF8)),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 36),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    iconSize: 30,
                    color: _muted ? Colors.amber : Colors.white,
                    icon: Icon(_muted ? Icons.mic_off_rounded : Icons.mic_rounded),
                    onPressed: () => setState(() => _muted = !_muted),
                  ),
                  FloatingActionButton(
                    backgroundColor: Colors.redAccent,
                    onPressed: _hangup,
                    child: const Icon(Icons.call_end_rounded, color: Colors.white),
                  ),
                  IconButton(
                    iconSize: 30,
                    color: _speakerOn ? Colors.white : Colors.white54,
                    icon: Icon(_speakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded),
                    onPressed: () => setState(() => _speakerOn = !_speakerOn),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
