import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';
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

class _PinBarcodeScreenState extends State<PinBarcodeScreen> {
  final FirebaseChatService _chatService = FirebaseChatService();
  MobileScannerController? _scannerController;

  bool _scanMode = false;
  bool _savingScan = false;
  bool _checkingPermission = false;
  String? _cameraError;
  String? _lastScannedRaw;

  Future<void> _toggleScanMode() async {
    if (_scanMode) {
      await _disposeScanner();
      if (!mounted) return;
      setState(() {
        _scanMode = false;
        _savingScan = false;
        _cameraError = null;
        _lastScannedRaw = null;
      });
      return;
    }

    setState(() {
      _checkingPermission = true;
      _cameraError = null;
    });

    try {
      final status = await Permission.camera.request();
      if (!mounted) return;
      if (!status.isGranted) {
        setState(() {
          _checkingPermission = false;
          _scanMode = true;
          _cameraError = 'Izin kamera ditolak. Aktifkan izin kamera di pengaturan aplikasi.';
        });
        return;
      }

      await _disposeScanner();
      final controller = MobileScannerController(
        detectionSpeed: DetectionSpeed.normal,
        facing: CameraFacing.back,
      );

      setState(() {
        _scannerController = controller;
        _checkingPermission = false;
        _scanMode = true;
        _savingScan = false;
        _lastScannedRaw = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _scanMode = true;
        _cameraError = 'Kamera gagal dibuka: $e';
      });
    }
  }

  Future<void> _disposeScanner() async {
    final ctrl = _scannerController;
    _scannerController = null;
    if (ctrl != null) {
      try {
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _scannerController?.dispose();
    super.dispose();
  }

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
    for (final barcode in capture.barcodes) {
      final raw = (barcode.rawValue ?? '').trim();
      if (raw.isEmpty || raw == _lastScannedRaw) continue;
      final candidatePin = _extractPin(raw);
      if (candidatePin == null || candidatePin.isEmpty) continue;

      setState(() {
        _savingScan = true;
        _lastScannedRaw = raw;
      });

      try {
        await _chatService.addContactByPin(candidatePin);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Kontak PIN $candidatePin berhasil disimpan ke daftar kontak!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
        Navigator.pop(context, true);
        return;
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan kontak: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
        await Future.delayed(const Duration(seconds: 1));
        if (!mounted) return;
        setState(() {
          _savingScan = false;
          _lastScannedRaw = null;
        });
      }
    }
  }

  Widget _buildScannerBody() {
    if (_checkingPermission) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF0098DA)),
      );
    }

    if (_cameraError != null || _scannerController == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_rounded, color: Colors.redAccent, size: 48),
              const SizedBox(height: 12),
              Text(
                _cameraError ?? 'Kamera tidak tersedia pada perangkat ini.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _toggleScanMode,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              MobileScanner(
                controller: _scannerController!,
                onDetect: _onBarcodeDetected,
                errorBuilder: (context, error, child) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 44),
                          const SizedBox(height: 10),
                          Text(
                            'Gagal memulai kamera (${error.errorCode.name}).\nPastikan kamera tidak sedang dipakai aplikasi lain.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final qrPayload = 'TAU_PIN:${widget.pin}';

    return Scaffold(
      backgroundColor: const Color(0xFF14171C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E232B),
        foregroundColor: Colors.white,
        title: Text(_scanMode ? 'Scan Barcode PIN' : 'Barcode PIN Saya'),
        actions: [
          TextButton.icon(
            onPressed: _toggleScanMode,
            icon: Icon(
              _scanMode ? Icons.qr_code_2_rounded : Icons.qr_code_scanner_rounded,
              color: Colors.lightBlueAccent,
            ),
            label: Text(
              _scanMode ? 'Kode Saya' : 'Scan',
              style: const TextStyle(color: Colors.lightBlueAccent),
            ),
          ),
        ],
      ),
      body: _scanMode
          ? _buildScannerBody()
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
    );
  }
}
