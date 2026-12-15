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

class _PinBarcodeScreenState extends State<PinBarcodeScreen> with WidgetsBindingObserver {
  final FirebaseChatService _chatService = FirebaseChatService();
  MobileScannerController? _scannerController;

  bool _scanMode = false;
  bool _savingScan = false;
  bool _startingCamera = false;
  bool _cameraReady = false;
  bool _cameraPermissionDenied = false;
  int _scannerSessionKey = 0;
  String? _cameraErrorText;
  String? _lastScannedRaw;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_scanMode) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _disposeScannerController(markNotReady: true);
    } else if (state == AppLifecycleState.resumed && !_cameraPermissionDenied) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scanMode && !_cameraPermissionDenied) {
          _activateCameraScanner();
        }
      });
    }
  }

  Future<void> _disposeScannerController({bool markNotReady = true}) async {
    final ctrl = _scannerController;
    _scannerController = null;
    if (markNotReady && mounted) {
      setState(() => _cameraReady = false);
    }
    if (ctrl != null) {
      try {
        await ctrl.stop();
      } catch (_) {}
      try {
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  String _friendlyCameraError(Object error) {
    final msg = error.toString().toLowerCase();
    if (msg.contains('null object reference') ||
        msg.contains('nullpointerexception') ||
        msg.contains('camera') ||
        msg.contains('busy') ||
        msg.contains('in use') ||
        msg.contains('already in use')) {
      return 'Kamera belum siap atau sedang dipakai aplikasi lain. Tutup aplikasi kamera/perekam lain lalu tekan Muat Ulang Kamera.';
    }
    if (msg.contains('permission')) {
      return 'Izin kamera belum diberikan. Izinkan akses kamera untuk memindai barcode/QR.';
    }
    return 'Kamera belum siap atau sedang dipakai aplikasi lain. Silakan coba muat ulang kamera.';
  }

  Future<void> _activateCameraScanner() async {
    if (_startingCamera || !mounted) return;
    setState(() {
      _startingCamera = true;
      _cameraReady = false;
      _cameraErrorText = null;
      _cameraPermissionDenied = false;
    });

    try {
      var status = await Permission.camera.status;
      if (!status.isGranted) {
        status = await Permission.camera.request();
      }
      if (!status.isGranted) {
        if (!mounted) return;
        setState(() {
          _startingCamera = false;
          _cameraReady = false;
          _cameraPermissionDenied = true;
          _cameraErrorText = status.isPermanentlyDenied
              ? 'Izin kamera diblokir permanen. Buka Pengaturan aplikasi untuk mengizinkan kamera.'
              : 'Izin kamera diperlukan untuk memindai barcode/QR PIN.';
        });
        return;
      }

      await _disposeScannerController(markNotReady: false);
      if (!mounted || !_scanMode) return;

      final newCtrl = MobileScannerController(
        detectionSpeed: DetectionSpeed.normal,
        facing: CameraFacing.back,
        torchEnabled: false,
        autoStart: true,
      );

      setState(() {
        _scannerController = newCtrl;
        _scannerSessionKey++;
        _cameraReady = true;
      });

      await Future.delayed(const Duration(milliseconds: 220));
      if (!mounted || !_scanMode || _scannerController != newCtrl) return;

      try {
        await newCtrl.start();
      } catch (_) {
        // autoStart: true sering kali sudah menginisialisasi kamera langsung pada widget
      }

      if (!mounted) return;
      setState(() {
        _startingCamera = false;
        _cameraErrorText = null;
      });
    } catch (e) {
      await _disposeScannerController(markNotReady: false);
      if (!mounted) return;
      setState(() {
        _startingCamera = false;
        _cameraReady = false;
        _cameraErrorText = _friendlyCameraError(e);
      });
    }
  }

  Future<void> _switchToScanMode() async {
    setState(() {
      _scanMode = true;
      _savingScan = false;
      _lastScannedRaw = null;
      _cameraErrorText = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scanMode) {
        _activateCameraScanner();
      }
    });
  }

  Future<void> _switchToCodeMode() async {
    await _disposeScannerController(markNotReady: true);
    if (!mounted) return;
    setState(() {
      _scanMode = false;
      _savingScan = false;
      _startingCamera = false;
      _cameraErrorText = null;
      _lastScannedRaw = null;
    });
  }

  String? _extractPin(String rawInput) {
    final upper = rawInput.trim().toUpperCase();
    if (upper.startsWith('TAU_PIN:')) {
      final afterPrefix = upper.replaceFirst('TAU_PIN:', '').trim();
      final m = RegExp(r'[A-Z0-9]{6,12}').firstMatch(afterPrefix);
      if (m != null) return m.group(0);
    }
    final m = RegExp(r'\bT[A-Z0-9]{8}\b').firstMatch(upper);
    if (m != null) return m.group(0);
    final mGeneral = RegExp(r'[A-Z0-9]{6,12}').firstMatch(upper);
    return mGeneral?.group(0);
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
        final stateResult = await _chatService.addContactByPin(candidatePin);
        if (!mounted) return;
        final snackText = stateResult == 'accepted'
            ? 'Kontak PIN $candidatePin sudah berteman di daftar kontak!'
            : 'Permintaan PIN $candidatePin dikirim — menunggu konfirmasi.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(snackText),
            backgroundColor: Colors.green.shade700,
          ),
        );
        Navigator.pop(context, true);
        return;
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal mengirim permintaan kontak: $e'),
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeScannerController(markNotReady: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qrPayload = 'TAU_PIN:${widget.pin}';
    final activeController = _scannerController;

    return Scaffold(
      backgroundColor: const Color(0xFF14171C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E232B),
        foregroundColor: Colors.white,
        title: Text(_scanMode ? 'Scan Barcode PIN' : 'Barcode PIN Saya'),
        actions: [
          if (_scanMode && !_cameraPermissionDenied && activeController != null)
            IconButton(
              icon: const Icon(Icons.flash_on_rounded, color: Colors.amber),
              tooltip: 'Flash Kamera',
              onPressed: () async {
                try {
                  await activeController.toggleTorch();
                } catch (_) {}
              },
            ),
          TextButton.icon(
            onPressed: () {
              if (_scanMode) {
                _switchToCodeMode();
              } else {
                _switchToScanMode();
              }
            },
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
          ? Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      if (_cameraErrorText != null)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.camera_alt_outlined,
                                  size: 48,
                                  color: Colors.redAccent,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _cameraErrorText!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white70),
                                ),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: _cameraPermissionDenied
                                      ? () => openAppSettings()
                                      : _activateCameraScanner,
                                  icon: Icon(
                                    _cameraPermissionDenied
                                        ? Icons.settings_rounded
                                        : Icons.refresh_rounded,
                                  ),
                                  label: Text(
                                    _cameraPermissionDenied ? 'Buka Pengaturan' : 'Muat Ulang Kamera',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (_cameraReady && activeController != null)
                        MobileScanner(
                          key: ValueKey('scanner_$_scannerSessionKey'),
                          controller: activeController,
                          onDetect: _onBarcodeDetected,
                          errorBuilder: (context, error, child) {
                            final rawMsg = error.errorDetails?.message ?? error.errorCode.name;
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.videocam_off_rounded,
                                      size: 48,
                                      color: Colors.redAccent,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _friendlyCameraError(rawMsg),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white70),
                                    ),
                                    const SizedBox(height: 14),
                                    ElevatedButton.icon(
                                      onPressed: _activateCameraScanner,
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: const Text('Muat Ulang Kamera'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      if (_startingCamera || _savingScan)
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
                    'Arahkan kamera ke QR / Barcode PIN teman untuk mengirim permintaan pertemanan.',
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
    );
  }
}
