# Implémentation — corrections du parcours public

Date : 2026-12-13
Base : audit `AUDIT-REFONTE-PUBLIQUE-2026-12-13.md`.
Décisions validées : quotas résumés, résumé personnel sans prix, taux FC/USD
administrable, validation CP réservée au catalogue partagé, E2EE maintenu
désactivé jusqu'au branchement complet.

## 1. Backend

### Accès utilisateur ordinaire

- `verify_otp_view` : un étudiant est considéré comme profil complet dès que
  prénom et nom sont renseignés ; la cohorte reste facultative. Un CP/ADMIN
  conserve l'exigence université/filière/promotion.
- `create_upload_token` : `IsAuthenticated` au lieu de `CanCreateSummary`.
- `upload_audio_session` : le prix minimum ne s'applique plus à un cours
  personnel (`summary_price=0` accepté).
- `POST /api/courses/summaries/` : accessible à tout utilisateur authentifié ;
  le serializer vérifie que le cours personnel appartient au demandeur, et
  réserve la création partagée aux CP/ADMIN. Un résumé personnel est forcé
  `scope=personal`, `is_validated=True`, `prix=0`, `author_user=demandeur`.

### Quotas de génération de résumés

- `Service.quota_resumes_mensuel`, `plafond_resumes_journalier`.
- `Abonnement.quota_resumes_*` (valeurs figées à la création, compteurs).
- `SummaryQuotaConfig.free_summary_quota` (défaut 3, administrable).
- `SummaryGenerationUsage` : source gratuite/abonnement, statut, période,
  résumé généré.
- `courses/summary_quota.py` : réservation atomique, période 30 jours,
  remboursement en cas d'échec, idempotence par session.
- `process-audio` réserve une génération pour un cours personnel ; le worker
  finalise ou rembourse.
- Endpoint `GET /api/summary-quota/`.
- Administration : quotas de résumés sur Service/Abonnement, config gratuite,
  historique des consommations.

### Devises FC/USD

- Modèle `ExchangeRate` administrable et historisé.
- `payments/exchange.py` : conversion directe/inverse, arrondi USD 2 décimales,
  CDF entier, taux indisponible refusé.
- `Purchase` : `payment_currency`, `service_amount`, `exchange_rate`.
- Paiement d'abonnement : `payment_currency` optionnel, conversion avant envoi
  FlexPay, traçabilité complète ; les flux Apple restent inchangés.
- UI abonnement : sélecteur CDF/USD, prix affiché dans la devise du service,
  quota de résumés affiché.

### Notifications

- Un résumé personnel ne transmet jamais son titre dans une notification ;
  corps générique et destinataire limité à l'auteur.

## 2. Flutter

- Bouton « + » visible pour tous les rôles.
- Menu d'upload adapté : un étudiant voit saisie manuelle, enregistrement
  audio et création de cours ; les options professeur/association restent CP.
- Modèle `Service` : devise et quota de résumés.
- Carte d'abonnement : sélecteur de devise, affichage du quota inclus.

## 3. Tests

- Backend : **226/226 OK** (users, payments, courses, public flow, quotas,
  personal sync, notifications).
- Nouveaux tests : parcours public (5), quotas (6), conversion/paiement (4).
- Flutter : 168/168 OK.
- `manage.py check` : OK.
- Nouvelles migrations : `payments.0013`, `courses.0038` (non déployées).

## 4. Reste à faire

1. Déployer les migrations et le code après sauvegarde.
2. Brancher `E2eeJobService` dans l'enregistrement avant toute activation
   `E2EE_ENABLED=True`.
3. Étendre SQLite à toutes les créations de cours et au cache résumés/QCM.
4. Ajouter un écran « Mes cours » explicite si souhaité (le « + » suffit déjà).
5. Tester les scénarios A–E de l'audit sur appareils réels.
6. Vérifier le parcours « payer pour une autre personne » avec la devise
   choisie et les nouveaux quotas.

## 5. Déploiement du 2026-12-13

- Sauvegardes : `db_pre_e2ee_20261213_125018.dump`,
  `backend_pre_e2ee_20261213_125018.tar.gz`,
  `pwa_pre_refonte2_20261213_125022.tar.gz` (+ SHA-256).
- Backend copié et vérifié par empreinte MD5.
- Migrations appliquées : `payments.0012`, `payments.0013`, `courses.0038`.
- `manage.py check` : OK ; WSGI rechargé ; `/api/health/` 200 ;
  `/api/summary-quota/` anonyme 401.
- `SummaryQuotaConfig` initialisé avec **3 générations gratuites**.
- PWA **1.1.37+87** déployée ; `version.json` live = 1.1.37 / 87.
- AAB 1.1.37 (87) : construit, signature vérifiée.
  SHA-256 : `b8d384b280330104eaefd8c5015ab85477d1ccc0d88d946a2991ad9a77a6bc52`.
- Configuration admin restante : quota de résumés sur la formule, taux
  USD→CDF si paiement USD.
