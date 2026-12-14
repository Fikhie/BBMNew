import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'services/theme_service.dart';

final ThemeService appThemeService = ThemeService();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String? initError;
  try {
    await Firebase.initializeApp();
  } catch (e) {
    initError = e.toString();
  }

  try {
    await appThemeService.loadTheme();
  } catch (_) {}

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };

  runApp(TauClassicApp(initError: initError));
}

class TauClassicApp extends StatelessWidget {
  final String? initError;

  const TauClassicApp({super.key, this.initError});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: appThemeService,
      builder: (context, _) {
        return MaterialApp(
          title: 'tau',
          debugShowCheckedModeBanner: false,
          theme: appThemeService.lightTheme,
          darkTheme: appThemeService.darkTheme,
          themeMode: appThemeService.themeMode,
          home: initError != null
              ? Scaffold(
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Gagal menginisialisasi Firebase:\n$initError',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                )
              : StreamBuilder<User?>(
                  stream: FirebaseAuth.instance.authStateChanges(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Scaffold(
                        body: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (snapshot.hasError) {
                      return const AuthScreen();
                    }
                    if (snapshot.hasData && snapshot.data != null) {
                      return const HomeScreen();
                    }
                    return const AuthScreen();
                  },
                ),
        );
      },
    );
  }
}
