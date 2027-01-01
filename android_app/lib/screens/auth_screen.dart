import 'package:material_ui/material_ui.dart';
import '../services/auth_service.dart';
import 'home_screen.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final AuthService _authService = AuthService();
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
    if (_loading) return;
    setState(() => _loading = true);

    final wasRegister = !_isLoginMode;
    String? errorMsg;

    try {
      if (_isLoginMode) {
        errorMsg = await _authService.loginAccount(
          email: _emailCtrl.text,
          password: _passCtrl.text,
        ).timeout(const Duration(seconds: 25), onTimeout: () {
          return 'Koneksi timeout saat login. Periksa internet atau aturan Firebase.';
        });
      } else {
        errorMsg = await _authService.registerAccount(
          name: _nameCtrl.text,
          email: _emailCtrl.text,
          password: _passCtrl.text,
        ).timeout(const Duration(seconds: 25), onTimeout: () {
          return 'Koneksi timeout saat mendaftar. Periksa koneksi internet dan Firebase Auth/Database.';
        });
      }
    } catch (e) {
      errorMsg = 'Terjadi kesalahan: $e';
    }

    if (!mounted) return;
    setState(() => _loading = false);

    if (errorMsg != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMsg),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          wasRegister
              ? 'Pendaftaran berhasil! Akun tau Anda sudah aktif.'
              : 'Login berhasil! Selamat datang di tau.',
        ),
        backgroundColor: Colors.green.shade700,
        duration: const Duration(seconds: 2),
      ),
    );

    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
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
                  Container(
                    width: 96,
                    height: 96,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Image.asset(
                      'assets/icon/app_icon.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'tau CLASSIC',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'PIN • Barcode/QR • Group • Status • PING',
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
                          onSelected: _loading
                              ? null
                              : (_) => setState(() => _isLoginMode = true),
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
                          onSelected: _loading
                              ? null
                              : (_) => setState(() => _isLoginMode = false),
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
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: const [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Text('Memproses...'),
                              ],
                            )
                          : Text(
                              _isLoginMode ? 'MASUK KE tau' : 'DAFTAR AKUN tau',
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
