import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/backup_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_key_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_content_service.dart';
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
  final E2eeKeyService _e2ee = E2eeKeyService();
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _e2eeActive = false;
  bool _e2eeLocal = false;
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
      try {
        final actif = await _e2ee.estActiveSurServeur();
        final local = await _e2ee.aUneCleLocale();
        if (mounted) {
          setState(() {
            _e2eeActive = actif;
            _e2eeLocal = local;
          });
        }
      } catch (_) {}
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  Future<void> _activerE2ee() async {
    if (_e2eeActive) {
      _message(
        'La rotation de clé n’est pas disponible dans cette version.',
        erreur: true,
      );
      return;
    }
    if (_codeCtrl.text.trim().length < 32) {
      _message('Générez et saisissez d’abord votre code de récupération',
          erreur: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _e2ee.activer(_codeCtrl.text.trim());
      setState(() {
        _e2eeActive = true;
        _e2eeLocal = true;
      });
      _message('Chiffrement de bout en bout activé');
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rotationCle() async {
    final code = _codeCtrl.text.trim();
    if (code.length < 12) {
      _message('Saisissez votre code de récupération pour la rotation',
          erreur: true);
      return;
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rotation de la clé'),
        content: const Text(
          'La clé maîtresse sera remplacée et tous vos contenus chiffrés '
          'seront ré-emballés. Conservez votre code de récupération : il '
          'reste nécessaire pour déverrouiller la nouvelle clé.\n\n'
          'Cette opération est irréversible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Faire tourner la clé'),
          ),
        ],
      ),
    );
    if (confirme != true) return;

    setState(() => _busy = true);
    try {
      final contenu = E2eeContentService();
      await contenu.sync();
      await _e2ee.rotationComplete(code);
      await contenu.sync();
      setState(() {
        _e2eeActive = true;
        _e2eeLocal = true;
      });
      _message('Clé tournée et contenus ré-emballés');
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deverrouillerE2ee() async {
    if (_codeCtrl.text.trim().isEmpty) {
      _message('Saisissez votre code de récupération', erreur: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final ok = await _e2ee.deverrouiller(_codeCtrl.text.trim());
      if (ok) {
        setState(() => _e2eeLocal = true);
        _message('Clé déverrouillée sur cet appareil');
      } else {
        _message('Aucune clé E2EE publiée pour ce compte', erreur: true);
      }
    } catch (e) {
      _message('Code incorrect ou clé altérée', erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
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
    if (!_e2eeLocal) {
      if (code.length < 12) {
        _message('Déverrouillez le chiffrement avec votre code de récupération',
            erreur: true);
        return;
      }
    }
    setState(() => _busy = true);
    try {
      if (!_e2eeLocal) {
        final dejaActive = await _e2ee.estActiveSurServeur();
        if (dejaActive) {
          final ok = await _e2ee.deverrouiller(code);
          if (!ok) {
            throw ApiException(
              'Aucune enveloppe de clé trouvée pour ce compte.',
              type: ApiExceptionType.server,
            );
          }
        } else {
          // Première sauvegarde : créer l'enveloppe UMK avec ce code.
          await _e2ee.activer(code);
          setState(() => _e2eeActive = true);
        }
        setState(() => _e2eeLocal = true);
      }
      await _backup.sauvegarder();
      _message('Sauvegarde chiffrée envoyée');
    } catch (e) {
      _message(ApiService.getErrorMessage(e), erreur: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restaurer() async {
    final code = _codeCtrl.text.trim();
    if (!_e2eeLocal && code.length < 12) {
      _message('Saisissez votre code de récupération', erreur: true);
      return;
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restaurer la sauvegarde'),
        content: const Text(
          'La restauration peut remplacer les cours locaux portant le même '
          'identifiant. Continuer ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Restaurer'),
          ),
        ],
      ),
    );
    if (confirme != true) return;

    setState(() => _busy = true);
    try {
      final nombre = await _backup.restaurer(code: code);
      setState(() => _e2eeLocal = true);
      _message('$nombre cours restaurés');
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
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.enhanced_encryption_outlined,
                                color: AppTheme.primaryBlue),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text('Chiffrement de bout en bout',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            Chip(
                              label: Text(
                                _e2eeActive ? 'Actif' : 'Inactif',
                                style: const TextStyle(fontSize: 11),
                              ),
                              backgroundColor: _e2eeActive
                                  ? AppTheme.success.withOpacity(0.12)
                                  : Colors.grey.withOpacity(0.15),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _e2eeLocal
                              ? 'Votre clé est déverrouillée sur cet appareil.'
                              : 'Le serveur ne peut pas lire vos contenus '
                                  'personnels une fois le chiffrement activé.',
                          style: const TextStyle(
                              fontSize: 12, color: AppTheme.textLight),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (!_e2eeActive)
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: _busy ? null : _activerE2ee,
                                  child: const Text('Activer'),
                                ),
                              ),
                            if (_e2eeActive && !_e2eeLocal) ...[
                              const SizedBox(width: 12),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _busy ? null : _deverrouillerE2ee,
                                  child: const Text('Déverrouiller'),
                                ),
                              ),
                            ],
                            if (_e2eeActive && _e2eeLocal)
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _busy ? null : _rotationCle,
                                  child: const Text('Rotation de la clé'),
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
