import 'package:shared_preferences/shared_preferences.dart';
import 'pin_service.dart';

class AuthService {
  static const String _keyName = 'bbm_user_name';
  static const String _keyPhone = 'bbm_user_phone';
  static const String _keyPassword = 'bbm_user_password';
  static const String _keyLoggedIn = 'bbm_is_logged_in';
  static const String _keyPersonalMsg = 'bbm_personal_msg';

  static Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyLoggedIn) ?? false;
  }

  static Future<bool> hasRegisteredAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final phone = prefs.getString(_keyPhone);
    final pass = prefs.getString(_keyPassword);
    return phone != null && phone.isNotEmpty && pass != null && pass.isNotEmpty;
  }

  static String normalizePhone(String raw) {
    return raw.replaceAll(RegExp(r'[^0-9+]'), '').trim();
  }

  static Future<String?> registerAccount({
    required String name,
    required String phone,
    required String password,
  }) async {
    final cleanName = name.trim();
    final cleanPhone = normalizePhone(phone);
    final cleanPass = password.trim();

    if (cleanName.isEmpty) {
      return 'Nama wajib diisi.';
    }
    if (cleanPhone.length < 7) {
      return 'No HP tidak valid.';
    }
    if (cleanPass.length < 4) {
      return 'Password minimal 4 karakter.';
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyName, cleanName);
    await prefs.setString(_keyPhone, cleanPhone);
    await prefs.setString(_keyPassword, cleanPass);
    await prefs.setBool(_keyLoggedIn, true);
    if ((prefs.getString(_keyPersonalMsg) ?? '').isEmpty) {
      await prefs.setString(_keyPersonalMsg, 'Available - BBM Lokal');
    }
    await PinService.getOrCreateMyPin();
    return null;
  }

  static Future<String?> loginAccount({
    required String phone,
    required String password,
  }) async {
    final cleanPhone = normalizePhone(phone);
    final cleanPass = password.trim();

    if (cleanPhone.isEmpty || cleanPass.isEmpty) {
      return 'No HP dan Password wajib diisi.';
    }

    final prefs = await SharedPreferences.getInstance();
    final savedPhone = prefs.getString(_keyPhone) ?? '';
    final savedPass = prefs.getString(_keyPassword) ?? '';

    if (savedPhone.isEmpty || savedPass.isEmpty) {
      return 'Akun belum terdaftar. Silakan Daftar terlebih dahulu.';
    }

    if (cleanPhone != savedPhone || cleanPass != savedPass) {
      return 'No HP atau Password salah.';
    }

    await prefs.setBool(_keyLoggedIn, true);
    await PinService.getOrCreateMyPin();
    return null;
  }

  static Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyLoggedIn, false);
  }

  static Future<Map<String, String>> getProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await PinService.getOrCreateMyPin();
    return {
      'name': prefs.getString(_keyName) ?? 'BBM User',
      'phone': prefs.getString(_keyPhone) ?? '-',
      'pin': pin,
      'statusMsg': prefs.getString(_keyPersonalMsg) ?? 'Available - BBM Lokal',
    };
  }

  static Future<void> updateStatusMsg(String msg) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPersonalMsg, msg.trim());
  }
}
