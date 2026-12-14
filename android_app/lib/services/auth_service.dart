import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pin_service.dart';

class AuthService {
  static const String _keyName = 'bbm_user_name';
  static const String _keyEmail = 'bbm_user_email';
  static const String _keyPersonalMsg = 'bbm_personal_msg';

  static FirebaseAuth get _auth => FirebaseAuth.instance;
  static DatabaseReference get _db => FirebaseDatabase.instance.ref();

  static Future<bool> isLoggedIn() async {
    return _auth.currentUser != null;
  }

  static Future<String?> registerAccount({
    required String name,
    required String email,
    required String password,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (cleanName.isEmpty) {
      return 'Nama wajib diisi.';
    }
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return 'Email tidak valid.';
    }
    if (cleanPass.length < 6) {
      return 'Password minimal 6 karakter untuk Firebase.';
    }

    try {
      final cred = await _auth.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: cleanPass,
      );
      final uid = cred.user!.uid;
      await cred.user!.updateDisplayName(cleanName);

      final pin = await PinService.getOrCreateMyPin();
      const defaultStatus = 'Available - BBM Classic';

      await _db.child('users/$uid').set({
        'uid': uid,
        'name': cleanName,
        'email': cleanEmail,
        'pin': pin,
        'statusMsg': defaultStatus,
        'online': true,
        'updatedAt': ServerValue.timestamp,
      });

      await _db.child('pin_directory/$pin').set({
        'uid': uid,
        'name': cleanName,
        'pin': pin,
        'statusMsg': defaultStatus,
      });

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyName, cleanName);
      await prefs.setString(_keyEmail, cleanEmail);
      await prefs.setString(_keyPersonalMsg, defaultStatus);
      await PinService.saveLocalPin(pin);

      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'Gagal mendaftar ke Firebase.';
    } catch (e) {
      return 'Terjadi kesalahan saat mendaftar: $e';
    }
  }

  static Future<String?> loginAccount({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (cleanEmail.isEmpty || cleanPass.isEmpty) {
      return 'Email dan Password wajib diisi.';
    }

    try {
      final cred = await _auth.signInWithEmailAndPassword(
        email: cleanEmail,
        password: cleanPass,
      );
      final uid = cred.user!.uid;

      final snap = await _db.child('users/$uid').get();
      String name = cred.user!.displayName?.trim().isNotEmpty == true
          ? cred.user!.displayName!.trim()
          : cleanEmail.split('@').first;
      String statusMsg = 'Available - BBM Classic';
      String pin = await PinService.getOrCreateMyPin();

      if (snap.exists && snap.value is Map) {
        final data = Map<String, dynamic>.from(snap.value as Map);
        if ((data['name'] ?? '').toString().trim().isNotEmpty) {
          name = data['name'].toString().trim();
        }
        if ((data['statusMsg'] ?? '').toString().trim().isNotEmpty) {
          statusMsg = data['statusMsg'].toString().trim();
        }
        final remotePin = (data['pin'] ?? '').toString().trim().toUpperCase();
        if (PinService.isValidPin(remotePin)) {
          pin = remotePin;
        }
      }

      await _db.child('users/$uid').update({
        'uid': uid,
        'name': name,
        'email': cleanEmail,
        'pin': pin,
        'statusMsg': statusMsg,
        'online': true,
        'updatedAt': ServerValue.timestamp,
      });

      await _db.child('pin_directory/$pin').set({
        'uid': uid,
        'name': name,
        'pin': pin,
        'statusMsg': statusMsg,
      });

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyName, name);
      await prefs.setString(_keyEmail, cleanEmail);
      await prefs.setString(_keyPersonalMsg, statusMsg);
      await PinService.saveLocalPin(pin);

      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'Email atau Password salah.';
    } catch (e) {
      return 'Terjadi kesalahan saat login: $e';
    }
  }

  static Future<void> logout() async {
    final uid = _auth.currentUser?.uid;
    if (uid != null) {
      try {
        await _db.child('users/$uid/online').set(false);
      } catch (_) {}
    }
    await _auth.signOut();
  }

  static Future<Map<String, String>> getProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final user = _auth.currentUser;
    final pin = await PinService.getOrCreateMyPin();

    return {
      'name': user?.displayName?.trim().isNotEmpty == true
          ? user!.displayName!.trim()
          : (prefs.getString(_keyName) ?? 'BBM User'),
      'email': user?.email ?? (prefs.getString(_keyEmail) ?? '-'),
      'pin': pin,
      'statusMsg': prefs.getString(_keyPersonalMsg) ?? 'Available - BBM Classic',
    };
  }

  static Future<void> updateStatusMsg(String msg) async {
    final cleanMsg = msg.trim();
    if (cleanMsg.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPersonalMsg, cleanMsg);

    final pin = await PinService.getOrCreateMyPin();
    final uid = _auth.currentUser?.uid;

    if (uid != null) {
      await _db.child('users/$uid/statusMsg').set(cleanMsg);
    }
    await _db.child('pin_directory/$pin/statusMsg').set(cleanMsg);
  }

  static Future<String?> lookupContactNameByPin(String pin) async {
    final cleanPin = pin.trim().toUpperCase();
    if (!PinService.isValidPin(cleanPin)) return null;
    try {
      final snap = await _db.child('pin_directory/$cleanPin').get();
      if (snap.exists && snap.value is Map) {
        final map = Map<String, dynamic>.from(snap.value as Map);
        final name = (map['name'] ?? '').toString().trim();
        if (name.isNotEmpty) return name;
      }
    } catch (_) {}
    return null;
  }
}
