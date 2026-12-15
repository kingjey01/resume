from django.contrib.auth.models import User
from django.db import models
from django.conf import settings
import secrets
import string
from courses.models import Universite, Promotion, Filiere
from .utils import is_test_phone


class UserProfile(models.Model):
    GROUPE_CHOICES = [
        ('ETUDIANT', 'Étudiant'),
        ('CP', 'Chef de Promotion'),
        ('ADMIN', 'Administrateur'),
        ('Prof', 'Professeur')
    ]
    
    user = models.OneToOneField(User, on_delete=models.CASCADE, related_name='profile')
    groupe = models.CharField(max_length=20, choices=GROUPE_CHOICES, default='ETUDIANT')
    # Source de vérité UNIQUE pour détecter le premier accès CP.
    # - False par défaut : tant que False, le CP doit faire l'onboarding.
    # - Mis à True UNIQUEMENT par le backend, dans une transaction,
    #   quand l'onboarding CP (professeur + cours + association) est terminé.
    cp_onboarding_completed = models.BooleanField(
        default=False,
        help_text="Source de vérité : le CP a-t-il terminé son onboarding ?"
    )
    phone = models.CharField(max_length=20, blank=True, null=True)
    # Identifiant public permanent, indépendant du téléphone (ex. XS45).
    # Généré une seule fois côté serveur, jamais modifiable par le client.
    public_id = models.CharField(
        max_length=8, unique=True, null=True, blank=True, editable=False,
        help_text="Identifiant public permanent affiché dans l'application.",
    )
    # Langue d'interface préférée (facultative, défaut français).
    preferred_language = models.CharField(
        max_length=5,
        choices=[('fr', 'Français'), ('en', 'English'), ('sw', 'Kiswahili')],
        default='fr',
        help_text="Langue préférée de l'utilisateur.",
    )
    # Tâche 71 — jeton stable transmis à StoreKit (`appAccountToken`) pour
    # rattacher une notification Apple au compte avant toute validation client.
    apple_app_account_token = models.UUIDField(
        null=True, blank=True, unique=True, db_index=True,
        help_text="UUID stable dérivé du compte, utilisé par Apple IAP",
    )
    profile_picture = models.ImageField(upload_to='profile_pictures/', blank=True, null=True)
    
    # Relations vers les nouvelles tables
    universite = models.ForeignKey(Universite, on_delete=models.SET_NULL, blank=True, null=True)
    promotion = models.ForeignKey(Promotion, on_delete=models.SET_NULL, blank=True, null=True)
    filiere = models.ForeignKey(Filiere, on_delete=models.SET_NULL, blank=True, null=True)
    # Saisie libre du parcours personnel : ne dépend pas des référentiels Django.
    universite_libre = models.CharField(max_length=200, blank=True, default='')
    filiere_libre = models.CharField(max_length=200, blank=True, default='')
    promotion_libre = models.CharField(max_length=200, blank=True, default='')
    academic_year = models.ForeignKey(
        'courses.AcademicYear', on_delete=models.SET_NULL,
        null=True, blank=True, related_name='profiles',
    )
    profile_update_required = models.BooleanField(
        default=False,
        help_text='Le profil doit être actualisé après clôture d’année.',
    )
    # Code de récupération personnel (affiché une seule fois, stocké haché).
    recovery_code_hash = models.CharField(
        max_length=128, blank=True, default='',
        help_text="Hash du code de récupération ; jamais le code en clair.",
    )
    recovery_code_created_at = models.DateTimeField(null=True, blank=True)
    
    points = models.IntegerField(default=0)  # Gamification

    # ─── Parrainage ───────────────────────────────────────────────────────
    # Relation définitive après validation OTP : jamais modifiable par le client.
    referred_by = models.ForeignKey(
        'self', on_delete=models.SET_NULL, null=True, blank=True,
        related_name='referrals',
        help_text="Compte parrain (identifiant public saisi à l'inscription).",
    )
    referral_pending_code = models.CharField(
        max_length=16, blank=True, default='',
        help_text="Code parrain saisi avant validation OTP (en attente).",
    )
    referral_locked = models.BooleanField(
        default=False,
        help_text="Le parrainage est définitif après validation OTP.",
    )
    # Crédits de générations de résumés gagnés par parrainage. S'ajoutent aux
    # quotas d'abonnement/essai sans les remplacer ni les réduire.
    summary_bonus_credits = models.PositiveIntegerField(default=0)
    
    # Champs pour la réinitialisation de mot de passe
    reset_code = models.CharField(max_length=6, blank=True, null=True)
    reset_code_expires = models.DateTimeField(blank=True, null=True)
    reset_token = models.CharField(max_length=100, blank=True, null=True)
    reset_token_expires = models.DateTimeField(blank=True, null=True)
    
    # Champs pour l'authentification OTP
    # otp_code contient le HASH du code (jamais le code en clair, TACHES.md).
    # Longueur : hash sha256 hex (64 caractères).
    otp_code = models.CharField(max_length=64, blank=True, null=True)
    otp_expires = models.DateTimeField(blank=True, null=True)
    otp_verified = models.BooleanField(default=False)
    otp_attempts = models.IntegerField(default=0)
    
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return f"{self.user.username} - {self.get_groupe_display()}"

    @classmethod
    def generer_public_id(cls):
        """Identifiant public court et lisible (ex. 0001A, 00DB, 008C).

        Alphanumérique majuscule, sans lien avec le téléphone ; la contrainte
        unique en base reste l'arbitre final, on réessaie en cas de collision.
        """
        alphabet = '0123456789ABCDEFGHJKLMNPQRSTUVWXYZ'
        for _ in range(200):
            code = ''.join(secrets.choice(alphabet) for _ in range(5))
            if not cls.objects.filter(public_id=code).exists():
                return code
        raise RuntimeError("Impossible de générer un identifiant public unique")

    def save(self, *args, **kwargs):
        # L'identifiant public est attribué à la première sauvegarde et ne
        # change plus jamais, même si le téléphone ou le nom change.
        if not self.public_id:
            self.public_id = self.generer_public_id()
            update_fields = kwargs.get('update_fields')
            if update_fields is not None:
                kwargs['update_fields'] = set(update_fields) | {'public_id'}
        super().save(*args, **kwargs)
    
    @property
    def is_cp(self):
        return self.groupe == 'CP'
    
    @property
    def is_admin(self):
        return self.groupe == 'ADMIN'
    
    @property
    def is_etudiant(self):
        return self.groupe == 'ETUDIANT'
    
    def can_create_summary(self):
        """Vérifie si l'utilisateur peut créer des résumés"""
        return self.groupe in ['CP', 'ADMIN']
    
    def has_free_access(self):
        """Vérifie si l'utilisateur a accès gratuit aux résumés"""
        return self.groupe in ['CP', 'ADMIN']
    
    def generate_otp(self):
        """Génère un code OTP aléatoire et définit l'expiration.

        Le code CLAIR est retourné (pour l'envoi SMS / le mode test) mais
        seul son HASH est stocké en base (TACHES.md : pas d'OTP en clair).
        """
        import random
        from django.utils import timezone
        from datetime import timedelta
        from .utils import hash_otp

        # Générer un code OTP aléatoire à 4 chiffres
        code = str(random.randint(1000, 9999))
        self.otp_code = hash_otp(code)
        self.otp_expires = timezone.now() + timedelta(minutes=10)
        self.otp_verified = False
        self.otp_attempts = 0
        self.save()
        return code

    def verify_otp(self, code):
        """Vérifie le code OTP (comparaison par hash, usage unique)"""
        import hmac
        from django.utils import timezone
        from .utils import hash_otp

        if not self.otp_code or not self.otp_expires:
            return False

        if timezone.now() > self.otp_expires:
            return False

        if self.otp_attempts >= settings.OTP_MAX_VERIFY_ATTEMPTS:
            return False

        # Accepter le vrai code OTP. Le code de test "1234" n'est accepté que :
        #  - en mode DEBUG (développement), OU
        #  - en mode de test Google Play (OTP_TEST_MODE) pour les numéros
        #    configurés dans OTP_TEST_PHONE_NUMBERS.
        # Jamais pour les utilisateurs réels en production.
        accepts_test_code = code == "1234" and (
            settings.DEBUG or is_test_phone(self.phone)
        )
        if accepts_test_code or hmac.compare_digest(self.otp_code, hash_otp(code)):
            self.otp_verified = True
            self.otp_code = None
            self.otp_expires = None
            self.otp_attempts = 0
            self.save()
            return True
        else:
            self.otp_attempts += 1
            self.save()
            return False
    
    def reset_otp(self):
        """Remet à zéro les données OTP"""
        self.otp_code = None
        self.otp_expires = None
        self.otp_verified = False
        self.otp_attempts = 0
        self.save()

    def has_active_subscription(self):
        """
        Vérifie si l'utilisateur a un abonnement actif pour n'importe quel service.
        L'abonnement est obligatoire pour TOUS les utilisateurs (y compris CP et ADMIN).
        """
        from payments.models import Abonnement
        from django.utils import timezone

        now = timezone.now()
        # Rechercher un abonnement dont la période de validité couvre 'maintenant' et est actif
        return Abonnement.objects.filter(
            user=self.user,
            status='active',
            date_debut__lte=now,
            date_fin__gte=now
        ).exists()

    class Meta:
        verbose_name = "Profil Utilisateur"
        verbose_name_plural = "Profils Utilisateurs"


