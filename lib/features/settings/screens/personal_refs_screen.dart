import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Gestion des référentiels personnels (université, filière, promotion)
/// stockés uniquement sur l'appareil.
class PersonalRefsScreen extends StatefulWidget {
  const PersonalRefsScreen({super.key});

  @override
  State<PersonalRefsScreen> createState() => _PersonalRefsScreenState();
}

class _PersonalRefsScreenState extends State<PersonalRefsScreen> {
  List<Map<String, dynamic>> _refs = [];
  bool _loading = true;

  static const _labels = {
    'universite': 'Université',
    'filiere': 'Filière',
    'promotion': 'Promotion',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final refs = await PersonalContentStore.listRefs();
    if (!mounted) return;
    setState(() {
      _refs = refs;
      _loading = false;
    });
  }

  Future<void> _addOrEdit([Map<String, dynamic>? ref]) async {
    final nomController =
        TextEditingController(text: ref?['nom']?.toString() ?? '');
    String type = ref?['type']?.toString() ?? 'universite';
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(ref == null ? 'Ajouter' : 'Modifier'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ref == null)
                DropdownButtonFormField<String>(
                  value: type,
                  items: _labels.entries
                      .map((e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (v) => setDialogState(() => type = v ?? type),
                  decoration: const InputDecoration(labelText: 'Type'),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: nomController,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: () {
                final nom = nomController.text.trim();
                if (nom.isEmpty) return;
                Navigator.pop(ctx, {'type': type, 'nom': nom});
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    if (ref == null) {
      await PersonalContentStore.saveRef(
          type: result['type']!, nom: result['nom']!);
    } else {
      await PersonalContentStore.updateRef(
          ref['client_id'].toString(), result['nom']!);
    }
    await _load();
  }

  Future<void> _delete(Map<String, dynamic> ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ce référentiel ?'),
        content:
            Text('« ${ref['nom']} » sera retiré de vos valeurs personnelles. '
                'Les cours déjà enregistrés ne sont pas supprimés.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok == true) {
      await PersonalContentStore.deleteRef(ref['client_id'].toString());
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes référentiels personnels'),
        backgroundColor: AppTheme.primaryBlue,
        foregroundColor: Colors.white,
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _addOrEdit(),
        backgroundColor: AppTheme.primaryBlue,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _refs.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Aucune valeur personnelle. Ajoutez votre université, '
                      'votre filière ou votre promotion.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _refs.length,
                  itemBuilder: (ctx, i) {
                    final ref = _refs[i];
                    final type = ref['type']?.toString() ?? '';
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.school_outlined),
                        title: Text(ref['nom']?.toString() ?? ''),
                        subtitle: Text(_labels[type] ?? type),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _addOrEdit(ref),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(ref),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
