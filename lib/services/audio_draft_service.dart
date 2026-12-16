import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'audio_draft_storage_stub.dart'
    if (dart.library.io) 'audio_draft_storage_io.dart'
    if (dart.library.js_interop) 'audio_draft_storage_web.dart';

/// Données d'un brouillon audio.
class AudioDraft {
  final String id;
  String? audioFilePath; // chemin local du fichier (mobile)
  Uint8List? audioBytes; // bytes (web ou fallback)
  String? mimeType;
  String? fileName;
  int? courseId;
  String? courseName;
  // Université / filière / promotion du cours sélectionné : indispensables pour
  // restaurer le cours COMPLET depuis un brouillon (sinon le cours se charge
  // sans son université et complique la suite du processus).
  int? universiteFk;
  String? universiteNom;
  int? filiereFk;
  String? filiereNom;
  int? promotionFk;
  String? promotionNom;
  String? title;
  double? price;
  int duration; // secondes
  DateTime createdAt;
  String? professeurNom;
  int? professeurId;

  // Tâche 76 — suivi et isolation des comptes.
  /// Taille du fichier audio (octets), pour le suivi de transfert.
  int? fileSize;

  /// Téléphone du compte propriétaire (le compte Muhtasari+ est identifié par
  /// son numéro). Empêche un autre compte du même navigateur de voir les
  /// brouillons du précédent.
  String? ownerPhone;

  /// Identifiant permanent du compte propriétaire (User.id).
  String? ownerId;

  // ── ENVOI EN ARRIÈRE-PLAN / REPRISE (tâche 58) ────────────────────────
  //
  // La clé d'idempotence est générée avec le brouillon et CONSERVÉE entre les
  // tentatives. Le serveur s'en sert pour refuser un doublon : une reprise
  // après verrouillage, redémarrage ou transfert d'arrière-plan retrouve la
  // session déjà créée au lieu d'en créer une seconde.
  String? idempotenceKey;
  // null = jamais envoyé ; 'uploading', 'pending', 'failed', 'uploaded'.
  String? uploadState;
  int? sessionId;
  DateTime? uploadUpdatedAt;

  /// Identifiant de la tâche native courante (WorkManager/URLSession ou
  /// Background Fetch). Il change lors d'un renouvellement de jeton, tandis
  /// que `idempotenceKey` reste identique côté serveur.
  String? nativeTaskId;