class CPRequest(models.Model):
    """
    Demande d'un utilisateur pour devenir CP (Chef de Promotion).

    Règles :
    - Un utilisateur nouvellement inscrit est toujours étudiant.
    - Il peut demander à devenir CP via un formulaire.
    - Une seule demande en attente par utilisateur.
    - Statut initial : 'pending' (En attente).
    """
    STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('approved', 'Approuvée'),
        ('rejected', 'Refusée'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE,
        related_name='cp_requests',
        help_text="Utilisateur qui fait la demande"
    )
    email = models.EmailField(
        blank=True,
        help_text="Email du candidat pour les notifications d'approbation/refus"
    )
    phone = models.CharField(
        max_length=20, blank=True, default='',
        help_text="Numéro de téléphone du candidat (prérempli depuis le profil, modifiable)"
    )
    motivation = models.TextField(
        blank=True,
        help_text="Motivation du candidat (pourquoi devenir CP)"
    )
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default='pending'
    )
    admin_comment = models.TextField(
        blank=True, null=True,
        help_text="Commentaire de l'administrateur (approbation/refus)"
    )
    created_at = models.DateTimeField(auto_now_add=True)
    processed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        verbose_name = "Demande CP"
        verbose_name_plural = "Demandes CP"
        ordering = ['-created_at']

    def __str__(self):
        return f"Demande CP - {self.user.username} ({self.status})"

    @property
    def is_pending(self):
        return self.status == 'pending'


