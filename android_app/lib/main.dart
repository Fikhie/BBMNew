import 'package:flutter/material.dart';
import 'screens/home_screen.dart';
import 'services/socket_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Ganti IP di bawah ini sesuai hasil ipconfig di PC Anda
  await SocketService.instance.connect('http://192.168.1.17:3000');
  runApp(const BbmCloneApp());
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