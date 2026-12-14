import 'package:audioplayers/audioplayers.dart';

class SoundService {
  static final SoundService _instance = SoundService._internal();
  factory SoundService() => _instance;
  SoundService._internal();

  final AudioPlayer _notifPlayer = AudioPlayer();
  final AudioPlayer _ringPlayer = AudioPlayer();

  Future<void> playChatNotification({bool isPing = false}) async {
    try {
      await _notifPlayer.stop();
      final assetPath = isPing ? 'sounds/ping_alert.wav' : 'sounds/chat_notif.wav';
      await _notifPlayer.play(AssetSource(assetPath));
    } catch (_) {
      // Abaikan kegagalan pemutaran audio pada perangkat tanpa output aktif
    }
  }

  Future<void> startCallRingtone() async {
    try {
      await _ringPlayer.stop();
      await _ringPlayer.setReleaseMode(ReleaseMode.loop);
      await _ringPlayer.play(AssetSource('sounds/call_ring.wav'));
    } catch (_) {}
  }

  Future<void> stopCallRingtone() async {
    try {
      await _ringPlayer.stop();
      await _ringPlayer.setReleaseMode(ReleaseMode.release);
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _notifPlayer.dispose();
    await _ringPlayer.dispose();
  }
}