class AccountRecovery(models.Model):
    """Session temporaire de récupération de compte sur un nouveau téléphone.

    Le client prouve d'abord l'identifiant public + le code de récupération,
    reçoit un jeton temporaire, puis valide un OTP envoyé sur le NOUVEAU
    numéro. Le téléphone n'est modifié qu'après ces deux preuves.
    """
    profile = models.ForeignKey(
        UserProfile, on_delete=models.CASCADE, related_name='recoveries',
    )
    token_hash = models.CharField(max_length=64, unique=True, db_index=True)
    phone = models.CharField(max_length=20, blank=True, default='')
    otp_hash = models.CharField(max_length=64, blank=True, default='')
    otp_expires = models.DateTimeField(null=True, blank=True)
    attempts = models.PositiveIntegerField(default=0)
    expires_at = models.DateTimeField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "Récupération de compte"
        verbose_name_plural = "Récupérations de compte"
        ordering = ['-created_at']


class EncryptedBackup(models.Model):
    """Sauvegarde chiffrée côté application : le serveur stocke un blob opaque.

    Le sel et le chiffré sont nécessaires à la restauration ; la clé dérive du
    code de récupération personnel et n'est jamais transmise au serveur.
    """
    user = models.OneToOneField(
        User, on_delete=models.CASCADE, related_name='encrypted_backup',
    )
    salt = models.CharField(max_length=64)
    ciphertext = models.FileField(upload_to='encrypted_backups/%Y/%m/')
    sha256 = models.CharField(max_length=64)
    size = models.PositiveBigIntegerField(default=0)
    version = models.PositiveIntegerField(default=1)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Sauvegarde chiffrée"
        verbose_name_plural = "Sauvegardes chiffrées"


class UserKeyEnvelope(models.Model):
    """Enveloppe E2EE de la clé maître utilisateur (UMK).

    Le serveur ne stocke que l'enveloppe chiffrée : sel Argon2id, paramètres
    de dérivation, UMK emballée par la KEK et nonce. Il ne peut jamais
    déballer l'UMK sans le secret de récupération, qui ne quitte pas les
    appareils de l'utilisateur.
    """
    user = models.OneToOneField(
        User, on_delete=models.CASCADE, related_name='key_envelope',
    )
    owner_public_id = models.CharField(max_length=8)
    key_version = models.PositiveIntegerField(default=1)
    format = models.CharField(max_length=40, default='muhtasari-e2ee-key-v1')
    kdf = models.JSONField()
    wrapped_umk = models.TextField()
    wrap_nonce = models.CharField(max_length=32)
    # SHA-256 de « muhtasari-e2ee-verifier-v1|UMK » : preuve de possession sans
    # jamais stocker l'UMK elle-même (256 bits → non inversible).
    verifier_hash = models.CharField(max_length=64)
    # SHA-256 de HKDF(UMK, « rotation-auth ») : autorise une rotation de clé
    # sans que le serveur ne voie jamais l'UMK.
    rotation_verifier_hash = models.CharField(max_length=64, blank=True, default='')
    activated_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Enveloppe de clé E2EE"
        verbose_name_plural = "Enveloppes de clé E2EE"

    def __str__(self):
        return f"{self.user.username} — clé v{self.key_version}"


