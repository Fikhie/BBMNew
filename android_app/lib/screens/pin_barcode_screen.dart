import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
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
  late final MobileScannerController _scannerController;

  bool _isSubmitting = false;
  bool _permissionGranted = false;
  bool _checkingPermission = true;
  String? _cameraError;
  String? _lastScannedPin;
  DateTime? _lastScanTime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scannerController = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      torchEnabled: false,
      autoStart: false,
    );
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_permissionGranted) return;
    if (state == AppLifecycleState.resumed) {
      _startScannerSafely();
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _scannerController.stop().catchError((_) {});
    }
  }

  Future<void> _startScannerSafely() async {
    try {
      await _scannerController.start();
      if (mounted) {
        setState(() {
          _cameraError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _cameraError = 'Kamera tidak dapat dimulai: $e';
        });
      }
    }
  }

  Future<void> _initCamera() async {
    setState(() {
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
        await _startScannerSafely();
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

    final match = RegExp(r'TAU[A-Z0-9]{4,12}', caseSensitive: false).firstMatch(text.toUpperCase());
    if (match != null) {
      return match.group(0)!.toUpperCase();
    }

    return text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_isSubmitting || !_permissionGranted) return;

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

    setState(() => _isSubmitting = true);
    try {
      final statusRes = await _chatService.addContactByPin(pin);
      if (!mounted) return;
      final msg = statusRes == 'accepted'
          ? 'Kontak PIN $pin sudah berteman.'
          : 'Permintaan PIN $pin dikirim — menunggu konfirmasi.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
      Navigator.pop(context, pin);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memproses PIN ($pin): $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _showManualPinDialog() async {
    final ctrl = TextEditingController();
    final pinResult = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Input PIN Manual'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          maxLength: 12,
          decoration: const InputDecoration(
            hintText: 'Contoh: TAU987654',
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
    final cleanPin = _extractPin(pinResult);
    if (cleanPin.isEmpty) return;

    setState(() => _isSubmitting = true);
    try {
      final statusRes = await _chatService.addContactByPin(cleanPin);
      if (!mounted) return;
      final msg = statusRes == 'accepted'
          ? 'Kontak PIN $cleanPin sudah berteman.'
          : 'Permintaan PIN $cleanPin dikirim — menunggu konfirmasi.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
      Navigator.pop(context, cleanPin);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menambah kontak: $e'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scannerController.dispose();
    super.dispose();
  }

  Widget _buildScannerBox() {
    if (_checkingPermission) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 10),
            Text('Menyiapkan kamera pemindai...'),
          ],
        ),
      );
    }

    if (!_permissionGranted || _cameraError != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.no_photography_rounded, size: 42, color: Colors.redAccent),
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
                  onPressed: _initCamera,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Coba Lagi'),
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
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: _scannerController,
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
                      'Error kamera: ${error.errorCode.name}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: _startScannerSafely,
                      child: const Text('Mulai Ulang Kamera'),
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

  @override
  Widget build(BuildContext context) {
    final cleanPin = widget.pin.trim().isEmpty ? 'TAU000001' : widget.pin.trim();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Barcode / QR PIN tau'),
        actions: [
          if (_permissionGranted)
            IconButton(
              icon: const Icon(Icons.flash_on_rounded),
              tooltip: 'Senter Kamera',
              onPressed: () => _scannerController.toggleTorch().catchError((_) {}),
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
                  const SizedBox(height: 14),
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      'TAU_PIN:$cleanPin',
                      style: const TextStyle(
                        color: Colors.black87,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Scan QR / Barcode PIN Kontak',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 250,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                color: const Color(0xFF141920),
                child: _buildScannerBox(),
              ),
            ),
          ),
          const SizedBox(height: 10),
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
