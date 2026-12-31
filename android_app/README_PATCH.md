# tau Patch v30 — Paket Lengkap Siap Pakai

Paket ini berisi seluruh file patch terbaru (termasuk `apply_all.sh`, `tau_status_screen.dart`, `prayer_schedule_service.dart`, `tau_bubble_avatar.dart`, `home_screen.dart`, `group_chat_screen.dart`, `chat_list_tab.dart`, `chat_timeline_widget.dart`, dan `local_store_service.dart`).

## Cara Penerapan
1. Ekstrak `tau_patch_v30_complete_ready.zip` di root repo (sejajar dengan folder `android_app/`).
2. Jalankan:
   ```bash
   ./install_patch.sh android_app
   ```
3. Lanjutkan build APK sesuai workflow / skrip release Anda.


Realtime WebRTC Call Notes:
- Tambahkan `flutter_webrtc: ^0.11.6` (atau kompatibel Flutter SDK Anda) di pubspec.yaml.
- Pastikan izin `RECORD_AUDIO`, `CAMERA`, `INTERNET`, dan `MODIFY_AUDIO_SETTINGS` ada di AndroidManifest.xml.
