import 'package:flutter/material.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'services/auth_service.dart';
import 'services/socket_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Ganti IP di bawah ini sesuai IPv4 PC / server aktif Anda
  await SocketService.instance.connect('http://192.168.1.17:3000');
  final loggedIn = await AuthService.isLoggedIn();
  runApp(BbmCloneApp(isLoggedIn: loggedIn));
}

class BbmCloneApp extends StatelessWidget {
  final bool isLoggedIn;

  const BbmCloneApp({super.key, required this.isLoggedIn});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'BBM',
      theme: ThemeData.dark(),
      home: isLoggedIn ? const HomeScreen() : const AuthScreen(),
    );
  }
}