class EncryptedContent(models.Model):
    """Blob E2EE d'un contenu personnel. Aucun champ en clair.

    Le serveur stocke le chiffré, la CEK emballée et les métadonnées
    strictement nécessaires à la synchronisation. Il ne détient ni l'UMK ni la
    KEK et ne peut donc pas déchiffrer ce contenu.
    """
    KINDS = [
        ('summary', 'Résumé'),
        ('transcription', 'Transcription'),
        ('exercise', 'QCM'),
        ('attempt', 'Tentative'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='encrypted_contents',
    )
    content_id = models.UUIDField(db_index=True)
    kind = models.CharField(max_length=20, choices=KINDS)
    format = models.CharField(max_length=40, default='muhtasari-e2ee-content-v1')
    key_version = models.PositiveIntegerField(default=1)
    nonce = models.CharField(max_length=32)
    ciphertext = models.TextField(blank=True, default='')
    wrapped_cek = models.CharField(max_length=128, blank=True, default='')
    wrap_nonce = models.CharField(max_length=32, blank=True, default='')
    sha256 = models.CharField(max_length=64, blank=True, default='')
    size = models.PositiveIntegerField(default=0)
    client_updated_at = models.DateTimeField(null=True, blank=True)
    deleted = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Contenu chiffré E2EE"
        verbose_name_plural = "Contenus chiffrés E2EE"
        ordering = ['-updated_at']
        constraints = [
            models.UniqueConstraint(
                fields=['user', 'content_id'],
                name='e2ee_content_owner_unique',
            ),
        ]
        indexes = [
            models.Index(fields=['user', 'updated_at'],
                         name='e2ee_content_user_updated_idx'),
            models.Index(fields=['user', 'kind'],
                         name='e2ee_content_user_kind_idx'),
        ]

    def __str__(self):
        return f"{self.user_id} — {self.kind} — {self.content_id}"


class EphemeralJob(models.Model):
    """Résultat IA chiffré pour une génération personnelle.

    Le texte en clair n'est jamais stocké : la tâche l'encrypte pour la clé
    publique éphémère fournie par le client, puis purge les temporaires.
    """
    STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('completed', 'Terminé'),
        ('consumed', 'Consommé'),
        ('failed', 'Échoué'),
        ('expired', 'Expiré'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='ephemeral_jobs',
    )
    job_id = models.UUIDField(unique=True, db_index=True)
    session_id = models.IntegerField(db_index=True)
    client_public_key = models.CharField(max_length=64)
    server_public_key = models.CharField(max_length=64, blank=True, default='')
    nonce = models.CharField(max_length=32, blank=True, default='')
    ciphertext = models.TextField(blank=True, default='')
    signature = models.CharField(max_length=128, blank=True, default='')
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default='pending',
    )
    error = models.CharField(max_length=255, blank=True, default='')
    expires_at = models.DateTimeField()
    consumed_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "Job E2EE éphémère"
        verbose_name_plural = "Jobs E2EE éphémères"
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['user', 'status'], name='e2ee_job_user_status_idx'),
        ]


class E2EEMigrationRecord(models.Model):
    """Suivi de la migration assistée d'un contenu personnel existant.

    L'original en clair reste intact tant que la migration n'est pas validée ;
    aucune purge n'est effectuée par cette étape.
    """
    KINDS = [
        ('summary', 'Résumé'),
        ('transcription', 'Transcription'),
        ('exercise', 'QCM'),
        ('attempt', 'Tentative'),
    ]
    STATUS_CHOICES = [
        ('pending', 'À migrer'),
        ('exported', 'Exporté au client'),
        ('verified', 'Chiffré et vérifié'),
        ('skipped', 'Ignoré'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='e2ee_migration_records',
    )
    kind = models.CharField(max_length=20, choices=KINDS)
    source_id = models.IntegerField()
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default='pending',
    )
    content_id = models.UUIDField(null=True, blank=True)
    error = models.CharField(max_length=255, blank=True, default='')
    exported_at = models.DateTimeField(null=True, blank=True)
    verified_at = models.DateTimeField(null=True, blank=True)
    purged_at = models.DateTimeField(
        null=True, blank=True,
        help_text="Date de suppression de l'original en clair (après validation).",
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Migration E2EE"
        verbose_name_plural = "Migrations E2EE"
        ordering = ['kind', 'source_id']
        constraints = [
            models.UniqueConstraint(
                fields=['user', 'kind', 'source_id'],
                name='e2ee_migration_user_source_unique',
            ),
        ]
        indexes = [
            models.Index(fields=['user', 'status'],
                         name='e2ee_migration_user_status_idx'),
        ]
