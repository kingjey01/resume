# Prix minimum d'un résumé — 500 CDF

Date : 2026-11-30
Version PWA/Android : **1.1.32+82**.

---

## 1. Modifications

Le prix minimum passe de **300 à 500 CDF** partout :

```
backend/security/models.py              défaut ResumePricingConfig = 500
backend/security/views.py               fallback API = 500
backend/courses/views.py                fallback get_minimum_resume_price = 500
security/migrations/0006_...py          met à jour toutes les configs existantes,
                                        puis change le défaut à 500
lib/services/api_service.dart           fallback Flutter = 500
lib/features/upload/screens/manual_entry_screen.dart       défaut 500
lib/features/upload/screens/record_audio_screen.dart       défaut 500
lib/features/upload/screens/record_audio_screen_web_safe.dart défaut 500
lib/features/validation/screens/edit_summary_screen.dart   défaut 500
backend/courses/tests_upload_token.py   prix de test 500
```

La validation finale reste côté backend : téléversement audio et édition de
résumé refusent tout prix inférieur au seuil actif.

---

## 2. PWA — aucune demande de mise à jour

`VersionService.checkVersion()` conserve le mode maintenance, mais sur le Web
(PWA) il retourne désormais `upToDate` sans comparer la version installée à
`latest_version`/`minimum_version`. La PWA se met à jour automatiquement via
son service worker (shell et `main.dart.js` en network-first), sans dialogue
« mettre à jour » ni redirection vers un store.

Android/iOS natifs conservent la vérification de version existante.

---

## 3. Tests

- Backend prix/upload/validation : **22/22 OK**.
- Backend financier + régressions : **81/81 OK**.
- Flutter : **151/151 OK**.
- `flutter analyze` : aucune erreur sur les fichiers modifiés.
- `manage.py check` : OK.
- `makemigrations --check` : aucune modification en attente.
- Builds :
  - PWA `1.1.32+82`, `https://app.muhtasari.com/` → 200 ;
  - AAB `versionCode=82`, `versionName=1.1.32`, signature vérifiée,
    SHA-256 `a35790a2152d30dc4f57dfd0406ddacc38e60f25392583991c598baf2f00727d`.

---

## 4. Déploiement

- Fichiers backend copiés et hashes local/distant identiques.
- Migrations appliquées :
  - `courses.0034_summary_summary_author_created_idx`
  - `payments.0011_purchase_purchase_cp_finance_idx`
  - `security.0006_alter_resumepricingconfig_minimum_resume_price`
- API live : `{"minimum_resume_price":"500.00"}`.
- PWA live : **1.1.32+82**.
- Celery redémarré : worker actif, `inspect ping` → pong ; beat actif.
- Sauvegardes :
  - backend financier : `backup_deploy_cp_finance_20261127_134536`
  - backend prix : `backup_deploy_price_20261130_222218`
  - base : `/tmp/resumecours-db-20261127_134548.sql.gz`
  - PWA : `pwa.backup.20261130_222755`

Aucun envoi Google Play n'a été effectué.