  AudioDraft({
    required this.id,
    this.audioFilePath,
    this.audioBytes,
    this.mimeType,
    this.fileName,
    this.courseId,
    this.courseName,
    this.universiteFk,
    this.universiteNom,
    this.filiereFk,
    this.filiereNom,
    this.promotionFk,
    this.promotionNom,
    this.title,
    this.price,
    this.duration = 0,
    DateTime? createdAt,
    this.professeurNom,
    this.professeurId,
    this.fileSize,
    this.ownerPhone,
    this.ownerId,
    this.idempotenceKey,
    this.uploadState,
    this.sessionId,
    this.uploadUpdatedAt,
    this.nativeTaskId,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'audioFilePath': audioFilePath,
        'mimeType': mimeType,
        'fileName': fileName,
        'courseId': courseId,
        'courseName': courseName,
        'universiteFk': universiteFk,
        'universiteNom': universiteNom,
        'filiereFk': filiereFk,
        'filiereNom': filiereNom,
        'promotionFk': promotionFk,
        'promotionNom': promotionNom,
        'title': title,
        'price': price,
        'duration': duration,
        'createdAt': createdAt.toIso8601String(),
        'professeurNom': professeurNom,
        'professeurId': professeurId,
        'fileSize': fileSize,
        'ownerPhone': ownerPhone,
        'ownerId': ownerId,
        'idempotenceKey': idempotenceKey,
        'uploadState': uploadState,
        'sessionId': sessionId,
        'uploadUpdatedAt': uploadUpdatedAt?.toIso8601String(),
        'nativeTaskId': nativeTaskId,
      };

  factory AudioDraft.fromJson(Map<String, dynamic> json) => AudioDraft(
        id: json['id'] as String? ?? '',
        audioFilePath: json['audioFilePath'] as String?,
        mimeType: json['mimeType'] as String?,
        fileName: json['fileName'] as String?,
        courseId: json['courseId'] as int?,
        courseName: json['courseName'] as String?,
        universiteFk: json['universiteFk'] as int?,
        universiteNom: json['universiteNom'] as String?,
        filiereFk: json['filiereFk'] as int?,
        filiereNom: json['filiereNom'] as String?,
        promotionFk: json['promotionFk'] as int?,
        promotionNom: json['promotionNom'] as String?,
        title: json['title'] as String?,
        price: (json['price'] as num?)?.toDouble(),
        duration: json['duration'] as int? ?? 0,
        createdAt: json['createdAt'] != null
            ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
            : DateTime.now(),
        professeurNom: json['professeurNom'] as String?,
        professeurId: json['professeurId'] as int?,
        fileSize: json['fileSize'] as int?,
        ownerPhone: json['ownerPhone'] as String?,
        ownerId: json['ownerId']?.toString(),
        idempotenceKey: json['idempotenceKey'] as String?,
        uploadState: json['uploadState'] as String?,
        sessionId: json['sessionId'] as int?,
        uploadUpdatedAt: json['uploadUpdatedAt'] != null
            ? DateTime.tryParse(json['uploadUpdatedAt'] as String)
            : null,
        nativeTaskId: json['nativeTaskId'] as String?,
      );

  String get durationFormatted {
    final h = duration ~/ 3600;
    final m = (duration % 3600) ~/ 60;
    if (h > 0) return '${h}h ${m}min';
    return '${m} min';
  }
}

/// Service de gestion des brouillons audio multiples.
///
/// Chaque brouillon est indépendant, avec son propre ID.
/// Limitée à [maxDrafts] brouillons simultanés.
///
/// Stockage :
/// - fichier audio → `getApplicationDocumentsDirectory()/drafts/{id}/`
/// - métadonnées (liste JSON) → SharedPreferences
class AudioDraftService {
  static const String _draftListKey = 'audio_draft_list';
  static const int maxDrafts = 5;

  /// Dernière erreur de stockage (quota IndexedDB, stockage indisponible…).
  /// Permet à l'interface d'afficher un message précis plutôt que « limite
  /// atteinte ».
  String? lastStorageError;

  // ─── Singleton ──────────────────────────────────────────────────
  static final AudioDraftService _instance = AudioDraftService._internal();
  factory AudioDraftService() => _instance;
  AudioDraftService._internal();

  static final Random _alea = Random();

  /// Clé d'idempotence d'un envoi (tâche 58). Suffisamment unique pour
  /// distinguer deux audios, et stable tant que le MÊME audio est réessayé.
  ///
  /// `1 << 32` vaut 0 en JavaScript (les décalages sont 32 bits) : sur Web,
  /// `Random.nextInt(0)` levait une RangeError avant même de créer le
  /// brouillon. On reste donc sous 2^31.
  static String nouvelleCleIdempotence() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_alea.nextInt(0x7FFFFFFF)}';

  // ─── CRUD : Liste ───────────────────────────────────────────────

