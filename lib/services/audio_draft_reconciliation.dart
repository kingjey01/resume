import 'package:flutter/foundation.dart';

import 'api_service.dart';
import 'account_scope.dart';
import 'audio_draft_service.dart';
import 'background_upload_stub.dart'
    if (dart.library.io) 'background_upload_io.dart'
    if (dart.library.js_interop) 'background_upload_web.dart'
    as background_upload;
import 'storage_service.dart';

/// Tâche 79 §12 — réconciliation des brouillons audio au démarrage.
///
/// Après une fermeture, un arrêt forcé ou une coupure, l'application ne sait
/// pas si le transfert a abouti. Cette réconciliation :
///  1. interroge le serveur par clé d'idempotence ;
///  2. si l'audio est déjà reçu, supprime le brouillon local (aucun doublon) ;
///  3. sinon, lit le statut réel du moteur natif ;
///  4. un transfert actif reste marqué « en cours » ;
///  5. un transfert interrompu passe en `pending` et peut être relancé.
///
/// Aucun fichier audio n'est supprimé avant confirmation du serveur.
class AudioDraftReconciliationService {
  AudioDraftReconciliationService._();
  static final AudioDraftReconciliationService instance =
      AudioDraftReconciliationService._();

  bool _dejaLance = false;

  Future<void> reconcilierAuDemarrage() async {
    if (_dejaLance) return;
    _dejaLance = true;

    try {
      final ownerId = AccountScope.currentOwnerId;
      if (ownerId == null || ownerId.isEmpty) {
        // Compte pas encore résolu : ne pas bloquer une tentative ultérieure.
        _dejaLance = false;
        return;
      }

      final service = AudioDraftService();
      final drafts = (await service.listPendingUploads())
          .where((d) => d.ownerId == ownerId)
          .toList();
      if (drafts.isEmpty) return;

      final api = ApiService();
      for (final draft in drafts) {
        final cle = draft.idempotenceKey;
        if (cle == null || cle.isEmpty) continue;

        // 1. Le serveur a-t-il déjà reçu cet audio ?
        final recu = await api.sessionByIdempotenceKey(cle);
        if (recu != null && recu['found'] == true) {
          await service.deleteDraft(draft.id);
          continue;
        }

        // 2. Le moteur natif (URLSession/WorkManager/Background Fetch)
        //    poursuit-il encore ?
        final statut = await background_upload.statutTacheArrierePlan(
          draft.nativeTaskId ?? cle,
        );
        final actif = statut == 'running' ||
            statut == 'enqueued' ||
            statut == 'waitingToRetry' ||
            statut == 'paused';

        if (actif) {
          if (draft.uploadState != 'uploading') {
            await service.setUploadState(draft.id, 'uploading');
          }
        } else if (draft.uploadState == 'uploading') {
          // Réellement interrompu : la reprise reste possible et explicite.
          await service.setUploadState(draft.id, 'pending');
        }
        // 'pending'/'failed' : rien à faire, le brouillon reste proposé.
      }
    } catch (e) {
      // Une panne réseau ne doit jamais faire perdre un brouillon : on
      // retentera à la prochaine occasion.
      _dejaLance = false;
      debugPrint('↻ [Brouillons] réconciliation au démarrage impossible: $e');
    }
  }
}
