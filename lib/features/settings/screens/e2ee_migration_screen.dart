import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_key_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_migration_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Migration assistée des contenus personnels existants.
/// Les originaux en clair ne sont jamais supprimés par cet écran.
class E2eeMigrationScreen extends StatefulWidget {
  const E2eeMigrationScreen({super.key});

  @override
  State<E2eeMigrationScreen> createState() => _E2eeMigrationScreenState();
}

class _E2eeMigrationScreenState extends State<E2eeMigrationScreen> {
  final E2eeMigrationService _service = E2eeMigrationService();

  Map<String, dynamic>? _rapport;
  bool _busy = false;
  int _traites = 0;
  int _total = 0;
  String? _message;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final rapport = await _service.rapport();
      if (mounted) setState(() => _rapport = rapport);
    } catch (_) {
      if (mounted) setState(() => _message = 'Rapport indisponible');
    }
  }

  Future<void> _migrer() async {
    setState(() {
      _busy = true;
      _message = null;
      _traites = 0;
      _total = 0;
    });
    try {
      final umk = await E2eeKeyService().umkLocale();
      if (umk == null) {
        if (mounted) {
          setState(() => _message =
              'Clé locale indisponible. Déverrouillez le chiffrement dans '
                  'Sécurité du compte, puis relancez la migration.');
        }
        return;
      }
      final resultat = await _service.migrerTout(
        progression: (traites, total) {
          if (mounted) {
            setState(() {
              _traites = traites;
              _total = total;
            });
          }
        },
      );
      if (mounted) {
        setState(() => _message =
            '${resultat['migres']} contenu(s) chiffré(s) et vérifié(s). '
                'Aucun original n’a été supprimé.');
      }
      await _charger();
    } catch (e) {
      if (mounted) {
        setState(() => _message =
            'Migration interrompue : ${ApiService.getErrorMessage(e)}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rapport = _rapport;
    return Scaffold(
      appBar: AppBar(title: const Text('Migration chiffrée')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF3E0),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, color: Colors.orange),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Cette étape chiffre vos anciens contenus personnels. '
                    'Les originaux restent en base jusqu’à une purge '
                    'explicitement validée.',
                    style: TextStyle(fontSize: 12.5, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (rapport != null) ...[
            Text('${rapport['total']} élément(s) personnel(s) à traiter',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final entree in (rapport['counts'] as Map? ?? {}).entries)
              Card(
                child: ListTile(
                  title: Text(_libelle(entree.key.toString())),
                  subtitle: Text(
                    (entree.value as Map)
                        .entries
                        .map((e) => '${_statut(e.key.toString())}: ${e.value}')
                        .join(' · '),
                  ),
                ),
              ),
          ],
          if (_busy) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _total == 0 ? null : _traites / _total,
            ),
            const SizedBox(height: 6),
            Text('$_traites / $_total'),
          ],
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: _busy ? null : _migrer,
            icon: const Icon(Icons.lock_outline),
            label: const Text('Chiffrer mes contenus existants'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!,
                style: const TextStyle(
                    fontSize: 12.5, color: AppTheme.textSecondary)),
          ],
        ],
      ),
    );
  }

  String _libelle(String kind) {
    switch (kind) {
      case 'summary':
        return 'Résumés';
      case 'transcription':
        return 'Transcriptions';
      case 'exercise':
        return 'QCM';
      case 'attempt':
        return 'Tentatives';
      default:
        return kind;
    }
  }

  String _statut(String statut) {
    switch (statut) {
      case 'pending':
        return 'à migrer';
      case 'exported':
        return 'exportés';
      case 'verified':
        return 'chiffrés';
      default:
        return statut;
    }
  }
}
