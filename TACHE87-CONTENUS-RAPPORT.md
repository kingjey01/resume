# Actualisation des contenus juridiques, aide et site vitrine

Date : 2026-12-14

## Documents de référence consultés

- `TACHE86-AUDIT-STOCKAGE.md`
- `TACHE85-ESSAI-RAPPORT.md`
- `TACHE86-AUDIO-RAPPORT.md`
- `TACHE87-QUEUE-RAPPORT.md`
- `IMPLEMENTATION-REFONTE-PUBLIQUE-2026-12-13.md`
- `AUDIT-REFONTE-PUBLIQUE-2026-12-13.md`
- Code réel : `payments/trials.py`, `courses/summary_quota.py`,
  `courses/models.py` (statuts), `backup_service.dart`,
  `personal_content_store.dart`.

## Anciens contenus obsolètes identifiés

- Présentation de Muhtasari+ comme plateforme de marketplace de résumés
  achetés individuellement et de publication par des Chefs de Promotion.
- Guide CP (création/validation/publication, onboarding CP, prix individuels)
  dans À propos et sur le site vitrine.
- Conditions imposant l'achat individuel, la validation CP et le
  téléchargement désactivé pour protéger les résumés achetés.
- Politique de confidentialité centrée sur les achats et l'ancienne
  conservation « 5 ans / 7 ans » sans distinguer stockage local, traitement
  temporaire audio et sauvegardes chiffrées.
- Ancien texte « Résumé gratuit » / « Gratuits » et anciennes explications
  de lecture audio de résumés.
- Ancienne FAQ/guide indiquant que les cours dépendent de l'université et de
  la promotion du profil.

## Quatre rubriques Flutter actualisées

- `terms_of_service_screen.dart` : 14 sections — service personnel, création
  libre des cours, audio, transcription/résumé/QCM, abonnements/essai/quotas
  réels, stockage local, sauvegarde, responsabilités, limites, résiliation.
- `privacy_policy_screen.dart` : stockage local, avertissement visible sur la
  perte/changement de téléphone, sauvegarde E2EE manuelle, traitement
  temporaire Deepgram/DeepSeek, données serveur réellement conservées,
  partenaires, sécurité, droits, conservation, contact.
- `settings_screen.dart` (`_showHelpDialog`) : guide en 10 étapes (cours,
  audio, suivi, résumé/QCM, contenus locaux, abonnements, sauvegarde/restauration,
  blocage, support), sans parcours CP.
- `about_screen.dart` : espace personnel, parcours en 4 étapes, fonctionnalités
  clés et guide personnel ; suppression des guides CP et des mentions de
  marketplace.

## Site vitrine

`website/index.html` :

- Meta description et textes du hero réécrits.
- Section « Qu'est-ce que Résumé+ ? » : 6 cartes orientées espace personnel.
- Section Guide : 7 étapes (cours, audio, transcription/résumé, QCM, stockage
  local, sauvegarde/restauration, abonnements/essai/quotas).
- Politique de confidentialité et Conditions d'utilisation réécrites.
- Identité visuelle, structure, liens, sections et footer conservés.
- Aucune modification de `app.muhtasari.com` ni du site d'installation.

## Vérifications

- Flutter : **170/170 OK**.
- HTML du site vitrine : analyse syntaxique réussie.
- Recherche de résidus : plus aucune mention positive de CP/marketplace/achat
  individuel dans les quatre rubriques et le site (hors négations explicites
  « aucune autorisation CP requise »).
- Rendu visuel mobile/ordinateur à vérifier après publication.
- AAB 1.1.49 (99) signé, SHA-256 :
  `f3c609ab1ac14702f6d8b48a8687b8459d0f9d1837d0498c17d330f2fc853e01`.

## Informations nécessitant validation juridique/commerciale

- Les textes renvoient aux offres, durées et quotas affichés dans
  l'application ; aucun prix n'a été inventé.
- La formulation sur le nettoyage serveur précise qu'il intervient après
  confirmation de l'archivage local, sans garantir une suppression immédiate.
- Les délais légaux de conservation financière (7 ans) restent mentionnés
  comme conservation possible, à faire valider par un juriste.
- Les coordonnées institutionnelles existantes ont été conservées :
  jeyyeta01@gmail.com, 0996816806, www.resumeplus.org.


## Déploiement en attente

- PWA 1.1.49+99 déployée et live.
- Backend : endpoint `summary-quota` déployé ; route vérifiée (401 sans jeton), WSGI rechargé.
- Site vitrine réel : `/usr/local/apache/htdocs/muhtasari/` (www.muhtasari.com),
  fichiers sources locaux `site/index.html` et `site/confidentialite.html`.
  Les deux fichiers ont été actualisés localement ; leur publication vers
  `/usr/local/apache/htdocs/muhtasari/` est en attente d'autorisation.
- `resumeplus.org` (`/home/resume/public_html`) est un ancien site distinct,
  non modifié. La politique de confidentialité en production est servie par
  `https://muhtasari.com/confidentialite.html`.
