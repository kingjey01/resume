# Commissions, paiements et tableaux de bord

Date : 2026-12-03
Version PWA/Android : **1.1.33+83**.

---

## 1. Audit et réutilisation

- Module financier CP existant conservé et adapté (`analytics/cp_financial.py`).
- Modèles `Purchase`/`Summary`/`UserProfile` réutilisés.
- Abonnements toujours exclus : `Purchase.summary` non nul et `service` nul.
- Aucun changement aux règles de vente, validation, publication ou abonnement.

---

## 2. Commissions paramétrables et historisées

Nouveau modèle `analytics.CommissionRate` :
- `cp_rate` (défaut 30 %), `president_rate` (10 %), `platform_rate` (60 %) ;
- `effective_from` : date d'effet ;
- validation stricte : somme exactement 100 %, taux positifs ;
- administration Django : un barème existant n'est pas modifiable ; on ajoute
  un nouveau barème, ce qui conserve l'historique ;
- chaque vente utilise le barème actif à sa date de confirmation
  (`completed_at`, repli `created_at`).

Migration de seed : 30 / 10 / 60 à effet du 2026-01-01.

---

## 3. Mandats des présidents

Nouveau modèle `PresidentMandate` :
- président (User), université, année académique, début, fin nullable ;
- validation anti-chevauchement par université ;
- administration Django pour créer/modifier les mandats ;
- une vente est attribuée au président dont le mandat couvre la date de
  confirmation ; aucun mandat rétroactif.

---

## 4. Interface CP adaptée

- Taux affiché dynamiquement (30 % par défaut), plus de 40 % codé en dur.
- Commission acquise = barème historique ; part plateforme = 60 % configuré.
- Payé / reste à payer / statut (`non payé`, `partiellement payé`, `payé
  intégralement`).
- Date, référence et montant des paiements confirmés.
- Les abonnements restent exclus.
- Écran Flutter commun PWA/Android/iOS.

---

## 5. Paiements et notifications

Modèle `CommissionPayment` :
- bénéficiaire CP ou président, université pour le président, période, montant,
  référence unique, note, `confirmed_at` ;
- non confirmé = jamais compté ;
- administration Django, action « Confirmer les paiements sélectionnés » ;
- refus si le montant dépasse le solde restant (CP/président) ;
- confirmation → notification `payment` + FCM au bénéficiaire, avec période,
  montant, statut et solde restant ;
- historique conservé, paiements CP et président indépendants.

---

## 6. Tableau de bord président

Espace web autonome :
- `/president-login/`
- `/president-dashboard/`

Avec session Django, limité aux mandats du président :
université, année, CP concernés, ventes/chiffre d'affaires, commission 10 %,
performances par CP, paiements et mandats. Filtre mensuel.

---

## 7. APIs

```
GET /api/cp/financial/summary/
GET /api/cp/financial/sales/
GET /api/cp/financial/pdf/

GET /api/president/financial/summary/
GET /api/president/financial/sales/
GET /api/president/financial/pdf/
```

Permissions CP/président vérifiées côté backend, filtrage sur l'utilisateur
connecté et ses mandats. PDF générés depuis les mêmes services que les APIs
(aucun calcul parallèle), avec période et date de génération.

---

## 8. Migrations

```
analytics.0001_initial
analytics.0002_seed_commission_rate
```

`analytics` n'avait pas de migrations auparavant. Les migrations ont été
appliquées en production. La dépendance `reportlab==4.2.5` (compatible
Python 3.9 du serveur) a été ajoutée et installée.

---

## 9. Tests

- Backend commissions/CP/président/paiements/PDF : **55/55 OK**.
- Scénarios : 30 % CP, 10 % président, 60 % plateforme ; abonnements exclus ;
  ventes historiques ; taux historiques ; paiements partiels ; refus de
  dépassement ; isolation CP/président ; PDF ; dashboard web.
- Flutter : **151/151 OK**, analyze sans erreur.
- Builds : PWA **1.1.33+83**, AAB versionCode 83 / 1.1.33, signature vérifiée.
- AAB SHA-256 : `6cb2bb4cb762b589b406edbac14fe7f6f29eebcd966981c55d43ceeec6111522`.

---

## 10. Déploiement

- Backend uploadé et vérifié ; `manage.py check` OK.
- Migrations appliquées ; taux seed 30/10/60 présent en base.
- `/president-login/` → 200 ; `/api/cp/financial/pdf/` sans token → 401 ;
  `/api/health/` → 200.
- PWA **1.1.33+83** live ; AAB disponible localement, **non envoyé sur Google
  Play**.
- Celery redémarré : worker actif, `ping` → pong.
- Sauvegardes :
  - `backup_deploy_commissions_20261203_091532`
  - `pwa.backup.20261203_092942`

---

## 11. Dashboard admin et confirmation des paiements

- Le dashboard `/admin-dashboard/` possède maintenant un onglet
  **Commissions** avec :
  - cartes : ventes, commissions CP/présidents, part plateforme, payé/reste ;
  - filtres combinables université / président / CP ;
  - tableaux par CP et par président avec statut de paiement.
- Accès direct depuis le header vers `/admin/analytics/commissionpayment/`
  (paiements) et `/admin/analytics/commissionrate/` (barèmes).

### Confirmer un paiement

1. Se connecter à `/admin/` avec un compte staff/superuser.
2. Ouvrir **Paiements de commission**.
3. Créer un paiement : type CP/président, bénéficiaire, université pour un
   président, période, montant, référence ; laisser « Confirmé le » vide.
4. Cocher le paiement puis exécuter l'action
   **« Confirmer les paiements sélectionnés »**.
5. Le système vérifie le solde restant, confirme le paiement, crée la
   notification et envoie le FCM. Un montant supérieur au solde est refusé.

Un paiement non confirmé n'est jamais compté dans les montants payés.

## 12. Points restant à compléter

- Le rapport PDF global administrateur (filtres globaux) n'est pas inclus :
  les PDF CP et président sont opérationnels.
- Aucun test sur appareil iOS/Android physique.
- Les comptes présidents sont créés par l'administration et doivent recevoir
  un mandat.
