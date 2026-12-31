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
- v24: Memperbaiki syntax error `finally` di `tau_status_screen.dart` dan menghapus impor `flutter_webrtc` yang belum terdaftar di `pubspec.yaml` agar build APK lolos.
- Pastikan izin `RECORD_AUDIO`, `CAMERA`, `INTERNET`, dan `MODIFY_AUDIO_SETTINGS` ada di AndroidManifest.xml.
