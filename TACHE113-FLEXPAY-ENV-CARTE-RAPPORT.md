# FlexPay ne reçoit pas les requêtes + carte sans interface — rapport

Date : 2026-12-18

## Cause exacte trouvée

Vérification des valeurs effectives en production (sans afficher aucun secret) :

```
api_url= https://backend.flexpay.cd/api/rest/v1/paymentService
check_url= https://apicheck.flexpaie.com/api/rest/v1/check/{order_number}
token_present= True
```

`FLEXPAY_API_URL` est défini dans `backend/.env` avec l'**ancienne URL**
`backend.flexpay.cd`, qui écrase la nouvelle valeur par défaut
`corporateapi.flexpay.cd` ajoutée dans `settings.py`. Cette ancienne adresse
est injoignable depuis le VPS (timeout) : aucune requête n'atteint donc le
fournisseur, l'initiation renvoie 202 « vérification en cours » sans
`payment_url`, et l'interface carte n'a rien à ouvrir.

## Corrections

1. **Journaux de diagnostic FlexPay** (sans aucun secret, ni en-tête
   Authorization, ni token) :
   - `payments/hours_views.py` et `payments/flexpay_integration.py` :
     `[FlexPay][init] ref=… endpoint=… type=… method=… amount=… currency=…
     token_present=… keys=[…] callback_url=…`
     puis `http=… duration=… code=… message=… orderNumber=… url_present=…` ;
     en erreur : `ERREUR/TIMEOUT endpoint=… type=… message=…` (200 car. max).
   - Permet de distinguer immédiatement : URL incorrecte, token absent,
     timeout réseau, refus fournisseur, réponse sans `url` carte.
2. **Configuration à corriger en production** : remplacer dans `backend/.env`
   la ligne `FLEXPAY_API_URL=https://backend.flexpay.cd/api/rest/v1/paymentService`
   par `FLEXPAY_API_URL=https://corporateapi.flexpay.cd/api/rest/v1/paymentService`.
   Le token, le code marchand et les autres clés restent strictement
   inchangés.
3. **Flutter** (`HourCreditsScreen`) : si la carte est choisie et qu'aucune
   URL de paiement n'est reçue, un message explicite s'affiche (au lieu d'un
   silence) ; si `launchUrl` échoue, l'URL est indiquée pour réessayer.
   L'écran de suivi centralisé reste ouvert.

## Tests

- Backend `payments.test_hours` + `tests_reconciliation` : 34/34 OK.
- Flutter : analyse sans erreur ; tests à rejouer (185).

## Après déploiement

- Consulter les logs serveur pour voir `[FlexPay][init] endpoint=…` confirmer
  le bon domaine, puis `code=0 orderNumber=… url_present=True` Pour carte.
- Vérifier avec le vrai jeton que `apicheck.flexpaie.com` authentifie
  correctement (réponse code/transaction) sans exposer le token.

## Déploiement 1.1.88 (2026-12-18)

- Backend : `hours_views.py`, `flexpay_integration.py` (logs `[FlexPay][init]`
  sans secret) copiés ; `backend/.env` production : URL FlexPay remplacée par
  `https://corporateapi.flexpay.cd/api/rest/v1/paymentService` (1 remplacement,
  clés/token inchangés).
- Valeurs effectives vérifiées : `api_url=corporateapi.flexpay.cd`,
  `check_url=apicheck.flexpaie.com`, `token_present=True`.
- WSGI rechargé, `/api/health/` 200 ; worker Celery redémarré (1 node online).
- PWA **1.1.88+138** live (`version.json` vérifié, accueil 200).

## Correctif numéro Mobile Money + visibilité carte (1.1.89)

- **Logs analysés** : `code=1 message=Le format du numéro de téléphone ne
  correspond pas` provenait du paiement **Mobile Money** : `hours_views.py`
  envoyait `09xxxxxxxx` (format local) alors que FlexPay attend le format
  international sans `+` (`2439xxxxxxxx`, 12 chiffres), comme le faisait déjà
  l'abonnement. Converti et validé côté serveur ; test ajouté
  (`phone == 243996816806`, `type == 1`).
- Logs enrichis : `phone_len`, `phone_intl` (sans numéro complet).
- Interface forfaits : choix Mobile Money / **Carte bancaire** présenté en
  deux choix empilés (chips) au lieu d'un segmented control, plus lisible sur
  petit écran. Rappel : la carte n'est disponible que dans la version 1.1.85+
  (fermer complètement la PWA / mettre à jour l'APK pour la voir).
- Tests backend `test_hours` : 14/14 OK ; Flutter 185/185 OK.

## Normalisation complète des numéros FlexPay (2026-12-18)

- Nouveau `normaliser_numero_flexpay` (`payments/beneficiary.py`) :
  accepte `0996816806`, `996816806`, `243996816806`, `+243996816806`,
  `00243996816806`, avec espaces/tirets/points/parenthèses ; transforme en
  `243XXXXXXXXX` (12 chiffres, mobile 8/9) ou refuse avant tout appel.
- Utilisé par l'achat des forfaits d'heures **et** l'initiation d'abonnement :
  validation/transformation côté serveur avant FlexPay ; numéro invalide →
  400 avec formats acceptés, aucune requête réseau envoyée.
- Tests : 60/60 OK (formats valides, invalides, payload `243996816806`,
  numéro invalide → 400 sans appel FlexPay).
