# Isolation des comptes — sessions, jetons et courses async (audit approfondi)

Date : 2026-12-18

## Causes racines trouvées

1. **Jetons mis en cache par instance ApiService** : chaque écran crée son
   `ApiService()` et mémorisait `_currentAccessToken`. Après changement de
   compte, les anciennes instances continuaient d'envoyer le jeton du compte
   précédent (et pouvaient recevoir ses données) jusqu'à un 401. Seule
   l'instance du provider racine était vidée au logout.
2. **Courses d'authentification** : `AuthNotifier._loadCurrentUser`,
   `refreshUser`, `refreshCurrentUser` n'avaient aucune génération de session.
   Une requête `/auth/user/` du compte A terminée après la connexion de B
   pouvait appeler `AccountScope.bind(A)` et remettre l'état A (inversion A/B).
   L'écran OTP faisait `AccountScope.bind(...)` puis `refreshUser()` non
   attendu, sans invalider les autres instances API.
3. **Cache de profil global non protégé** : `AuthRepository.getCurrentUser`
   mettait en cache le profil reçu même si le jeton avait changé pendant la
   requête (profil A en cache pendant session B → repli hors-ligne sur A).
4. **État des providers non purgé** : `summaryFeedProvider` n'était pas
   invalidé au changement d'utilisateur ; le polling de notifications de
   l'ancien compte n'était pas arrêté au logout.
5. Filtrage local déjà en place (BD SQLite par compte, clés Web préfixées,
   `owner_id`/`author_user`, garde de compte dans `SummaryFeedNotifier`,
   `recentSummariesProvider`, `HomeScreen._loadCourses`, archivage) conservé.

## Corrections

- `ApiService` : génération de session statique
  (`invalidateAllSessionCaches`) ; chaque instance recharge le jeton depuis le
  stockage dès que la génération change — aucun ancien jeton n'est réutilisé.
- `AccountScope.bind/clear` invalident tous les caches de jetons.
- `AuthNotifier` : compteur `_generation` ; `_loadCurrentUser`, `refreshUser`
  et `refreshCurrentUser` ignorent toute réponse si la génération a changé ;
  nouveau `loginAs(user)` (utilisé par l'OTP) qui incrémente la génération,
  invalide les caches API, lie le compte local et publie l'état ;
  `logout()` incrémente la génération, arrête le polling de notifications,
  efface le compte local avant les appels réseau.
- `AuthRepository.getCurrentUser` et `AuthNotifier` : lecture de l'identité
  `user_id` dans le JWT (`token_utils.dart`) ; le profil est ignoré et non mis
  en cache si le jeton a changé ou si `user.id` ≠ `user_id` du jeton ; le repli
  sur profil en cache vérifie aussi cette correspondance.
- `main.dart` : `summaryFeedProvider` invalidé au changement d'utilisateur en
  plus des autres providers.

## Tests

- Nouveau `test/auth_session_isolation_test.dart` :
  - JWT factice → `user_id` extrait ;
  - requête d'initialisation du compte A terminée après `loginAs(B)` → état et
    compte local restent B ;
  - `refreshUser()` lancé pour A, B connecté entre-temps, A répond en retard →
    état et compte local restent B ;
  - logout → état null et compte local null.
- Flutter complet : **187/187 OK** ; analyse sans erreur.
- Scénarios réels A/B/A/B multi-rafraîchissements à confirmer sur appareils
  après publication (les tests couvrent les courses critiques).
