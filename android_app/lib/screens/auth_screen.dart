import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/firebase_chat_service.dart';
import 'home_screen.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isLoginMode = true;
  bool _loading = false;

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _loading = true);
    String? errorMsg;

    if (_isLoginMode) {
      errorMsg = await AuthService.loginAccount(
        email: _emailCtrl.text,
        password: _passCtrl.text,
      );
    } else {
      errorMsg = await AuthService.registerAccount(
        name: _nameCtrl.text,
        email: _emailCtrl.text,
        password: _passCtrl.text,
      );
    }

    if (errorMsg == null) {
      await FirebaseChatService.instance.startForMyPin();
    }

    if (!mounted) return;
    setState(() => _loading = false);

    if (errorMsg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMsg)),
      );
      return;
    }

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF14171C),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF1E232B),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF343B46)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/icon/app_icon.png',
                    width: 78,
                    height: 78,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'BBM CLASSIC FIREBASE',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'PIN 9 Digit • Status D/R • PING',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  const SizedBox(height: 18),

                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('LOGIN')),
                          selected: _isLoginMode,
                          selectedColor: const Color(0xFF0098DA),
                          labelStyle: TextStyle(
                            color: _isLoginMode ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.bold,
                          ),
                          backgroundColor: const Color(0xFF2A303B),
                          onSelected: (_) => setState(() => _isLoginMode = true),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('DAFTAR')),
                          selected: !_isLoginMode,
                          selectedColor: const Color(0xFF0098DA),
                          labelStyle: TextStyle(
                            color: !_isLoginMode ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.bold,
                          ),
                          backgroundColor: const Color(0xFF2A303B),
                          onSelected: (_) => setState(() => _isLoginMode = false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (!_isLoginMode) ...[
                    TextField(
                      controller: _nameCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Nama Lengkap',
                        labelStyle: TextStyle(color: Colors.white70),
                        prefixIcon: Icon(Icons.person, color: Colors.lightBlueAccent),
                        filled: true,
                        fillColor: Color(0xFF14171C),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      hintText: 'Contoh: nama@email.com',
                      hintStyle: TextStyle(color: Colors.white38),
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixIcon: Icon(Icons.email, color: Colors.lightBlueAccent),
                      filled: true,
                      fillColor: Color(0xFF14171C),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  TextField(
                    controller: _passCtrl,
                    obscureText: true,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixIcon: Icon(Icons.lock, color: Colors.lightBlueAccent),
                      filled: true,
                      fillColor: Color(0xFF14171C),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 20),

                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton(
                      onPressed: _loading ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0098DA),
                        foregroundColor: Colors.white,
                      ),
                      child: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              _isLoginMode ? 'MASUK KE BBM' : 'DAFTAR & BUAT PIN',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
