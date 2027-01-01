import 'package:material_ui/material_ui.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeService extends ChangeNotifier {
  static const String _prefKey = 'tau_is_dark_mode';

  bool _isDarkMode = true;
  bool get isDarkMode => _isDarkMode;
  ThemeMode get themeMode => _isDarkMode ? ThemeMode.dark : ThemeMode.light;

  ThemeData get darkTheme => ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF12161C),
        primaryColor: const Color(0xFF0098DA),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF0098DA),
          secondary: Color(0xFFF27624),
          surface: Color(0xFF1A2028),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF181E27),
          foregroundColor: Colors.white,
          elevation: 0.5,
        ),
        cardColor: const Color(0xFF1C222B),
        dividerColor: Colors.white12,
      );

  ThemeData get lightTheme => ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF3F6FA),
        primaryColor: const Color(0xFF0077B6),
        colorScheme: const ColorScheme.light(
          primary: Color(0xFF0077B6),
          secondary: Color(0xFFF27624),
          surface: Colors.white,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF12161C),
          elevation: 0.5,
        ),
        cardColor: Colors.white,
        dividerColor: Colors.black12,
      );

  Future<void> loadTheme() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _isDarkMode = prefs.getBool(_prefKey) ?? true;
      notifyListeners();

      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        final snap = await FirebaseDatabase.instance
            .ref('users/$uid/isDarkMode')
            .get()
            .timeout(const Duration(seconds: 6));
        if (snap.exists && snap.value is bool) {
          _isDarkMode = snap.value as bool;
          await prefs.setBool(_prefKey, _isDarkMode);
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> setDarkMode(bool value) async {
    if (_isDarkMode == value) return;
    _isDarkMode = value;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, _isDarkMode);
    } catch (_) {}

    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        await FirebaseDatabase.instance.ref('users/$uid').update({
          'isDarkMode': _isDarkMode,
        });
      }
    } catch (_) {}
  }

  Future<void> toggleTheme() => setDarkMode(!_isDarkMode);
}