  /// Récupère tous les brouillons (métadonnées uniquement).
  Future<List<AudioDraft>> listDrafts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_draftListKey);
    if (raw == null) return [];

    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AudioDraft.fromJson(e as Map<String, dynamic>))
          .where((d) => d.id.isNotEmpty)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (e) {
      print('⚠️ AudioDraft: erreur lecture liste: $e');
      return [];
    }
  }

  // ─── CRUD : Ajouter ─────────────────────────────────────────────

  /// Brouillons appartenant au compte identifié par [ownerPhone].
  ///
  /// Les brouillons sans propriétaire (créés avant la tâche 76) ne sont pas
  /// exposés ici : cela évite qu'un autre compte du même navigateur les voie.
  Future<List<AudioDraft>> listDraftsForOwner(String? ownerPhone) async {
    // Cloisonnement par identifiant permanent du compte (User.id), jamais par
    // le numéro de téléphone. Les anciens brouillons sans ownerId restent en
    // stockage mais ne sont exposés à aucun compte (propriétaire incertain).
    final ownerId = AccountScope.currentOwnerId;
    if (ownerId == null || ownerId.isEmpty) return [];
    final drafts = await listDrafts();
    return drafts.where((d) => d.ownerId == ownerId).toList();
  }

  /// Ajoute un brouillon. Retourne `true` si succès, `false` si limite atteinte
  /// ou si le stockage audio est indisponible.
  Future<bool> addDraft(AudioDraft draft) async {
    lastStorageError = null;
    final drafts = await listDrafts();
    final ownerId = AccountScope.currentOwnerId;
    draft.ownerId ??= ownerId;
    // La limite ne compte QUE les brouillons actifs du compte courant :
    // les brouillons d'un autre compte ou sans propriétaire (anciens) ne
    // doivent jamais bloquer la création.
    final actifsDuCompte = ownerId == null
        ? drafts.where((d) => d.ownerId == draft.ownerId).length
        : drafts.where((d) => d.ownerId == ownerId).length;
    if (actifsDuCompte >= maxDrafts) {
      print('⚠️ AudioDraft: limite de $maxDrafts brouillons atteinte '
          'pour le compte ($actifsDuCompte actifs)');
      return false;
    }

    // Toute nouvelle piste reçoit sa clé d'idempotence, conservée avec le
    // brouillon pour toutes les tentatives suivantes.
    draft.idempotenceKey ??= nouvelleCleIdempotence();

    // Persister l'audio : fichier local sur mobile, IndexedDB sur Web.
    if (draft.audioBytes != null && draft.audioBytes!.isNotEmpty) {
      try {
        draft.audioFilePath = await storageSaveAudio(
          draft.id,
          draft.audioBytes!,
          draft.mimeType ?? 'audio/m4a',
        );
        // Les octets sont désormais persistés : pas de seconde copie en
        // mémoire. Sur Web, audioFilePath reste null (IndexedDB).
        draft.audioBytes = null;
      } catch (e) {
        print('❌ AudioDraft: stockage audio impossible: $e');
        lastStorageError =
            'Impossible de conserver l\'audio : stockage du navigateur '
            'indisponible ou plein.';
        return false;
      }
    }

    drafts.insert(0, draft);
    await _persistList(drafts);
    print(
        '💾 AudioDraft: brouillon ajouté (${draft.fileName}) — total: ${drafts.length}');
    return true;
  }

  // ─── CRUD : Récupérer un brouillon ──────────────────────────────

  /// Récupère un brouillon par son ID.
  Future<AudioDraft?> getDraft(String id) async {
    final drafts = await listDrafts();
    try {
      return drafts.firstWhere((d) => d.id == id);
    } catch (_) {
      return null;
    }
  }

  /// Récupère les bytes audio d'un brouillon.
  Future<Uint8List?> loadDraftAudio(String id) async {
    final draft = await getDraft(id);
    if (draft == null) return null;

    if (draft.audioBytes != null) return draft.audioBytes;
    try {
      return await storageLoadAudio(draft.id, draft.audioFilePath);
    } catch (e) {
      print('⚠️ AudioDraft: erreur lecture audio $id: $e');
      return null;
    }
  }

  // ─── CRUD : Mettre à jour ───────────────────────────────────────

  /// Met à jour un brouillon existant (métadonnées + éventuel nouveau
  /// fichier audio). Si [updated.audioBytes] est fourni, le fichier audio
  /// est réécrit sur disque (l'ancien est supprimé si l'extension change).
  Future<void> updateDraft(AudioDraft updated) async {
    lastStorageError = null;
    final drafts = await listDrafts();
    final index = drafts.indexWhere((d) => d.id == updated.id);
    if (index == -1) return;

    // Conserver la clé existante si l'appelant ne fournit pas de nouvelle
    // piste : c'est la même tentative d'envoi qui continue.
    updated.idempotenceKey ??=
        drafts[index].idempotenceKey ?? nouvelleCleIdempotence();

    // Réécrire l'audio si de nouveaux bytes sont fournis.
    if (updated.audioBytes != null && updated.audioBytes!.isNotEmpty) {
      final oldPath = drafts[index].audioFilePath;
      try {
        final newPath = await storageSaveAudio(
          updated.id,
          updated.audioBytes!,
          updated.mimeType ?? 'audio/m4a',
        );
        updated.audioFilePath = newPath;
        updated.audioBytes = null;

        if (oldPath != null && oldPath != newPath) {
          try {
            await storageDeleteAudio(updated.id, oldPath);
          } catch (e) {
            print(
                '⚠️ AudioDraft: erreur suppression ancien audio ${updated.id}: $e');
          }
        }
      } catch (e) {
        print('❌ AudioDraft: mise à jour audio impossible: $e');
        lastStorageError =
            'Impossible de conserver l\'audio : stockage du navigateur '
            'indisponible ou plein.';
        return;
      }
    }

    drafts[index] = updated;
    await _persistList(drafts);
    print('💾 AudioDraft: brouillon mis à jour (${updated.id})');
  }

  // ─── CRUD : Supprimer ───────────────────────────────────────────

  /// Supprime un brouillon par son ID (audio + métadonnées).
  Future<void> deleteDraft(String id) async {
    // Supprimer l'audio (fichier local ou entrée IndexedDB).
    final draft = await getDraft(id);
    if (draft != null) {
      try {
        await storageDeleteAudio(draft.id, draft.audioFilePath);
      } catch (e) {
        print('⚠️ AudioDraft: erreur suppression audio $id: $e');
      }
    }

    // Supprimer de la liste
    final drafts = await listDrafts();
    drafts.removeWhere((d) => d.id == id);
    await _persistList(drafts);
    print(
        '🗑️ AudioDraft: brouillon supprimé ($id) — restants: ${drafts.length}');
  }

  // ─── CRUD : Compter ─────────────────────────────────────────────

  /// Nombre de brouillons actifs du compte courant uniquement (source :
  /// liste réellement persistée, aucune valeur en cache).
  Future<int> count() async {
    final ownerId = AccountScope.currentOwnerId;
    if (ownerId == null) return 0;
    final drafts = await listDrafts();
    return drafts.where((d) => d.ownerId == ownerId).length;
  }

  /// Vérifie si la limite est atteinte pour le compte courant.
  Future<bool> isFull() async {
    return await count() >= maxDrafts;
  }

  /// Places disponibles pour le compte courant.
  Future<int> remaining() async {
    return maxDrafts - await count();
  }

  // ─── État d'envoi (tâche 58) ────────────────────────────────────

  /// Met à jour l'état d'envoi sans toucher au fichier audio.
  ///
  /// États utilisés : `uploading` (transfert lancé), `pending` (interrompu,
  /// reprise possible), `failed` (échec explicite), `uploaded` (confirmation
  /// serveur reçue). Le fichier local reste présent tant que le brouillon
  /// n'est pas supprimé.
  Future<void> setUploadState(
    String id,
    String state, {
    int? sessionId,
  }) async {
    final drafts = await listDrafts();
    final index = drafts.indexWhere((d) => d.id == id);
    if (index == -1) return;
    drafts[index].uploadState = state;
    drafts[index].uploadUpdatedAt = DateTime.now();
    if (sessionId != null) drafts[index].sessionId = sessionId;
    await _persistList(drafts);
  }

  /// Mémorise l'identifiant de la tâche native courante (renouvellement de
  /// jeton inclus). La clé d'idempotence serveur, elle, ne change pas.
  Future<void> setNativeTaskId(String id, String taskId) async {
    final drafts = await listDrafts();
    final index = drafts.indexWhere((d) => d.id == id);
    if (index == -1) return;
    drafts[index].nativeTaskId = taskId;
    await _persistList(drafts);
  }

  /// Brouillons dont l'envoi n'a pas encore été confirmé par le serveur.
  Future<List<AudioDraft>> listPendingUploads() async {
    final drafts = await listDrafts();
    return drafts.where((d) {
      if (d.idempotenceKey == null || d.idempotenceKey!.isEmpty) return false;
      return d.uploadState == 'uploading' ||
          d.uploadState == 'pending' ||
          d.uploadState == 'failed';
    }).toList();
  }

  /// Retrouve un brouillon par sa clé d'idempotence.
  Future<AudioDraft?> getDraftByKey(String key) async {
    final drafts = await listDrafts();
    try {
      return drafts.firstWhere((d) => d.idempotenceKey == key);
    } catch (_) {
      return null;
    }
  }

  // ─── Persistance ────────────────────────────────────────────────

  Future<void> _persistList(List<AudioDraft> drafts) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(drafts.map((d) => d.toJson()).toList());
    await prefs.setString(_draftListKey, encoded);
  }
}
