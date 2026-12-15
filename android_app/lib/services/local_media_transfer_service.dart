import 'dart:convert';
import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalMediaTransferService {
  static const String _prefPrefix = 'tau_downloaded_media_v1_';

  static String formatBytes(int bytes) {
    if (bytes <= 0) return 'Ukuran tidak diketahui';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  static Future<String> buildImageThumbnailBase64(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return '';
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return '';
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return '';
      final resized = img.copyResize(
        decoded,
        width: decoded.width > decoded.height ? 220 : null,
        height: decoded.height >= decoded.width ? 220 : null,
      );
      final jpgBytes = img.encodeJpg(resized, quality: 55);
      return base64Encode(jpgBytes);
    } catch (_) {
      return '';
    }
  }

  static Future<String?> getSavedLocalPath(String msgId) async {
    if (msgId.trim().isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final savedPath = prefs.getString('$_prefPrefix$msgId');
    if (savedPath != null && savedPath.isNotEmpty && await File(savedPath).exists()) {
      return savedPath;
    }
    return null;
  }

  static Future<void> _saveLocalPathMapping(String msgId, String localPath) async {
    if (msgId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefPrefix$msgId', localPath);
  }

  // Mengunduh/menyimpan file media langsung ke penyimpanan lokal HP penerima
  // tanpa mengunggah file asli ke server.
  static Future<String> downloadToDeviceStorage({
    required String msgId,
    required String mediaType,
    required String mediaName,
    required String senderLocalPath,
    required String thumbBase64,
  }) async {
    final existing = await getSavedLocalPath(msgId);
    if (existing != null) return existing;

    final Directory targetDir = await _resolveDownloadDirectory(mediaType);
    await targetDir.create(recursive: true);

    final safeName = _sanitizeFileName(
      mediaName.trim().isNotEmpty
          ? mediaName.trim()
          : 'tau_${mediaType}_${DateTime.now().millisecondsSinceEpoch}${mediaType == 'video' ? '.mp4' : '.jpg'}',
    );
    final destFile = File('${targetDir.path}/$safeName');

    final cleanSourcePath = senderLocalPath.trim();
    if (cleanSourcePath.isNotEmpty) {
      final srcFile = File(cleanSourcePath);
      if (await srcFile.exists()) {
        await srcFile.copy(destFile.path);
        await _saveLocalPathMapping(msgId, destFile.path);
        return destFile.path;
      }
    }

    if (thumbBase64.trim().isNotEmpty) {
      try {
        final bytes = base64Decode(thumbBase64.trim());
        await destFile.writeAsBytes(bytes, flush: true);
        await _saveLocalPathMapping(msgId, destFile.path);
        return destFile.path;
      } catch (_) {}
    }

    throw Exception(
      'File asli masih tersimpan di HP pengirim dan tidak diunggah ke server. Pastikan perangkat pengirim/sumber lokal tersedia atau kirim ulang saat terhubung.',
    );
  }

  static Future<Directory> _resolveDownloadDirectory(String mediaType) async {
    final subFolder = mediaType == 'video' ? 'tau_Videos' : 'tau_Photos';
    if (Platform.isAndroid) {
      try {
        final extDirs = await getExternalStorageDirectories(type: StorageDirectory.downloads);
        if (extDirs != null && extDirs.isNotEmpty) {
          return Directory('${extDirs.first.path}/$subFolder');
        }
      } catch (_) {}
      try {
        final extDir = await getExternalStorageDirectory();
        if (extDir != null) {
          return Directory('${extDir.path}/$subFolder');
        }
      } catch (_) {}
    }
    final appDocDir = await getApplicationDocumentsDirectory();
    return Directory('${appDocDir.path}/$subFolder');
  }

  static String _sanitizeFileName(String raw) {
    return raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  }
}
