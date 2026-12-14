import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

class SoundService {
  final AudioPlayer _notifyPlayer = AudioPlayer();
  final AudioPlayer _ringtonePlayer = AudioPlayer();

  Future<void> playChatNotification({bool isPing = false}) async {
    try {
      await _notifyPlayer.stop();
      final asset = isPing ? 'sounds/ping.mp3' : 'sounds/message.mp3';
      await _notifyPlayer.play(AssetSource(asset));
    } catch (_) {
      try {
        await SystemSound.play(SystemSoundType.alert);
      } catch (_) {}
    }
  }

  Future<void> startCallRingtone() async {
    try {
      await _ringtonePlayer.setReleaseMode(ReleaseMode.loop);
      await _ringtonePlayer.play(AssetSource('sounds/ringtone.mp3'));
    } catch (_) {
      try {
        await SystemSound.play(SystemSoundType.alert);
      } catch (_) {}
    }
  }

  Future<void> stopCallRingtone() async {
    try {
      await _ringtonePlayer.stop();
    } catch (_) {}
  }
}
