# Paiement local (réponse vide FlexPay) et photo production (2026-12-20)

## Paiement local

- Cause du message « Paiement refusé par le fournisseur » : FlexPay répond
  **HTTP 200 avec un corps vide** pour le numéro testé `243984309318`
  (`code=None`, aucun `orderNumber`) ; l'ancien code classait toute réponse
  sans `code=0` comme refus définitif.
- `hours_views.py` : une réponse HTTP 200 vide/inexploitable (sans champ `code`)
  n'est plus un refus : l'achat reste `pending`, réponse **202**
  `provider_unavailable` avec note de vérification. Seul un refus explicite
  (`code` fourni ≠ 0) passe en `failed` avec le message du fournisseur.
- Callback en local : lorsque `DEBUG=True`, l'URL de callback est construite
  depuis l'hôte public de la requête (tunnel `*.trycloudflare.com`, HTTPS) au
  lieu du domaine de production — le callback revient au backend local.
- Rappel : le numéro `098…` ne déclenche aucun prompt FlexPay (corps vide) ;
  utiliser un numéro Mobile Money valide supporté (081/082, 089, 099/097).

## Photo de profil en production

- Derniers contrôles : les `PUT /api/auth/profile/update/` reçoivent 200, les
  fichiers sont créés dans `media/profile_pictures` et la base pointe le
  dernier fichier pour le compte concerné (ex. user 43 → `profile_gnTC56I.jpg`).
- Les correctifs complets d'instrumentation/validation (`PROFILE_*`,
  validation Pillow, suppression ancienne photo, HTTPS) de TACHE119 ne sont
  **pas encore déployés** en production (seul `users/serializers.py` l'a été).
  Le déploiement de `users/views.py` + PWA 1.1.94 est nécessaire pour obtenir
  les logs précis en cas d'échec restant.

## Déploiement 1.1.94 (2026-12-20)

- Backend : `users/views.py` (logs PROFILE_*, validation Pillow/type/taille,
  contrôle stockage, suppression ancienne photo, erreurs explicites) et
  `payments/hours_views.py` (réponse 200 vide → pending 202, callback DEBUG
  local) copiés ; WSGI rechargé, `/api/health/` 200.
- PWA **1.1.94+144** live (`version.json` vérifié, accueil 200), bundle
  production sans URL de tunnel.
- Le serveur local `http://127.0.0.1:8081` continue de servir le bundle pointé
  vers le tunnel local pour les tests.
