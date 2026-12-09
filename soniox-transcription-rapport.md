# Remplacement de Deepgram par Soniox — transcription audio

Date : 2026-11-20
Périmètre : back-end Django uniquement.
**Déployé sur le VPS le 2026-11-20**, sauf `.env` (volontairement non touché).
Aucun fichier Flutter/PWA, API métier, paiement ou notification modifié.

---

## 1. Flux Soniox implémenté

API asynchrone officielle (`https://api.soniox.com`) :

1. `POST /v1/files` — upload multipart (champ `file`, avec nom de fichier),
   retourne `file_id` ;
2. `POST /v1/transcriptions` — `{model, file_id}` ;
3. `GET /v1/transcriptions/{id}` — attente de `status = completed` ou `error` ;
4. `GET /v1/transcriptions/{id}/transcript` — `text` + `tokens[]`
   (`text`, `start_ms`, `end_ms`, `confidence`).

Authentification : `Authorization: Bearer <SONIOX_API_KEY>`.
Les ressources distantes (transcription puis fichier) sont supprimées en fin de
traitement, en best-effort, pour ne pas saturer le quota Soniox.

## 2. Configuration

Variables d'environnement (jamais dans le code) :

```
SONIOX_API_KEY=
SONIOX_API_BASE_URL=https://api.soniox.com
SONIOX_MODEL=stt-async-v5
SONIOX_TIMEOUT_SECONDS=120
SONIOX_MAX_WAIT_SECONDS=1800   # optionnel : attente totale du traitement async
```

- `SONIOX_TIMEOUT_SECONDS` borne chaque requête HTTP (upload, création,
  interrogation).
- `SONIOX_MAX_WAIT_SECONDS` borne l'attente totale du traitement asynchrone
  (les longues conférences peuvent dépasser les 120 s de requête).
- La langue n'est pas forcée : Soniox détecte automatiquement, ce qui préserve
  le comportement utile pour les cours multilingues ou bruités.
- `backend/.env` local contient les valeurs (fichier ignoré par Git). Le
  serveur devra recevoir `SONIOX_API_KEY` dans son propre environnement.

## 3. Fichiers modifiés

```
backend/courses/soniox_service.py               (nouveau)
backend/courses/audio_processing.py             (utilise Soniox, logs, fallback)
backend/courses/tests_soniox.py                 (nouveau, 6 tests)
backend/resume_backend/settings.py              (SONIOX_*)
backend/resume_backend/settings_production.py   (SONIOX_*)
backend/.env.example                            (placeholders SONIOX_*)
backend/.env                                    (local, ignoré, non déployé)
```

Aucune migration. Aucun changement de modèle.

L'ancien `deepgram_service.py` est laissé en place (non importé par le chemin
de production) pour ne pas casser ses tests/diagnostics historiques. Il pourra
être supprimé dans un nettoyage ultérieur.

## 4. Comportement conservé

`SonioxService.transcribe_file()` retourne le même dictionnaire que l'ancien
service : `success`, `transcript`, `confidence`, `words`, `duration`,
`covered_until`, `coverage`, `error`.

`AudioProcessor._step1_transcribe_audio()` conserve :

- le calcul de couverture et l'avertissement si < 90 % ;
- la création/mise à jour de `Transcription` ;
- l'arrêt propre en cas d'échec.

Nouveau comportement de sécurité : si Soniox est **configuré** mais échoue, la
transcription est marquée `failed` au lieu de générer un faux cours de démo.
La simulation de développement ne sert plus que si aucun fournisseur n'est
configuré.

## 5. Tests réellement exécutés

- `manage.py check --settings=resume_backend.settings_test` : **aucun problème**.
- `courses.tests_soniox` : **6/6 OK** (succès complet, tokens, couverture,
  langue optionnelle, clé absente, statut `error`, timeout, erreur HTTP 401,
  nettoyage).
- `courses.test_tache36_recuperation` : **21/21 OK** (anciens helpers de
  couverture, non utilisés par le nouveau chemin).
- `courses.tests` : **36/36 OK**.
- **Test réel Soniox** avec un WAV silencieux de 1,2 s :
  `success=True`, `duration=1.2`, aucun texte (silence) — authentification,
  upload, création, polling, récupération du transcript et nettoyage validés.
  Aucune parole réelle n'a été envoyée.

## 6. Non testé

- Une vraie prise de parole (cours) via Soniox : aucun enregistrement de test
  n'a été envoyé au fournisseur.
- Sessions longues (> 30 min d'attente), limites de débit et reprise après
  indisponibilité prolongée.
- Aucun test sur le serveur de production ; **aucun déploiement effectué**.

## 7. Déploiement VPS effectué (2026-11-20)

Le serveur utilise `DJANGO_SETTINGS_MODULE=backend.settings` (et non
`resume_backend.settings`) : le bloc `SONIOX_*` a donc été ajouté directement
dans `backend/backend/settings.py` sur le VPS, sans remplacer ce fichier.

Sauvegardes :

```
backend/backend/settings.py.bak.soniox.20261120_061917
backend/courses/audio_processing.py.bak.soniox.20261120_061917
```

Fichiers déployés (SHA-256 identiques local/serveur) :

```
backend/courses/soniox_service.py
backend/courses/audio_processing.py
backend/courses/tests_soniox.py
backend/.env.example
```

- `manage.py check` : aucun problème ;
- imports Soniox : OK, modèle `stt-async-v5` ;
- `audio_processing.py` ne contient plus aucune référence à Deepgram ;
- Apache/mod_wsgi rechargé (`touch backend/wsgi.py`) ;
- vérifications : `/api/health/` → 200, `app.muhtasari.com` → 200.

### Reste à faire par l'utilisateur (non exécuté)

1. Ajouter dans `/home/jey/resumecours.gestionhospitaliare.site/backend/.env` :

```
SONIOX_API_KEY=<clé fournie>
SONIOX_API_BASE_URL=https://api.soniox.com
SONIOX_MODEL=stt-async-v5
SONIOX_TIMEOUT_SECONDS=120
```

Sans cette clé, `soniox_service.is_configured()` est faux et les nouvelles
transcriptions sont marquées en échec (aucun faux contenu de démo en
production).

2. Redémarrer le worker Celery (obligatoire : il a importé l'ancien
`audio_processing.py` / Deepgram) :

```bash
sudo systemctl restart celery
```

3. Contrôle après redémarrage :

```bash
cd /home/jey/resumecours.gestionhospitaliare.site/backend
../env39/bin/python manage.py shell -c "from courses.soniox_service import soniox_service; print(soniox_service.is_configured())"
```

Doit afficher `True` après l'ajout de la clé et le redémarrage.

Aucune migration n'est nécessaire.
