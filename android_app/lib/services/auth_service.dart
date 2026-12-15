import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuthService {
  static const String _keyName = 'tau_user_name';
  static const String _keyEmail = 'tau_user_email';
  static const String _keyPin = 'tau_user_pin';
  static const String _keyStatus = 'tau_user_status';

  // Opsional: isi URL Realtime Database dari Firebase Console jika perlu override manual,
  // misal: 'https://nama-project-default-rtdb.asia-southeast1.firebasedatabase.app'
  static const String customDatabaseUrl = '';

  final FirebaseAuth _auth = FirebaseAuth.instance;

  FirebaseDatabase get _db {
    final override = customDatabaseUrl.trim();
    if (override.isNotEmpty) {
      return FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: override,
      );
    }
    return FirebaseDatabase.instance;
  }

  User? get currentUser => _auth.currentUser;

  String _generatePinFromUid(String uid) {
    const alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
    int hash = 17;
    for (final code in uid.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    final buf = StringBuffer('T');
    int seed = hash == 0 ? 123456789 : hash;
    for (int i = 0; i < 8; i++) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      buf.write(alphabet[seed % alphabet.length]);
    }
    return buf.toString();
  }

  String _formatDbError(Object e) {
    final msg = e.toString();
    if (msg.contains('not found') || msg.contains('404') || msg.contains('Database')) {
      return 'Firebase Realtime Database belum aktif atau URL database belum cocok. Aktifkan Realtime Database di Firebase Console atau isi customDatabaseUrl.';
    }
    return msg;
  }

  Future<String?> registerAccount({
    required String name,
    required String email,
    required String password,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (cleanName.isEmpty) return 'Nama lengkap wajib diisi.';
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) return 'Format email tidak valid.';
    if (cleanPass.length < 6) return 'Password minimal 6 karakter.';

    try {
      final cred = await _auth.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: cleanPass,
      );
      final user = cred.user;
      if (user == null) return 'Akun gagal dibuat.';

      try {
        await user.updateDisplayName(cleanName);
      } catch (_) {}

      final pin = _generatePinFromUid(user.uid);
      const defaultStatus = 'Aktif di tau';

      await _db.ref('users/${user.uid}').set({
        'uid': user.uid,
        'name': cleanName,
        'email': cleanEmail,
        'pin': pin,
        'statusMessage': defaultStatus,
        'photoBase64': '',
        'online': true,
        'updatedAt': ServerValue.timestamp,
      });

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyName, cleanName);
      await prefs.setString(_keyEmail, cleanEmail);
      await prefs.setString(_keyPin, pin);
      await prefs.setString(_keyStatus, defaultStatus);

      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'Gagal mendaftar akun.';
    } catch (e) {
      return 'Terjadi kesalahan saat mendaftar: ${_formatDbError(e)}';
    }
  }

  Future<String?> loginAccount({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (cleanEmail.isEmpty || cleanPass.isEmpty) {
      return 'Email dan password wajib diisi.';
    }

    try {
      final cred = await _auth.signInWithEmailAndPassword(
        email: cleanEmail,
        password: cleanPass,
      );
      final user = cred.user;
      if (user == null) return 'Login gagal.';

      final prefs = await SharedPreferences.getInstance();
      final snap = await _db.ref('users/${user.uid}').get();

      String pin = (prefs.getString(_keyPin) ?? '').trim().toUpperCase();
      if (pin.isEmpty) {
        pin = _generatePinFromUid(user.uid);
      }

      String name = (user.displayName ?? '').trim().isNotEmpty
          ? user.displayName!.trim()
          : cleanEmail.split('@').first;
      String statusMsg = 'Aktif di tau';
      String photoBase64 = '';

      if (snap.exists && snap.value is Map) {
        final data = Map<dynamic, dynamic>.from(snap.value as Map);
        final dbPin = (data['pin'] ?? '').toString().trim().toUpperCase();
        if (dbPin.isNotEmpty) {
          pin = dbPin;
        }
        if ((data['name'] ?? '').toString().trim().isNotEmpty) {
          name = data['name'].toString().trim();
        }
        if ((data['statusMessage'] ?? '').toString().trim().isNotEmpty) {
          statusMsg = data['statusMessage'].toString().trim();
        }
        photoBase64 = (data['photoBase64'] ?? '').toString();
      }

      await _db.ref('users/${user.uid}').update({
        'uid': user.uid,
        'name': name,
        'email': cleanEmail,
        'pin': pin,
        'statusMessage': statusMsg,
        'photoBase64': photoBase64,
        'online': true,
        'updatedAt': ServerValue.timestamp,
      });

      await prefs.setString(_keyName, name);
      await prefs.setString(_keyEmail, cleanEmail);
      await prefs.setString(_keyPin, pin);
      await prefs.setString(_keyStatus, statusMsg);

      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'Email atau password salah.';
    } catch (e) {
      return 'Terjadi kesalahan saat login: ${_formatDbError(e)}';
    }
  }

  Future<void> signOut() async {
    final uid = _auth.currentUser?.uid;
    if (uid != null) {
      try {
        await _db.ref('users/$uid/online').set(false);
      } catch (_) {}
    }
    await _auth.signOut();
  }
}
