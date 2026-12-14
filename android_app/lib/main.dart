import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'services/theme_service.dart';

final ThemeService appThemeService = ThemeService();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await appThemeService.loadTheme();
  runApp(const TauClassicApp());
}

class TauClassicApp extends StatelessWidget {
  const TauClassicApp({super.key});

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
          home: StreamBuilder<User?>(
            stream: FirebaseAuth.instance.authStateChanges(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasData && snapshot.data != null) {
                appThemeService.loadTheme();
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
