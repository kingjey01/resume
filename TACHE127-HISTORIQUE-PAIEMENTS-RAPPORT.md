# Historique des paiements vide — cause et correction (2026-12-20)

## Cause exacte

Dans `PurchasedSummariesNotifier.refresh()`, la fusion locale/serveur utilisée
pour « Résumé acheté » filtrait les éléments serveur avec la condition
inversée :
```dart
page.items.where((e) => e is! Map || !idsServeur.contains(e['id']))
```
Tous les paiements renvoyés par `/api/purchases/` étant dans `idsServeur`, ils
étaient **tous exclus** → l'onglet « Historique des Paiements » affichait
« Aucun historique de paiement » alors que l'API renvoyait bien les
transactions (vérifié en production : 22 achats pour le compte 43, 6 pour le
compte 46, réponses HTTP 200).

## Corrections

- `lib/features/summaries/providers/purchased_summaries_provider.dart` :
  fusion correcte — tous les éléments serveur sont conservés, seuls les
  doublons locaux/serveur sont écartés ; compteur ajusté. Corrige à la fois
  l'historique des paiements et les achats serveur dans « Résumé acheté ».
- `backend/payments/serializers.py` (`PurchaseSerializer`) enrichi :
  `title` (nom du forfait/summary/abonnement), `hour_pack_name`,
  `hour_pack_minutes`, `hour_pack_seconds`, `order_number`, `purchase_type`
  = `hour_pack` pour les forfaits, `payment_state` normalisé
  (`success`/`failed`/`cancelled`/`verification_unavailable`/`pending`).
- Flutter `purchases_screen.dart` : cartes d'historique utilisent le titre du
  forfait (`Forfait 1 heure`…), les statuts normalisés et acceptent tout `Map`
  (plus seulement `Map<String, dynamic>`).

## Tests

- Backend `payments.test_hours` + `payments.tests` : **31/31 OK**.
- Flutter : **187/187 OK**, analyse sans erreur.
