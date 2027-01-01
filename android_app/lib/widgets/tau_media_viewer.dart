import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';

class TauMediaViewerHelper {
  static final Map<String, Uint8List> _memoryCache = <String, Uint8List>{};

  static String extractBase64(Map<String, dynamic> m) {
    for (final key in const [
      'mediaBase64',
      'base64',
      'photoBase64',
      'videoBase64',
      'imageBase64',
    ]) {
      final raw = (m[key] ?? '').toString().trim();
      if (raw.isNotEmpty) return raw;
    }
    return '';
  }

  static String extractMediaUrl(Map<String, dynamic> m) {
    for (final key in const ['mediaUrl', 'url', 'videoUrl', 'photoUrl', 'fileUrl']) {
      final raw = (m[key] ?? '').toString().trim();
      if (raw.isNotEmpty) return raw;
    }
    return '';
  }

  static String normalizeMediaType(Map<String, dynamic> m) {
    final rawType = (m['type'] ?? m['mediaType'] ?? 'text').toString().trim().toLowerCase();
    final name = (m['mediaName'] ?? m['fileName'] ?? m['text'] ?? '').toString().toLowerCase();
    if (rawType == 'voice' || rawType == 'audio') return 'voice';
    if (rawType == 'photo' || rawType == 'image' || rawType == 'img') return 'photo';
    if (rawType == 'video' || rawType == 'mp4') return 'video';
    if (name.endsWith('.jpg') || name.endsWith('.jpeg') || name.endsWith('.png') || name.endsWith('.webp')) {
      return 'photo';
    }
    if (name.endsWith('.mp4') || name.endsWith('.mov') || name.endsWith('.mkv') || name.endsWith('.webm')) {
      return 'video';
    }
    return rawType;
  }

  static Uint8List? decodeCachedBase64(String cacheKey, String raw) {
    if (raw.trim().isEmpty) return null;
    final key = cacheKey.isNotEmpty ? cacheKey : 'raw_${raw.hashCode}';
    final cached = _memoryCache[key];
    if (cached != null) return cached;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      final bytes = base64Decode(cleaned);
      if (bytes.isEmpty) return null;
      if (_memoryCache.length > 180) {
        _memoryCache.remove(_memoryCache.keys.first);
      }
      _memoryCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<File?> writeTempMediaFile(String fileKey, Uint8List bytes, String ext) async {
    try {
      final dir = await getTemporaryDirectory();
      final safeExt = ext.replaceAll('.', '').trim().isEmpty ? 'bin' : ext.replaceAll('.', '').trim();
      final file = File('${dir.path}/tau_view_$fileKey.$safeExt');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (_) {
      return null;
    }
  }

  static Future<void> openMediaViewer(
    BuildContext context, {
    required Map<String, dynamic> message,
    required String cacheKey,
  }) async {
    final kind = normalizeMediaType(message);
    final title = (message['mediaName'] ?? message['text'] ?? 'Media').toString();
    final b64 = extractBase64(message);
    final url = extractMediaUrl(message);
    final bytes = b64.isNotEmpty ? decodeCachedBase64(cacheKey, b64) : null;

    if (kind == 'photo') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _FullPhotoViewerScreen(
            title: title,
            bytes: bytes,
            url: url,
          ),
        ),
      );
      return;
    }

    if (kind == 'video') {
      File? tempFile;
      if (bytes != null) {
        tempFile = await writeTempMediaFile(cacheKey, bytes, 'mp4');
      }
      if (!context.mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _FullVideoViewerScreen(
            title: title,
            file: tempFile,
            url: url,
            byteLength: bytes?.lengthInBytes ?? 0,
          ),
        ),
      );
    }
  }
}

class _FullPhotoViewerScreen extends StatelessWidget {
  final String title;
  final Uint8List? bytes;
  final String url;

  const _FullPhotoViewerScreen({
    required this.title,
    required this.bytes,
    required this.url,
  });

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (bytes != null) {
      body = InteractiveViewer(
        minScale: 0.8,
        maxScale: 5.0,
        child: Image.memory(
          bytes!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      );
    } else if (url.isNotEmpty) {
      body = InteractiveViewer(
        minScale: 0.8,
        maxScale: 5.0,
        child: Image.network(
          url,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const Text('Gagal memuat gambar.', style: TextStyle(color: Colors.white70)),
        ),
      );
    } else {
      body = const Text('Data gambar tidak tersedia.', style: TextStyle(color: Colors.white70));
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Center(child: body),
    );
  }
}

class _FullVideoViewerScreen extends StatefulWidget {
  final String title;
  final File? file;
  final String url;
  final int byteLength;

  const _FullVideoViewerScreen({
    required this.title,
    required this.file,
    required this.url,
    required this.byteLength,
  });

  @override
  State<_FullVideoViewerScreen> createState() => _FullVideoViewerScreenState();
}

class _FullVideoViewerScreenState extends State<_FullVideoViewerScreen> {
  final AudioPlayer _audioProbe = AudioPlayer();
  bool _playingAudioTrack = false;

  @override
  void dispose() {
    _audioProbe.dispose();
    super.dispose();
  }

  Future<void> _toggleProbe() async {
    if (widget.file == null) return;
    try {
      if (_playingAudioTrack) {
        await _audioProbe.stop();
        if (mounted) setState(() => _playingAudioTrack = false);
      } else {
        await _audioProbe.play(DeviceFileSource(widget.file!.path));
        if (mounted) setState(() => _playingAudioTrack = true);
      }
    } catch (_) {
      if (mounted) setState(() => _playingAudioTrack = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sizeMb = widget.byteLength > 0
        ? '${(widget.byteLength / (1024 * 1024)).toStringAsFixed(2)} MB'
        : (widget.url.isNotEmpty ? widget.url : 'Tidak ada file lokal');

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: const Color(0xFF0098DA).withOpacity(0.22),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF0098DA), width: 2),
                ),
                child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 46),
              ),
              const SizedBox(height: 18),
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Ukuran / Sumber: $sizeMb',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              if (widget.file != null) ...[
                const SizedBox(height: 12),
                Text(
                  'File cache siap: ${widget.file!.path}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  onPressed: _toggleProbe,
                  icon: Icon(_playingAudioTrack ? Icons.stop_rounded : Icons.play_arrow_rounded),
                  label: Text(_playingAudioTrack ? 'Hentikan Audio Track' : 'Putar Audio Track (tanpa video_player)'),
                ),
              ] else ...[
                const SizedBox(height: 14),
                const Text(
                  'Catatan: Untuk memutar frame video penuh di dalam aplikasi, tambahkan paket video_player di pubspec.yaml.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.amberAccent, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
```[cite: 8, 12]