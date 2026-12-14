import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../db/local_db.dart';
import '../services/auth_service.dart';
import '../services/pin_service.dart';

class PinBarcodeScreen extends StatefulWidget {
  final String myPin;
  final String myName;

  const PinBarcodeScreen({
    super.key,
    required this.myPin,
    required this.myName,
  });

  @override
  State<PinBarcodeScreen> createState() => _PinBarcodeScreenState();
}

class _PinBarcodeScreenState extends State<PinBarcodeScreen> {
  bool _scanMode = false;
  bool _handledScan = false;

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    if (_handledScan) return;
    for (final barcode in capture.barcodes) {
      final raw = (barcode.rawValue ?? '').trim().toUpperCase();
      final match = RegExp(r'[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{9}').firstMatch(raw);
      final candidatePin = match?.group(0) ?? raw;

      if (PinService.isValidPin(candidatePin)) {
        _handledScan = true;
        final remoteName = await AuthService.lookupContactNameByPin(candidatePin);
        await LocalDb.instance.upsertContact(
          pin: candidatePin,
          name: remoteName ?? 'PIN $candidatePin',
          statusMsg: 'Ditambahkan via Barcode',
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Kontak PIN $candidatePin berhasil ditambahkan!')),
        );
        Navigator.pop(context, true);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                _handledScan = false;
              });
            },
            icon: Icon(
              _scanMode ? Icons.qr_code_2 : Icons.qr_code_scanner,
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
                  child: MobileScanner(
                    onDetect: _onBarcodeDetected,
                  ),
                ),
                Container(
                  width: double.infinity,
                  color: const Color(0xFF1E232B),
                  padding: const EdgeInsets.all(14),
                  child: const Text(
                    'Arahkan kamera ke Barcode / QR PIN 9 karakter milik teman.',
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
                      widget.myName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'PIN: ${widget.myPin}',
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
                        data: widget.myPin,
                        version: QrVersions.auto,
                        size: 220,
                      ),
                    ),
                    const SizedBox(height: 18),
                    ElevatedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: widget.myPin));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('PIN disalin ke clipboard')),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0098DA),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.copy),
                      label: const Text('Salin PIN 9 Digit'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
