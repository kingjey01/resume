# Module financier CP — suivi des ventes et commissions

Date : 2026-11-27
Périmètre : backend Django + Flutter/PWA/Android/iOS.
Version Flutter : **1.1.31+81**.

---

## 1. Fichiers ajoutés / modifiés

### Backend

```
analytics/cp_financial.py                  (nouveau — calculs et périodes)
analytics/signals.py                       (nouveau — invalidation cache)
analytics/views.py                         (2 endpoints CP + throttle)
analytics/urls.py                          (routes /api/cp/financial/*)
analytics/permissions.py                   (IsCPFinancialUser)
analytics/apps.py                          (chargement du signal)
analytics/test_cp_financial.py             (nouveau — 9 tests)
courses/models.py                          (index author_user + created_at)
payments/models.py                         (index summary + status + completed_at)
courses/migrations/0034_summary_summary_author_created_idx.py
payments/migrations/0011_purchase_purchase_cp_finance_idx.py
resume_backend/settings_test.py            (cache financier désactivé en test)
```

### Flutter

```
lib/features/financial/screens/cp_financial_screen.dart   (nouveau)
lib/features/settings/screens/settings_screen.dart        (entrée CP)
lib/services/api_service.dart                             (2 méthodes)
```

Aucun changement des règles de génération, validation, publication, vente ou
abonnement.

---

## 2. Endpoints API

```
GET /api/cp/financial/summary/?period=month&month=YYYY-MM
GET /api/cp/financial/sales/?period=month&month=YYYY-MM&page=1&page_size=20
```

