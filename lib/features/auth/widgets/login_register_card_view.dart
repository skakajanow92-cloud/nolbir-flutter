import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../application/auth_providers.dart';

/// Temel Giriş/Kayıt formu.
///
/// Kayıt akışı 2 adımdır:
///  1) E-posta gir → "Doğrulama Kodu Gönder" → backend email'e 6 haneli kod gönderir
///  2) Kod + şifre (+ opsiyonel alanlar) → "Kayıt Ol" → A1 otomatik açılır, oturum başlar
class LoginRegisterCardView extends ConsumerStatefulWidget {
  const LoginRegisterCardView({super.key});

  @override
  ConsumerState<LoginRegisterCardView> createState() =>
      _LoginRegisterCardViewState();
}

class _LoginRegisterCardViewState extends ConsumerState<LoginRegisterCardView> {
  static const accent = Color(0xFF3D4F63);
  static const _base = Color(0xFF0D1013);
  static const _baseEnd = Color(0xFF151A1F);

  final _formKey = GlobalKey<FormState>();
  bool _isRegisterMode = false;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  bool _isSendingCode = false;
  bool _codeSent = false;
  String? _errorMessage;

  final _identifierController = TextEditingController();
  final _loginPasswordController = TextEditingController();
  final _emailController = TextEditingController();
  final _userNameController = TextEditingController();
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordConfirmController = TextEditingController();

  @override
  void dispose() {
    _identifierController.dispose();
    _loginPasswordController.dispose();
    _emailController.dispose();
    _userNameController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    _passwordConfirmController.dispose();
    super.dispose();
  }

  void _toggleMode() => setState(() {
    _isRegisterMode = !_isRegisterMode;
    _codeSent = false;
    _errorMessage = null;
  });

  Future<void> _sendCode() async {
    if (_isSendingCode) return;
    final email = _emailController.text.trim();
    if (_validateEmail(email) != null) {
      setState(() => _errorMessage = "Geçerli bir e-posta girin");
      return;
    }
    setState(() {
      _isSendingCode = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(isUserProvider.notifier)
          .requestRegistrationCode(email: email);
      if (!mounted) return;
      setState(() => _codeSent = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isSendingCode = false);
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (!_formKey.currentState!.validate()) return;

    if (_isRegisterMode && !_codeSent) {
      setState(() => _errorMessage = "Önce e-posta doğrulama kodu isteyin");
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final notifier = ref.read(isUserProvider.notifier);
    try {
      if (_isRegisterMode) {
        await notifier.register(
          email: _emailController.text.trim(),
          userName: _userNameController.text.trim(),
          code: _codeController.text.trim(),
          password: _passwordController.text,
        );
      } else {
        await notifier.login(
          identifier: _identifierController.text.trim(),
          password: _loginPasswordController.text,
        );
      }
      // Başarılıysa isUserProvider true oldu -> ProfileTab normal akışa geçer
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return SizedBox(
      width: size.width,
      height: size.height,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.lock_outline, color: accent, size: 40),
                    const SizedBox(height: 12),
                    Text(
                      _isRegisterMode ? "Hesap Oluştur" : "Giriş Yap",
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 28),
                    if (_isRegisterMode)
                      ..._registerFields()
                    else
                      ..._loginFields(),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.error_outline,
                              color: Colors.redAccent,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: const TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    // Kayıt modunda kod gönderilmeden "Kayıt Ol" butonu gösterilmez.
                    if (!_isRegisterMode || _codeSent)
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _isSubmitting ? null : _submit,
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                  color: Colors.white,
                                ),
                              )
                            : Text(_isRegisterMode ? "Kayıt Ol" : "Giriş Yap"),
                      ),
                    const SizedBox(height: 14),
                    TextButton(
                      onPressed: _isSubmitting ? null : _toggleMode,
                      child: Text(
                        _isRegisterMode
                            ? "Zaten hesabın var mı? Giriş Yap"
                            : "Hesabın yok mu? Kayıt Ol",
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _loginFields() {
    return [
      _field(
        controller: _identifierController,
        label: "T.C. Kimlik No / E-posta / Telefon",
        icon: Icons.person_outline,
        validator: (v) =>
            (v == null || v.trim().isEmpty) ? "Bu alan zorunlu" : null,
      ),
      const SizedBox(height: 14),
      _field(
        controller: _loginPasswordController,
        label: "Şifre",
        icon: Icons.lock_outline,
        obscure: _obscurePassword,
        toggleObscure: () =>
            setState(() => _obscurePassword = !_obscurePassword),
        validator: (v) => (v == null || v.isEmpty) ? "Şifre zorunlu" : null,
      ),
    ];
  }

  List<Widget> _registerFields() {
    return [
      _field(
        controller: _emailController,
        label: "E-posta",
        icon: Icons.alternate_email,
        keyboardType: TextInputType.emailAddress,
        validator: _validateEmail,
      ),
      if (!_codeSent) ...[
        const SizedBox(height: 14),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _isSendingCode ? null : _sendCode,
          child: _isSendingCode
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: Colors.white,
                  ),
                )
              : const Text("Doğrulama Kodu Gönder"),
        ),
      ] else ...[
        const SizedBox(height: 14),
        _field(
          controller: _codeController,
          label: "6 Haneli Kod",
          icon: Icons.verified_outlined,
          keyboardType: TextInputType.number,
          maxLength: 6,
          validator: (v) =>
              (v == null || v.trim().length != 6) ? "6 haneli kod girin" : null,
        ),
        const SizedBox(height: 14),
        _field(
          controller: _userNameController,
          label: "Kullanici Adini Gir",
          icon: Icons.person,
          maxLength: 20,
        ),
        const SizedBox(height: 14),
        _field(
          controller: _passwordController,
          label: "Şifre",
          icon: Icons.lock_outline,
          obscure: _obscurePassword,
          toggleObscure: () =>
              setState(() => _obscurePassword = !_obscurePassword),
          validator: (v) =>
              (v == null || v.length < 8) ? "En az 8 karakter olmalı" : null,
        ),
        const SizedBox(height: 14),
        _field(
          controller: _passwordConfirmController,
          label: "Şifre Tekrar",
          icon: Icons.lock_outline,
          obscure: _obscurePassword,
          validator: (v) =>
              v != _passwordController.text ? "Şifreler eşleşmiyor" : null,
        ),
      ],
    ];
  }

  String? _validateEmail(String? v) {
    if (v == null || v.trim().isEmpty) return "E-posta zorunlu";
    final regex = RegExp(r'^[\w\.\-]+@[\w\-]+\.[\w\.\-]+$');
    if (!regex.hasMatch(v.trim())) return "Geçerli bir e-posta gir";
    return null;
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? Function(String?)? validator,
    bool obscure = false,
    VoidCallback? toggleObscure,
    TextInputType? keyboardType,
    int? maxLength,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      maxLength: maxLength,
      validator: validator,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        counterText: "",
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white54),
        prefixIcon: Icon(icon, color: Colors.white54, size: 20),
        suffixIcon: toggleObscure != null
            ? IconButton(
                icon: Icon(
                  obscure
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: Colors.white38,
                  size: 20,
                ),
                onPressed: toggleObscure,
              )
            : null,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Colors.white24),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: accent),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Colors.redAccent),
        ),
      ),
    );
  }
}
