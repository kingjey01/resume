import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/backup_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Sécurité du compte : e-mail facultatif, code de récupération personnel et
/// sauvegarde chiffrée de l'espace personnel.
class AccountSecurityScreen extends StatefulWidget {
  const AccountSecurityScreen({super.key});

  @override
  State<AccountSecurityScreen> createState() => _AccountSecurityScreenState();
}

class _AccountSecurityScreenState extends State<AccountSecurityScreen> {
  final ApiService _api = ApiService();
  final BackupService _backup = BackupService();
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  String? _publicId;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    try {
      final profil = await _api.getUserProfile();
      setState(() {
        _publicId = profil['profile']?['public_id']?.toString();
        _emailCtrl.text = profil['email']?.toString() ?? '';
        _loading = false;
      });
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  Future<void> _enregistrerEmail() async {
    setState(() => _busy = true);
    try {
      await _api.updateProfile({'email': _emailCtrl.text.trim()});
      _message('Adresse e-mail enregistrée');
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _genererCode() async {
    setState(() => _busy = true);
    try {
      final reponse = await _api.generateRecoveryCode();
      final code = reponse['recovery_code']?.toString() ?? '';
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Code de récupération'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Notez ce code hors de l’application. Il ne sera plus affiché '
                'et permet de restaurer votre compte sur un nouveau téléphone.',
              ),
              const SizedBox(height: 16),
              SelectableText(
                code,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Tout nouveau code invalide le précédent.',
                style: TextStyle(fontSize: 12, color: AppTheme.textLight),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                Navigator.pop(ctx);
                _message('Code copié');
              },
              child: const Text('Copier'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('J’ai noté'),
            ),
          ],
        ),
      );
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sauvegarder() async {
    final code = _codeCtrl.text.trim();
    if (code.length < 12) {
      _message('Saisissez votre code de récupération', erreur: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _backup.sauvegarder(code);
      _message('Sauvegarde chiffrée envoyée');
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restaurer() async {
    final code = _codeCtrl.text.trim();
    if (code.length < 12) {
      _message('Saisissez votre code de récupération', erreur: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final nombre = await _backup.restaurer(code);
      _message('$nombre cours restaurés');
    } catch (e) {
      _message(
        'Restauration impossible : code incorrect ou sauvegarde absente',
        erreur: true,
      );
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
      appBar: AppBar(title: const Text('Sécurité du compte')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.badge_outlined,
                        color: AppTheme.primaryBlue),
                    title: const Text('Identifiant public'),
                    subtitle: Text(_publicId ?? '—'),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Adresse e-mail (facultatif)',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            hintText: 'vous@exemple.com',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _busy ? null : _enregistrerEmail,
                            child: const Text('Enregistrer'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.key_rounded,
                        color: AppTheme.primaryBlue),
                    title: const Text('Code de récupération'),
                    subtitle: const Text(
                        'Génère un code personnel, affiché une seule fois.'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : _genererCode,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Sauvegarde chiffrée',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        const Text(
                          'Vos cours sont chiffrés sur l’appareil avec votre '
                          'code de récupération avant l’envoi. Le serveur ne '
                          'peut pas les lire.',
                          style: TextStyle(
                              fontSize: 12, color: AppTheme.textLight),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _codeCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Code de récupération',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                onPressed: _busy ? null : _sauvegarder,
                                child: const Text('Sauvegarder'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _busy ? null : _restaurer,
                                child: const Text('Restaurer'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
