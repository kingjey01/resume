import 'package:flutter/material.dart';
import 'package:resume_plus_clean/features/app/screens/main_navigation_screen.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Récupération d'un compte sur un nouveau téléphone :
/// identifiant public + code de récupération, puis OTP sur le nouveau numéro.
class AccountRecoveryScreen extends StatefulWidget {
  const AccountRecoveryScreen({super.key});

  @override
  State<AccountRecoveryScreen> createState() => _AccountRecoveryScreenState();
}

class _AccountRecoveryScreenState extends State<AccountRecoveryScreen> {
  final _publicIdCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();
  final ApiService _api = ApiService();

  bool _busy = false;
  String? _token;

  @override
  void dispose() {
    _publicIdCtrl.dispose();
    _codeCtrl.dispose();
    _phoneCtrl.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _verifier() async {
    setState(() => _busy = true);
    try {
      final reponse = await _api.verifyRecovery(
        publicId: _publicIdCtrl.text.trim().toUpperCase(),
        recoveryCode: _codeCtrl.text.trim().toUpperCase(),
      );
      setState(() => _token = reponse['recovery_token']?.toString());
      _message(
          'Code vérifié. Demandez maintenant le SMS sur votre nouveau numéro.');
    } catch (e) {
      _message('Identifiant ou code invalide', erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _demanderOtp() async {
    if (_token == null) {
      _message('Vérifiez d’abord votre code de récupération', erreur: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final reponse = await _api.recoveryRequestOtp(
        token: _token!,
        phone: _phoneCtrl.text.trim(),
      );
      _message('Code envoyé au ${reponse['phone'] ?? _phoneCtrl.text}');
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recuperer() async {
    if (_token == null) {
      _message('Vérifiez d’abord votre code de récupération', erreur: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final reponse = await _api.recoveryRelink(
        token: _token!,
        phone: _phoneCtrl.text.trim(),
        otp: _otpCtrl.text.trim(),
      );
      await StorageService().writeTokens(
        accessToken: reponse['access'] as String,
        refreshToken: reponse['refresh'] as String,
      );
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) =>
              MainNavigationScreen(key: MainNavigationScreen.navKey),
        ),
        (route) => false,
      );
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String texte, {bool erreur = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(texte),
      backgroundColor: erreur ? AppTheme.error : AppTheme.success,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Récupérer mon compte')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Utilisez votre identifiant public et le code de récupération que '
            'vous avez conservé. Un SMS sera envoyé au nouveau numéro.',
            style: TextStyle(color: AppTheme.textLight, height: 1.4),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _publicIdCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Identifiant public (ex. XS45)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _codeCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Code de récupération',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: _busy ? null : _verifier,
            child: const Text('Vérifier mon code'),
          ),
          const Divider(height: 32),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Nouveau numéro de téléphone',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _busy ? null : _demanderOtp,
            child: const Text('Recevoir le code SMS'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _otpCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Code SMS',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: _busy ? null : _recuperer,
            child: const Text('Récupérer mon compte'),
          ),
        ],
      ),
    );
  }
}
