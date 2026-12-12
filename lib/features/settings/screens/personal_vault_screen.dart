import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_content_service.dart';
import 'package:resume_plus_clean/features/settings/screens/e2ee_migration_screen.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Coffre personnel : recherche locale dans les contenus déchiffrés et
/// résolution explicite des conflits de synchronisation.
class PersonalVaultScreen extends StatefulWidget {
  const PersonalVaultScreen({super.key});

  @override
  State<PersonalVaultScreen> createState() => _PersonalVaultScreenState();
}

class _PersonalVaultScreenState extends State<PersonalVaultScreen> {
  final E2eeContentService _service = E2eeContentService();
  final _recherche = TextEditingController();

  List<Map<String, dynamic>> _resultats = [];
  List<Map<String, dynamic>> _conflits = [];
  bool _busy = false;
  bool _rechercheEffectuee = false;

  @override
  void initState() {
    super.initState();
    _chargerConflits();
  }

  @override
  void dispose() {
    _recherche.dispose();
    super.dispose();
  }

  Future<void> _chargerConflits() async {
    final conflits = await _service.listerConflits();
    if (mounted) setState(() => _conflits = conflits);
  }

  Future<void> _chercher() async {
    setState(() => _busy = true);
    try {
      final resultats = await _service.rechercher(_recherche.text);
      if (mounted) {
        setState(() {
          _resultats = resultats;
          _rechercheEffectuee = true;
        });
      }
    } catch (_) {
      _message('Recherche impossible : déverrouillez le chiffrement.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resoudre(Map<String, dynamic> conflit, bool local) async {
    setState(() => _busy = true);
    try {
      await _service.resoudreConflit(
        conflit['content_id'] as String,
        garderLocal: local,
      );
      await _chargerConflits();
      _message(local ? 'Version locale conservée' : 'Version serveur acceptée');
    } catch (_) {
      _message('Résolution impossible', erreur: true);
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
      appBar: AppBar(title: const Text('Coffre personnel')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'La recherche s’effectue uniquement sur cet appareil, après '
            'déchiffrement. Aucun terme n’est envoyé au serveur.',
            style: TextStyle(fontSize: 12, color: AppTheme.textLight),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _recherche,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _chercher(),
            decoration: InputDecoration(
              hintText: 'Rechercher dans mes résumés et QCM',
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
              suffixIcon: _busy
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              onPressed: _busy ? null : _chercher,
              child: const Text('Rechercher'),
            ),
          ),
          if (_rechercheEffectuee) ...[
            const SizedBox(height: 20),
            Text('${_resultats.length} résultat(s)',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final document in _resultats)
              Card(
                child: ListTile(
                  leading: Icon(
                    document['kind'] == 'summary'
                        ? Icons.description_outlined
                        : Icons.quiz_outlined,
                    color: AppTheme.primaryBlue,
                  ),
                  title: Text(_titre(document)),
                  subtitle: Text(
                    _extrait(document['plaintext'] as String),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 24),
          Card(
            child: ListTile(
              leading: const Icon(Icons.move_up_rounded,
                  color: AppTheme.primaryBlue),
              title: const Text('Migrer mes anciens contenus'),
              subtitle: const Text(
                  'Chiffrer les résumés, transcriptions et QCM existants'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const E2eeMigrationScreen()),
              ),
            ),
          ),
          if (_conflits.isNotEmpty) ...[
            const SizedBox(height: 28),
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: AppTheme.error),
                const SizedBox(width: 8),
                Text('${_conflits.length} conflit(s) de synchronisation',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 8),
            for (final conflit in _conflits)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          'Contenu ${conflit['kind']} modifié sur deux appareils',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed:
                                  _busy ? null : () => _resoudre(conflit, true),
                              child: const Text('Garder local'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () => _resoudre(conflit, false),
                              child: const Text('Garder serveur'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  String _titre(Map<String, dynamic> document) {
    final texte = document['plaintext'] as String;
    final premiereLigne = texte.split('\n').first.trim();
    return premiereLigne.length > 60
        ? '${premiereLigne.substring(0, 60)}…'
        : (premiereLigne.isEmpty ? 'Sans titre' : premiereLigne);
  }

  String _extrait(String texte) {
    final propre = texte.replaceAll(RegExp(r'\s+'), ' ').trim();
    return propre.length > 160 ? '${propre.substring(0, 160)}…' : propre;
  }
}
