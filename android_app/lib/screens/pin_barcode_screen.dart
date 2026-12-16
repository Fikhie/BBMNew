import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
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
  bool _scanMode = false;
  bool _savingScan = false;
  String? _lastScannedRaw;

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
            : 'Permintaan PIN $candidatePin dikirim — muncul di kontak dengan status Pending.';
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
                    'Arahkan kamera ke QR / Barcode PIN teman untuk mengirim permintaan (status Pending hingga diterima).',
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
