import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';

class PinService {
  static const String _pinKey = 'my_bbm_pin_9';
  static const int _pinLength = 9;

  // Menghindari karakter rancu seperti 0, O, 1, I, L
  static const String _alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';

  static String generatePin({int length = _pinLength}) {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (int i = 0; i < length; i++) {
      buffer.write(_alphabet[random.nextInt(_alphabet.length)]);
    }
    return buffer.toString();
  }

  static bool isValidPin(String pin) {
    final clean = pin.trim().toUpperCase();
    if (clean.length != _pinLength) return false;
    final regex = RegExp(r'^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{9}$');
    return regex.hasMatch(clean);
  }

  static Future<String> getOrCreateMyPin() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_pinKey);
    if (existing != null && isValidPin(existing)) {
      return existing;
    }

    final newPin = generatePin();
    await prefs.setString(_pinKey, newPin);
    return newPin;
  }

  static Future<String> resetPin() async {
    final prefs = await SharedPreferences.getInstance();
    final newPin = generatePin();
    await prefs.setString(_pinKey, newPin);
    return newPin;
  }
}