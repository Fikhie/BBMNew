import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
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

  // Controller dibuat lazily hanya saat scanner dibuka, lalu dibuang penuh saat ditutup/keluar.
  MobileScannerController? _scannerController;

  bool _scannerExpanded = false;
  bool _scannerMounted = false;
  bool _isSubmitting = false;
  bool _permissionGranted = false;
  bool _checkingPermission = false;
  bool _startingCamera = false;
  bool _torchOn = false;
  int _scannerKeySeed = 0;
  String? _cameraError;
  String? _lastScannedPin;
  DateTime? _lastScanTime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  MobileScannerController _newController() {
    return MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      torchEnabled: false,
      autoStart: false,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_scannerExpanded || !_permissionGranted) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_startOrRestartScanner(delay: const Duration(milliseconds: 350)));
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      unawaited(_teardownScanner(keepExpanded: true));
    }
  }

  Future<void> _teardownScanner({required bool keepExpanded}) async {
    final ctrl = _scannerController;
    _scannerController = null;
    if (mounted) {
      setState(() {
        _scannerMounted = false;
        _torchOn = false;
        if (!keepExpanded) {
          _scannerExpanded = false;
          _cameraError = null;
        }
      });
    } else {
      _scannerMounted = false;
      _torchOn = false;
      if (!keepExpanded) {
        _scannerExpanded = false;
        _cameraError = null;
      }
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

  Future<void> _startOrRestartScanner({Duration delay = const Duration(milliseconds: 350)}) async {
    if (_startingCamera || !mounted) return;
    _startingCamera = true;

    try {
      await _teardownScanner(keepExpanded: true);
      if (!mounted || !_scannerExpanded || !_permissionGranted) return;

      // 1. Pasang widget MobileScanner dulu dengan controller baru & autoStart: false
      final freshController = _newController();
      _scannerController = freshController;
      setState(() {
        _scannerKeySeed++;
        _scannerMounted = true;
        _cameraError = null;
      });

      // 2. Tunggu frame ter-render & beri jeda CameraX Android agar tidak NPE getClass()
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(delay);

      if (!mounted || !_scannerExpanded || !_permissionGranted || !_scannerMounted) return;
      if (!identical(_scannerController, freshController)) return;

      await freshController.start();
      if (mounted && identical(_scannerController, freshController)) {
        setState(() {
          _cameraError = null;
        });
      }
    } on MobileScannerException catch (e) {
      if (mounted) {
        setState(() {
          _cameraError = _formatScannerError(e);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _cameraError = 'Kamera gagal dimulai ($e). Coba tekan Mulai Ulang Kamera atau pakai PIN Manual.';
        });
      }
    } finally {
      _startingCamera = false;
    }
  }

  Future<void> _openAndStartScanner() async {
    if (_startingCamera) return;
    FocusManager.instance.primaryFocus?.unfocus();

    setState(() {
      _scannerExpanded = true;
      _checkingPermission = true;
      _cameraError = null;
    });

    try {
      var status = await Permission.camera.status;
      if (!status.isGranted) {
        status = await Permission.camera.request();
      }

      if (!mounted) return;

      if (status.isGranted) {
        setState(() {
          _permissionGranted = true;
          _checkingPermission = false;
        });
        await _startOrRestartScanner(delay: const Duration(milliseconds: 400));
      } else if (status.isPermanentlyDenied) {
        setState(() {
          _permissionGranted = false;
          _checkingPermission = false;
          _cameraError = 'Izin kamera diblokir permanen. Buka Pengaturan aplikasi untuk mengaktifkannya.';
        });
      } else {
        setState(() {
          _permissionGranted = false;
          _checkingPermission = false;
          _cameraError = 'Izin kamera ditolak. Izinkan kamera untuk memindai QR/Barcode PIN.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _permissionGranted = false;
        _checkingPermission = false;
        _cameraError = 'Gagal memeriksa izin kamera: $e';
      });
    }
  }

  Future<void> _closeScanner() async {
    await _teardownScanner(keepExpanded: false);
  }

  String _formatScannerError(MobileScannerException error) {
    final codeName = error.errorCode.name;
    final details = (error.errorDetails?.message ?? '').trim();
    if (details.isNotEmpty && details.toLowerCase() != codeName.toLowerCase()) {
      return '$codeName ($details)';
    }
    if (codeName.toLowerCase().contains('generic')) {
      return 'Kamera perangkat gagal diinisialisasi (genericError / CameraX). Tekan Mulai Ulang Kamera atau gunakan Tambah Kontak via PIN Manual.';
    }
    return 'Error kamera: $codeName';
  }

  String _extractPin(String rawValue) {
    var text = rawValue.trim();
    if (text.isEmpty) return '';

    if (text.startsWith('{') && text.endsWith('}')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          final pinFromJson = (decoded['pin'] ?? decoded['tauPin'] ?? decoded['code'] ?? '').toString().trim();
          if (pinFromJson.isNotEmpty) {
            text = pinFromJson;
          }
        }
      } catch (_) {}
    }

    final upper = text.toUpperCase();
    if (upper.startsWith('TAU_PIN:')) {
      text = upper.substring('TAU_PIN:'.length).trim();
    } else if (upper.startsWith('PIN:')) {
      text = upper.substring('PIN:'.length).trim();
    } else if (upper.startsWith('TAU:')) {
      text = upper.substring('TAU:'.length).trim();
    }

    final match = RegExp(r'[A-Z0-9]{5,12}', caseSensitive: false).firstMatch(text.toUpperCase());
    if (match != null) {
      return match.group(0)!.toUpperCase();
    }

    return text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  Future<void> _submitPinAddition(String rawPin) async {
    final cleanPin = _extractPin(rawPin);
    if (cleanPin.isEmpty) return;

    setState(() => _isSubmitting = true);
    try {
      await _teardownScanner(keepExpanded: false);
      final statusRes = await _chatService.addContactByPin(cleanPin);
      if (!mounted) return;
      final msg = statusRes == 'accepted'
          ? 'Kontak PIN $cleanPin sudah berteman.'
          : 'Permintaan PIN $cleanPin dikirim — menunggu konfirmasi.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
      Navigator.pop(context, {
        'pin': cleanPin,
        'status': statusRes,
        'added': true,
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memproses PIN ($cleanPin): $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_isSubmitting || !_scannerExpanded || !_permissionGranted) return;

    String? raw;
    for (final barcode in capture.barcodes) {
      final val = (barcode.rawValue ?? barcode.displayValue ?? '').trim();
      if (val.isNotEmpty) {
        raw = val;
        break;
      }
    }
    if (raw == null || raw.isEmpty) return;

    final pin = _extractPin(raw);
    if (pin.isEmpty) return;

    final now = DateTime.now();
    if (_lastScannedPin == pin &&
        _lastScanTime != null &&
        now.difference(_lastScanTime!).inSeconds < 3) {
      return;
    }

    _lastScannedPin = pin;
    _lastScanTime = now;
    await _submitPinAddition(pin);
  }

  Future<void> _showManualPinDialog() async {
    final ctrl = TextEditingController();
    final pinResult = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Kontak via PIN Manual'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          maxLength: 12,
          decoration: const InputDecoration(
            hintText: 'Masukkan PIN kontak',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Tambah'),
          ),
        ],
      ),
    );

    if (pinResult == null || pinResult.isEmpty || !mounted) return;
    await _submitPinAddition(pinResult);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final ctrl = _scannerController;
    _scannerController = null;
    if (ctrl != null) {
      unawaited(ctrl.stop().catchError((_) {}));
      unawaited(ctrl.dispose().catchError((_) {}));
    }
    super.dispose();
  }

  Widget _buildScannerPanel() {
    if (!_scannerExpanded) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              const Icon(Icons.qr_code_scanner_rounded, size: 34, color: Color(0xFF0098DA)),
              const SizedBox(height: 6),
              const Text(
                'Kamera scan dalam posisi tertutup. Tekan tombol untuk membuka pemindai.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _openAndStartScanner,
                  icon: const Icon(Icons.camera_alt_rounded),
                  label: const Text('Buka Kamera Scan QR / Barcode'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget innerView;
    if (_checkingPermission) {
      innerView = const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 10),
            Text('Menyiapkan kamera pemindai...'),
          ],
        ),
      );
    } else if (!_permissionGranted || _cameraError != null) {
      innerView = Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.no_photography_rounded, size: 40, color: Colors.redAccent),
            const SizedBox(height: 8),
            Text(
              _cameraError ?? 'Kamera tidak tersedia.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: () => _startOrRestartScanner(delay: const Duration(milliseconds: 450)),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Mulai Ulang Kamera'),
                ),
                OutlinedButton.icon(
                  onPressed: _showManualPinDialog,
                  icon: const Icon(Icons.keyboard_rounded, size: 18),
                  label: const Text('Input PIN Manual'),
                ),
                OutlinedButton.icon(
                  onPressed: () => openAppSettings(),
                  icon: const Icon(Icons.settings_rounded, size: 18),
                  label: const Text('Buka Pengaturan'),
                ),
              ],
            ),
          ],
        ),
      );
    } else if (!_scannerMounted || _scannerController == null) {
      innerView = const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 10),
            Text('Membuka pratinjau kamera...'),
          ],
        ),
      );
    } else {
      final activeController = _scannerController!;
      innerView = Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            key: ValueKey('tau_scanner_$_scannerKeySeed'),
            controller: activeController,
            onDetect: _onDetect,
            errorBuilder: (context, error, child) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.videocam_off_rounded, color: Colors.redAccent, size: 36),
                      const SizedBox(height: 6),
                      Text(
                        _formatScannerError(error),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            onPressed: () => _startOrRestartScanner(delay: const Duration(milliseconds: 450)),
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Mulai Ulang Kamera'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _showManualPinDialog,
                            icon: const Icon(Icons.keyboard_rounded, size: 16),
                            label: const Text('PIN Manual'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 170,
                height: 170,
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFF0098DA), width: 2.5),
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          if (_isSubmitting)
            Container(
              color: Colors.black54,
              child: const Center(
                child: CircularProgressIndicator(),
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 240,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              color: const Color(0xFF141920),
              child: innerView,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _closeScanner,
            icon: const Icon(Icons.visibility_off_rounded, size: 18),
            label: const Text('Tutup Kamera Scan'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cleanPin = widget.pin.trim().isEmpty ? 'TAU000001' : widget.pin.trim().toUpperCase();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Barcode / QR PIN tau'),
        actions: [
          if (_scannerExpanded && _permissionGranted && _scannerController != null)
            IconButton(
              icon: Icon(_torchOn ? Icons.flash_off_rounded : Icons.flash_on_rounded),
              tooltip: 'Senter Kamera',
              onPressed: () async {
                try {
                  await _scannerController?.toggleTorch();
                  if (mounted) {
                    setState(() => _torchOn = !_torchOn);
                  }
                } catch (_) {}
              },
            ),
          IconButton(
            icon: const Icon(Icons.keyboard_rounded),
            tooltip: 'Input PIN Manual',
            onPressed: _showManualPinDialog,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. Bagian Atas: Info Profil & PIN
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Text(
                    widget.displayName,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'PIN: $cleanPin',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0098DA),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          // 2. Bagian Tengah: QR / Barcode PIN & Tombol Buka Scan
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(10),
                    child: QrImageView(
                      data: 'TAU_PIN:$cleanPin',
                      size: 168,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'TAU_PIN:$cleanPin',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildScannerPanel(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          // 3. Bagian Bawah: Aksi Input PIN Manual
          OutlinedButton.icon(
            onPressed: _showManualPinDialog,
            icon: const Icon(Icons.edit_rounded),
            label: const Text('Tambah Kontak via Ketik PIN Manual'),
          ),
        ],
      ),
    );
  }
}
