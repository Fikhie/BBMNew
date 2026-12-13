import 'package:flutter/material.dart';
import 'screens/home_screen.dart';
import 'services/socket_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BbmCloneApp());
  // Ganti IP di bawah ini sesuai hasil ipconfig di PC Anda
  _initSocketConnection('http://192.168.1.17:3000');
}

Future<void> _initSocketConnection(String url) async {
  try {
    await SocketService.instance.connect(url);
  } catch (e) {
    debugPrint('Socket initial connection error: $e');
  }
}

class BbmCloneApp extends StatelessWidget {
  const BbmCloneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'BBM Lokal',
      home: HomeScreen(),
    );
  }
}
