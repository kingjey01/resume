# Runbook de déploiement E2EE — Muhtasari+

Date : 2026-12-12
Statut : **préparation. Aucun déploiement, aucune purge exécutés.**
Interrupteur : `E2EE_ENABLED=False` par défaut en production.

---

## 1. Préconditions obligatoires

- [ ] Revue finale de tous les rapports E2EE (`E2EE-STEP2` à `E2EE-STEP7`).
- [ ] Validation écrite du périmètre : contenus personnels uniquement.
- [ ] Sauvegarde complète de la base et des médias, copie hors site.
- [ ] Test de restauration réussi sur une copie.
- [ ] Fenêtre de maintenance annoncée.
- [ ] `E2EE_ENABLED` reste **False** pendant tout le déploiement initial.

---

## 2. Sauvegarde avant déploiement

```bash
cd /home/jey/resumecours.gestionhospitaliare.site/backend
set -a; . ./.env; set +a
STAMP=$(date +%Y%m%d_%H%M%S)
mkdir -p /home/jey/backups/e2ee_$STAMP
pg_dump -Fc -h "$DB_HOST" -U "$DB_USER" "$DB_NAME" \
  > /home/jey/backups/e2ee_$STAMP/db.dump
sha256sum /home/jey/backups/e2ee_$STAMP/db.dump \
  > /home/jey/backups/e2ee_$STAMP/db.dump.sha256
tar czf /home/jey/backups/e2ee_$STAMP/media.tar.gz media/
sha256sum /home/jey/backups/e2ee_$STAMP/media.tar.gz \
  > /home/jey/backups/e2ee_$STAMP/media.tar.gz.sha256
pg_restore --list /home/jey/backups/e2ee_$STAMP/db.dump > /dev/null
```

Copier le dossier `e2ee_$STAMP` hors du serveur.

---

## 3. Fichiers backend à déployer

```
backend/e2ee/core.py
backend/users/models.py
backend/users/serializers.py
backend/users/views.py
backend/users/recovery_views.py
backend/users/e2ee_views.py
backend/users/e2ee_jobs.py
backend/users/e2ee_migration.py
backend/users/e2ee_audit.py
backend/users/e2ee_purge.py
backend/users/urls.py
backend/users/management/commands/e2ee_audit.py
backend/users/management/commands/e2ee_purge.py
backend/courses/views.py
backend/courses/tasks.py
backend/courses/audio_processing.py
backend/courses/models.py
backend/courses/personal.py
backend/courses/serializers.py
backend/courses/urls.py
backend/backend/settings.py          (fichier de production réel du serveur ; ajouter E2EE_ENABLED=False)
```

Migrations :

```
users.0015 → users.0023
courses.0035 → courses.0037
```

Ne pas copier `.env` ; ajouter `E2EE_ENABLED=False` dans le `.env` de production. Le serveur utilise `backend/settings.py` (module `backend.settings`), et non `resume_backend/settings_production.py`.

---

## 4. Déploiement initial (module désactivé)

1. Copier les fichiers, vérifier les empreintes.
2. `python manage.py check --settings=backend.settings`
3. `python manage.py migrate --settings=backend.settings`
4. Recharger WSGI (`touch backend/wsgi.py`).
5. Vérifier `/api/health/` et les parcours existants (catalogue, achats, QCM).
6. Vérifier `E2EE_ENABLED=False` : `/api/auth/e2ee/key/` doit répondre **503**.

Aucun contenu n'est migré ni purgé à ce stade.

---

## 5. Activation progressive

1. Passer `E2EE_ENABLED=True` dans le `.env`, redémarrer WSGI.
2. Vérifier avec un compte pilote :
   - génération d'un code de récupération ;
   - activation E2EE ;
   - génération personnelle via clé éphémère ;
   - recherche locale et sauvegarde chiffrée.
3. Surveiller : erreurs 5xx, jobs échoués, taille des blobs, logs (aucun texte).
4. Étendre par vagues (comptes pilotes, puis universités).
5. Prévoir un retour arrière : repasser `E2EE_ENABLED=False` (les blobs restent
   stockés, les endpoints se désactivent).

---

## 5bis. Rotation de clé

La rotation est disponible dans « Sécurité du compte → Rotation de la clé ».
Elle exige le code de récupération et ré-emballe tous les blobs. En cas
d'échec, rien n'est modifié. Sauvegarder la base avant toute rotation en
production.

## 6. Procédure de purge réelle (après validation écrite uniquement)

1. **Copie de production** restaurée sur une base de test.
2. Audit :
   ```bash
   python manage.py e2ee_audit > audit_avant.json
   ```
3. Dry-run :
   ```bash
   python manage.py e2ee_purge > purge_dry_run.json
   ```
4. Vérifier : `eligibles`, `ignores`, `kinds_non_purgeables`.
5. Test de restauration sur la copie : enveloppe + blob → déchiffrement.
6. Sauvegarde complète juste avant purge.
7. Validation écrite du responsable.
8. Exécution :
   ```bash
   python manage.py e2ee_purge --confirmation > purge_resultat.json
   ```
9. Audit après purge :
   ```bash
   python manage.py e2ee_audit > audit_apres.json
   ```
10. Conserver les sauvegardes et les rapports.

---

## 7. Rollback

- **Avant purge** : redéployer le code précédent et restaurer la base depuis la
  sauvegarde si nécessaire. Les blobs E2EE restentinutilisés.
- **Après purge** : seule la restauration de la sauvegarde pré-purge permet de
  retrouver les textes en clair. La purge est irréversible.
- Le feature flag permet de désactiver l'UI/API E2EE sans toucher aux données.

---

## 8. Sauvegardes historiques

Les sauvegardes PostgreSQL antérieures à la purge contiennent encore des
textes personnels en clair. Elles ne peuvent pas être réécrites.

- Documenter leur emplacement, leur date et leur durée de conservation.
- Restreindre leur accès.
- Ne pas les inclure dans un partage ou un export.
- Prévoir leur destruction selon la politique de rétention légale.

---

## 9. Checklist Go / No-Go

- [ ] Sauvegarde + SHA-256 + copie hors site
- [ ] Restauration testée
- [ ] Migrations vérifiées sur copie
- [ ] `E2EE_ENABLED=False` au déploiement
- [ ] Parcours existants non régressés
- [ ] Audit et purge dry-run revus
- [ ] Validation écrite avant `--confirmation`
- [ ] Rapports E2EE archivés