Périodes acceptées :
- `month` + `month=YYYY-MM` (sélecteur mensuel de l'application) ;
- `this_month` ;
- `last_month` ;
- `custom` + `start_date=YYYY-MM-DD&end_date=YYYY-MM-DD` (maximum 366 jours).

Permissions :
- `IsAuthenticated` + `IsCPFinancialUser` (`UserProfile.groupe == 'CP'`) ;
- aucun identifiant de CP dans l'URL : le backend filtre toujours sur
  `request.user` ;
- 403 pour étudiant, admin ou autre CP ;
- 401 pour anonyme ;
- throttle 60 requêtes/minute par utilisateur (cache local, sans dépendance à
  Redis).

---

## 3. Règles de calcul

- **Résumés générés** : `Summary.author_user = CP` et `created_at` dans la
  période. Les tentatives échouées ne créent pas de `Summary`, donc ne sont
  jamais comptées.
- **Ventes** : uniquement `Purchase.summary` non nul, `service` nul,
  `status='completed'`, et `summary.author_user = CP`.
  - date de confirmation = `completed_at`, repli `created_at` pour les
    anciennes lignes ;
  - les abonnements (`service` non nul) sont totalement exclus ;
  - les remboursements (`status='refunded'`) sont exclus.
- **Résumés vendus** : nombre de résumés **distincts** ayant au moins une
  vente confirmée dans la période. Le nombre de transactions est exposé
  séparément (`transaction_count`).
- **Montant des ventes** : somme des montants des transactions confirmées de
  la période, y compris les ventes de résumés générés lors d'un mois précédent.
- **Non vendus** : `résumés générés dans la période - résumés générés dans la
  période et vendus dans la période`. Une vente d'un résumé antérieur
  n'augmente pas artificiellement le nombre de résumés générés du mois et ne
  rend jamais le compteur négatif.
- **Commission** : `montant des ventes × 40 / 100`, calcul `Decimal` côté
  serveur.
- **Part plateforme** : `montant - commission` (60 %).
- **Commission payée** : 0, car aucun mécanisme de paiement de commission
  n'existe dans le système actuel. `payment_tracking_available=false` et le
  montant restant = commission acquise. Aucun paiement n'est inventé.
- **Évolution** : comparaison avec le mois précédent (ou la période précédente
  de même durée) ; `null` si la période précédente n'a aucun montant.

Les montants sont retournés en chaînes décimales à 2 décimales, en **CDF**.

---

## 4. Optimisations et cache

- Agrégations SQL `COUNT`, `SUM`, `GROUP BY`, `TruncDay` ; aucun chargement de
  toutes les transactions en mémoire.
- `select_related`/`prefetch_related` sur l'historique paginé.
- Index ajoutés :
  - `Summary(author_user, created_at)` ;
  - `Purchase(summary, status, completed_at)`.
- Cache agrégé 60 s par CP et par période, clé versionnée :
  `cp_finance:data:<version>:<cp_id>:<start>:<end>`.
- Invalidation par signal `post_save` sur `Purchase` (completed/refunded) :
  incrément de version pour ce CP uniquement. Le cache n'est jamais partagé
  entre CP et la base reste la source de vérité.

---

## 5. Interface

- Entrée « Suivi financier et statistiques » dans **Paramètres**, visible
  uniquement si `currentUserRoleProvider == 'CP'`.
- Écran :
  - sélecteur de mois (flèches + calendrier, pas de mois futur) ;
  - cartes : générés, vendus, non vendus, taux de commercialisation ;
  - ventes éligibles, commission 40 %, part plateforme 60 % ;
  - commission acquise, payée, restante + avertissement si aucun paiement
    n'est suivi ;
  - résumés publiés, évolution mensuelle, meilleur jour ;
  - historique paginé avec date, titre, promotion/filière, montant,
    commission et statut.
- Même écran Flutter sur PWA, Android et iOS ; un seul backend, donc mêmes
  chiffres partout.

---

## 6. Tests

### Backend

`analytics.test_cp_financial` — **9/9 OK** :
- scénario A/B : 20 générés, 12 vendus, 8 non vendus, 60 000 CDF,
  commission 24 000 CDF, plateforme 36 000 CDF ;
- scénario C : abonnement de 9 000 CDF totalement exclu ;
- scénario D : résumé d'octobre vendu en novembre → 0 généré, 1 vendu,
  5 000 CDF, commission 2 000 CDF ;
- scénario E : remboursement exclu ;
- scénario F : isolation entre deux CP et refus étudiant/anonyme ;
- deux acheteurs du même résumé : 1 résumé vendu distinct, 2 transactions,
  montant additionné ;
- pagination, mois invalide, période > 366 jours.

Régression backend : `analytics` + `payments` + `courses` —
**81/81 OK**.

### Flutter

- `flutter analyze` : aucune erreur sur les fichiers modifiés.
- `flutter test` : **151/151 OK**.
- `flutter build web --release` : OK.
- `flutter build appbundle --release` : OK.
- AAB : `versionCode=81`, `versionName=1.1.31`, signature vérifiée,
  SHA-256 `15795ddb9e50451def4a69f59f5aedac4136dcb7d788f16be1b5fc89e067f0d9`.
- PWA live : version 1.1.31+81, chaînes « Suivi financier » présentes.

---

## 7. Déploiement effectué

- Code backend uploadé et hashes local/distant identiques :
  `analytics/*`, `courses/models.py`, `payments/models.py`, migrations.
- `manage.py check` : OK.
- mod_wsgi rechargé, `/api/health/` → 200,
  `/api/cp/financial/summary/` sans token → **401** (route active).
- PWA **1.1.31+81** déployée, `https://app.muhtasari.com/` → 200.
- Sauvegardes :
  - backend : `backup_deploy_cp_finance_20261127_134536`
  - base : `/tmp/resumecours-db-20261127_134548.sql.gz` (153 Ko, gzip OK)
  - PWA : `pwa.backup.20261127_134915`

### Migrations et Celery (résolus le 2026-11-30)

- `courses.0034…`, `payments.0011…` et `security.0006…` ont été appliquées
  avec `manage.py migrate --noinput` le 2026-11-30.
- Le worker Celery a été redémarré : `celery.service` actif, `MainPID`
  renouvelé, `inspect ping` → pong. `celery-beat` actif.

Le module financier ne dépend pas de Celery pour répondre ; le worker assure
les tâches asynchrones habituelles.

---

## 8. Limites et points d'attention

- Aucun mécanisme de paiement de commission n'existe : « déjà payée » vaut 0.
- Aucun appareil iOS/Android physique n'a été utilisé pour un test visuel ;
  le code Flutter est commun et l'AAB compile.
