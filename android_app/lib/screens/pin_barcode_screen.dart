import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
<<<<<<< HEAD
=======
import 'package:qr_flutter/qr_flutter.dart';
>>>>>>> parent of 731bd12 (tau)
import '../services/firebase_chat_service.dart';

class PinBarcodeScreen extends StatefulWidget {
  final String pin;
  final String displayName;

  const PinBarcodeScreen({
    super.key,
    required this.pin,
    required this.displayName,
  });

  @override
  State<PinBarcodeScreen> createState() => _PinBarcodeScreenState();
}

class _PinBarcodeScreenState extends State<PinBarcodeScreen> with WidgetsBindingObserver {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  final FirebaseChatService _chatService = FirebaseChatService();
<<<<<<< HEAD

  bool _isProcessing = false;
  bool _scannerStarted = false;
  String? _cameraError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startCameraSafely();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _scannerController.stop().catchError((_) {});
    } else if (state == AppLifecycleState.resumed && mounted && !_isProcessing) {
      _startCameraSafely();
    }
  }

  String _formatCameraError(Object error) {
    final raw = error.toString().trim();
    final lower = raw.toLowerCase();

    if (lower.contains('permission') || lower.contains('denied')) {
      return 'Izin kamera ditolak. Aktifkan izin kamera pada pengaturan aplikasi lalu coba lagi.';
    }
    if (lower.contains('in use') ||
        lower.contains('busy') ||
        lower.contains('already') ||
        lower.contains('max cameras') ||
        lower.contains('disconnected') ||
        lower.contains('camera error') ||
        lower.contains('failed to open') ||
        lower.contains('no camera') ||
        lower.contains('unavailable')) {
      return 'Kamera gagal dibuka. Pastikan kamera tidak sedang dipakai aplikasi lain (kamera, video call, atau pemindai lain), lalu coba lagi.';
    }
    return 'Kamera gagal dibuka. Pastikan kamera tidak sedang dipakai aplikasi lain, lalu coba lagi.';
  }

  Future<void> _startCameraSafely() async {
    if (!mounted) return;
    setState(() {
      _cameraError = null;
    });
    try {
      await _scannerController.start();
      if (!mounted) return;
      setState(() {
        _scannerStarted = true;
        _cameraError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scannerStarted = false;
        _cameraError = _formatCameraError(e);
      });
    }
  }

  String? _extractPin(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(r'TAU[A-Z0-9]{4,10}', caseSensitive: false).firstMatch(trimmed.toUpperCase());
    if (match != null) return match.group(0);
    if (trimmed.toUpperCase().startsWith('TAU_PIN:')) {
      return trimmed.substring('TAU_PIN:'.length).trim().toUpperCase();
    }
    return trimmed.toUpperCase();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_isProcessing) return;
=======
  bool _scanMode = false;
  bool _savingScan = false;
  String? _lastScannedRaw;

  String? _extractPin(String rawInput) {
    final upper = rawInput.trim().toUpperCase();
    if (upper.startsWith('TAU_PIN:')) {
      final afterPrefix = upper.replaceFirst('TAU_PIN:', '').trim();
      final m = RegExp(r'[A-Z0-9]{6,12}').firstMatch(afterPrefix);
      if (m != null) return m.group(0)?.toUpperCase();
    }
    final m = RegExp(r'\bT[A-Z0-9]{8}\b').firstMatch(upper);
    if (m != null) return m.group(0)?.toUpperCase();
    final mGeneral = RegExp(r'[A-Z0-9]{6,12}').firstMatch(upper);
    return mGeneral?.group(0)?.toUpperCase();
  }

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    if (_savingScan) return;
>>>>>>> parent of 731bd12 (tau)
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue ?? '';
      final parsedPin = _extractPin(raw);
      if (parsedPin != null && parsedPin.isNotEmpty) {
        setState(() => _isProcessing = true);
        try {
          await _scannerController.stop();
        } catch (_) {}
        try {
          final result = await _chatService.addContactByPin(parsedPin);
          if (!mounted) return;
          String msg = 'Permintaan kontak untuk PIN $parsedPin dikirim. Kontak muncul setelah diterima.';
          if (result == 'already_friends') {
            msg = 'Kontak dengan PIN $parsedPin sudah berteman.';
          } else if (result == 'already_sent') {
            msg = 'Permintaan kontak ke PIN $parsedPin sudah dikirim dan menunggu persetujuan.';
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg)),
          );
          Navigator.pop(context);
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memproses PIN barcode: $e')),
          );
          setState(() => _isProcessing = false);
          await _startCameraSafely();
        }
        break;
      }
    }
  }

<<<<<<< HEAD
  Widget _buildCameraErrorView() {
    final message = _cameraError ??
        'Kamera gagal dibuka. Pastikan kamera tidak sedang dipakai aplikasi lain, lalu coba lagi.';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_rounded, size: 48, color: Color(0xFFF27624)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _isProcessing ? null : _startCameraSafely,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Coba Buka Kamera Lagi'),
            ),
          ],
        ),
      ),
    );
  }

=======
>>>>>>> parent of 731bd12 (tau)
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scannerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Barcode / QR PIN'),
        actions: [
<<<<<<< HEAD
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat Ulang Kamera',
            onPressed: _isProcessing ? null : _startCameraSafely,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  controller: _scannerController,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) {
                    return _buildCameraErrorView();
                  },
                ),
                if (_cameraError != null && !_scannerStarted)
                  Container(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: _buildCameraErrorView(),
                  ),
                if (_isProcessing)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: CircularProgressIndicator(),
                    ),
                  ),
              ],
=======
          TextButton.icon(
            onPressed: () {
              setState(() {
                _scanMode = !_scanMode;
                _savingScan = false;
                _lastScannedRaw = null;
              });
            },
            icon: Icon(
              _scanMode ? Icons.qr_code_2_rounded : Icons.qr_code_scanner_rounded,
              color: Colors.lightBlueAccent,
>>>>>>> parent of 731bd12 (tau)
            ),
          ),
          Expanded(
            flex: 2,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('PIN Anda: ${widget.pin}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  const Text(
                    'Arahkan kamera ke barcode/QR PIN teman untuk mengirim permintaan kontak.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
<<<<<<< HEAD
=======
      body: _scanMode
          ? Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      MobileScanner(onDetect: _onBarcodeDetected),
                      if (_savingScan)
                        Container(
                          color: Colors.black54,
                          child: const Center(
                            child: CircularProgressIndicator(color: Color(0xFF0098DA)),
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  width: double.infinity,
                  color: const Color(0xFF1E232B),
                  padding: const EdgeInsets.all(14),
                  child: const Text(
                    'Arahkan kamera ke QR / Barcode PIN teman untuk langsung menyimpan kontak.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ],
            )
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.displayName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'PIN: ${widget.pin}',
                      style: const TextStyle(
                        color: Colors.lightBlueAccent,
                        fontSize: 16,
                        letterSpacing: 2,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: QrImageView(
                        data: qrPayload,
                        version: QrVersions.auto,
                        size: 220,
                      ),
                    ),
                    const SizedBox(height: 18),
                    ElevatedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: widget.pin));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('PIN disalin ke clipboard')),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0098DA),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Salin PIN'),
                    ),
                  ],
                ),
              ),
            ),
>>>>>>> parent of 731bd12 (tau)
    );
  }
}
