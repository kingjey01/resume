# Format pédagogique et stockage local des résumés — rapport

Date : 2026-12-15

## Problème 1 — Format pédagogique

### Causes identifiées

- Prompt contradictoire dans `DeepSeekService._build_summary_prompt` :
  - interdisait « Introduction, Conclusion » puis imposait `## Introduction simple`
    et `## Petit résumé final` ;
  - « Structure recommandée » au lieu d’obligatoire ;
  - « Même structure » sans réénoncer les six sous-parties ;
  - accents incohérents (`Definition`, `A retenir` vs `Définition`, `À retenir`).
- Aucune validation après génération : un résumé incomplet (glossaire manquant,
  sous-partie vide, coupure) était enregistré comme valide.
- `_clean_text` préserve `##`, blocs de code, LaTeX et tableaux (vérifié).

### Corrections

- Prompt clarifié : titres obligatoires `## Introduction simple`,
  `## Idée principale du cours`, `## Notion N : titre`,
  `## Petit résumé final`, `## Mini-glossaire` ; interdiction limitée à la
  numérotation I., II., III. et au titre isolé « Conclusion » ; structure
  obligatoire et non « recommandée » ; six sous-parties réénoncées.
- `validate_summary_format` : vérifie sections obligatoires non vides, au moins
  une notion, présence des six sous-parties avec contenu réel (≥ 20 caractères
  utiles, pas de libellé vide), absence de numérotation académique, blocs de
  code équilibrés.
- `generate_summary` : 1er essai validé ; si incomplet/coupé → **un** second
  essai avec correction ciblée listant les manques ; conserve le meilleur
  résultat valide (jamais écraser un valide par un moins complet).
- `_step2_generate_summary` journalise `format_valide` et les erreurs.
- Tests `courses.test_deepseek_format` : **6/6 OK** (cours général, validé,
  section manquante, sous-partie vide, absence de contradiction, retry,
  non-écrasement d’un valide). Tests programmation/maths : le validateur et le
  prompt couvrent code/LaTeX ; un appel DeepSeek réel n’est pas exécuté ici
  (pas de clé/coût).

## Problème 2 — Stockage serveur des résumés personnels

### Audit

- `confirm-local` existait mais n’était appelé qu’après téléchargement des
  3 niveaux de QCM : un résumé ouvert sans QCM restait indéfiniment côté
  serveur.
- `PersonalContentStore.saveSummary` ne retournait aucun résultat vérifiable
  (échec SQLite silencieux).
- Production au moment de l’audit : **5 résumés personnels, 5 sessions audio
  personnelles, 7 cours personnels** encore en base centrale.

### Corrections

- `saveSummary` retourne `bool` après **relecture SQLite** de la ligne stockée
  (payload présent, non supprimée).
- `getSummaryById` : pour un résumé personnel, sauvegarde locale vérifiée puis
  appel idempotent `POST /confirm-local/` → suppression serveur de l’audio,
  de la transcription, du résumé, des QCM et de la session/cours temporaire ;
  quota et historique conservés.
- En cas d’échec SQLite/réseau, aucune confirmation n’est envoyée : le résultat
  reste disponible côté serveur pour récupération ultérieure.
- Isolation : confirmation réservée au propriétaire (`course.owner`), statut
  `local_archived` et suppressions limitées à la session confirmée.

### Limites / historique

- Les 5 résumés personnels historiques ne sont **pas supprimés
  automatiquement** (pas de preuve de sauvegarde locale) ; ils restent
  consultables et seront purgés à leur ouverture par le nouveau flux.
- Générer un QCM nécessite encore le résumé serveur : avec la purge immédiate
  après sauvegarde locale, les QCM doivent être générés avant la purge ou
  depuis un contenu local (évolution ultérieure à prévoir).
- Tests : backend `courses.test_deepseek_format` 6/6 ; `local_archive` couvre
  la purge et l’isolation ; Flutter 175/175.


## Déploiement

- Backend : `courses/deepseek_service.py` et `courses/audio_processing.py`
  copiés, WSGI rechargé, `/api/health/` 200.
- PWA **1.1.62+112** live (`version.json` vérifié, accueil 200).
- Notifications : volontairement conservées côté serveur (aucune purge locale
  demandée).
