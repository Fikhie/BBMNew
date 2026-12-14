import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'services/auth_service.dart';
import 'services/firebase_chat_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();

  final loggedIn = await AuthService.isLoggedIn();
  if (loggedIn) {
    await FirebaseChatService.instance.startForMyPin();
  }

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
