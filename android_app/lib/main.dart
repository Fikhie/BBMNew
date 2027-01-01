import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'services/tau_notification_service.dart';
import 'services/theme_service.dart';

final ThemeService appThemeService = ThemeService();
final GlobalKey<NavigatorState> tauNavigatorKey = GlobalKey<NavigatorState>();
final StreamController<String> tauNotificationTapCtrl =
    StreamController<String>.broadcast();

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
    };

    String? initError;
    try {
      await Firebase.initializeApp().timeout(const Duration(seconds: 10));
    } catch (e) {
      initError = e.toString();
    }

    try {
      await TauNotificationService.instance
          .init(
            onSelectNotification: (payload) {
              if (payload != null && payload.trim().isNotEmpty) {
                tauNotificationTapCtrl.add(payload.trim());
              }
            },
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}

    runApp(TauClassicApp(initError: initError));

    try {
      await appThemeService.loadTheme().timeout(const Duration(seconds: 6));
    } catch (_) {}
  }, (Object error, StackTrace stack) {});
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
          builder: (context, child) {
            return MaterialUiCompatibilityBridge(child: child!);
          },
          navigatorKey: tauNavigatorKey,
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
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Gagal menginisialisasi Firebase',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            initError!,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: () {
                              Navigator.of(context).pushReplacement(
                                MaterialPageRoute(builder: (_) => const AuthScreen()),
                              );
                            },
                            child: const Text('Lanjut ke Layar Masuk'),
                          ),
                        ],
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
