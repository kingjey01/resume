from django.db import models
from django.contrib.auth.models import User
from django.utils import timezone


class Promotion(models.Model):
    nom = models.CharField(max_length=50)  # L1, L2, L3, M1, M2
    annee = models.IntegerField(blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    
    def __str__(self):
        if self.annee:
            return f"{self.nom} - {self.annee}"
        return self.nom
    
    class Meta:
        verbose_name = "Promotion"
        verbose_name_plural = "Promotions"
        ordering = ['nom']


class Filiere(models.Model):
    nom = models.CharField(max_length=200)
    description = models.TextField(blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    promotions = models.ManyToManyField(
        Promotion,
        related_name='filieres',
        blank=True
    )
    
    def __str__(self):
        return self.nom
    
    class Meta:
        verbose_name = "Filière"
        verbose_name_plural = "Filières"
        ordering = ['nom']


class Universite(models.Model):
    nom = models.CharField(max_length=200, unique=True)
    adresse = models.TextField(blank=True, null=True)
    filieres = models.ManyToManyField(
        Filiere,
        related_name='universites',
        blank=True
    )
    created_at = models.DateTimeField(auto_now_add=True)
    
    def __str__(self):
        return self.nom
    
    class Meta:
        verbose_name = "Université"
        verbose_name_plural = "Universités"
        ordering = ['nom']


class ProfesseurFilieres(models.Model):
    professeur = models.ForeignKey('Professeur', on_delete=models.CASCADE)
    filiere = models.ForeignKey(Filiere, on_delete=models.CASCADE)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = 'courses_professeur_filieres'
        managed = False
        unique_together = ('professeur', 'filiere')
        verbose_name = "Relation Professeur-Filière"
        verbose_name_plural = "Relations Professeur-Filières"

    def __str__(self):
        return f"{self.professeur} - {self.filiere}"


class AcademicYear(models.Model):
    """Année académique d'une université, clôturable et archivable."""
    universite = models.ForeignKey(
        Universite, on_delete=models.PROTECT, related_name='academic_years',
    )
    label = models.CharField(max_length=30, help_text='Ex. 2025-2026')
    start_date = models.DateField()
    end_date = models.DateField()
    is_closed = models.BooleanField(default=False)
    closed_at = models.DateTimeField(null=True, blank=True)
    purge_after = models.DateTimeField(null=True, blank=True)
    purge_blocked = models.BooleanField(
        default=False,
        help_text='Bloque exceptionnellement la purge (litige, obligation légale).',
    )
    purged_at = models.DateTimeField(null=True, blank=True)
    closed_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='academic_years_closed',
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = 'Année académique'
        verbose_name_plural = 'Années académiques'
        ordering = ['-start_date']
        constraints = [
            models.UniqueConstraint(
                fields=['universite', 'label'],
                name='academic_year_uniq',
            ),
        ]
        indexes = [
            models.Index(fields=['universite', 'is_closed'],
                         name='academic_year_status_idx'),
            models.Index(fields=['purge_after'], name='academic_year_purge_idx'),
        ]

    def __str__(self):
        return f"{self.universite} — {self.label}"


class Course(models.Model):
    nom = models.CharField(max_length=200)
    filiere = models.CharField(max_length=200)
    description = models.TextField(blank=True, null=True)
    university = models.CharField(max_length=200)
    # Relations multiples pour l'appartenance à plusieurs structures
    # et pour le contrôle d'accès (ManyToMany)
    universites = models.ManyToManyField(Universite, related_name='courses', blank=True)
    filieres = models.ManyToManyField(Filiere, related_name='courses', blank=True)
    promotions = models.ManyToManyField(Promotion, related_name='courses', blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    # L'AUTEUR DU COURS (ajouté le 2026-10-14).
    #
    # SANS CE CHAMP, PERSONNE NE POUVAIT SUPPRIMER UN COURS SAUF UN ADMIN.
    # `CanModifyObject` (courses/permissions.py) autorise « le créateur » en
    # testant `obj.author_user` — un champ qui n'existe que sur les RÉSUMÉS
    # (Summary, plus bas dans ce fichier). Sur un Course, le test était donc
    # toujours faux, et la branche ne s'exécutait jamais : la suppression
    # répondait le 403 par défaut de Django REST Framework, « Vous n'avez pas la
    # permission d'effectuer cette action ».
    #
    # Les cours créés AVANT cette date restent sans auteur (NULL) : pour eux,
    # seul un administrateur peut supprimer — ce qui est la règle qui
    # s'appliquait déjà de fait.
    created_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='created_courses',
    )
    academic_year = models.ForeignKey(
        AcademicYear, on_delete=models.PROTECT, null=True, blank=True,
        related_name='courses',
    )
    is_archived = models.BooleanField(
        default=False,
        help_text='Cours d’une année clôturée : inaccessible aux utilisateurs.',
    )

    # ── Espace personnel (Prompt 3) ────────────────────────────────────────
    # `scope='shared'` conserve le fonctionnement historique (cohorte CP).
    # `scope='personal'` isole un cours dans l'espace privé de son propriétaire.
    owner = models.ForeignKey(
        User, on_delete=models.CASCADE, null=True, blank=True,
        related_name='personal_courses',
        help_text="Propriétaire d'un cours personnel (NULL pour un cours partagé).",
    )
    scope = models.CharField(
        max_length=10,
        choices=[('shared', 'Partagé'), ('personal', 'Personnel')],
        default='shared',
        db_index=True,
    )
    # Identifiant généré par le client pour l'idempotence de synchronisation.
    client_id = models.UUIDField(
        null=True, blank=True, unique=True, db_index=True,
        help_text="Identifiant hors-ligne généré par l'application.",
    )

    def __str__(self):
        uni = self.universites.first()
        fil = self.filieres.first()
        if uni and fil:
            return f"{self.nom} - {fil.nom} ({uni.nom})"
        return f"{self.nom} - {self.filiere}"

    def is_accessible_by_user(self, user):
        """Vérifie si l'utilisateur peut accéder à ce cours"""
        if not hasattr(user, 'profile'):
            return False
        profile = user.profile
        # Profil incomplet → accès refusé
        if not profile.universite or not profile.promotion or not profile.filiere:
            return False
        # Vérification via les M2M : l'utilisateur doit appartenir à toutes les structures assignées
        if self.universites.exists() and self.promotions.exists() and self.filieres.exists():
            return (
                self.universites.filter(id=profile.universite_id).exists() and
                self.promotions.filter(id=profile.promotion_id).exists() and
                self.filieres.filter(id=profile.filiere_id).exists()
            )
        # Fallback sur les anciens champs texte
        return (
            profile.universite and profile.universite.nom == self.university and
            profile.filiere and profile.filiere.nom == self.filiere
        )

    class Meta:
        verbose_name = "Cours"
        verbose_name_plural = "Cours"


class Session(models.Model):
    PROCESSING_STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('processing', 'En cours de traitement'),
        ('transcribed', 'Transcrit'),
        ('summarized', 'Résumé disponible'),
        ('cancelled', 'Annulé'),
        ('local_archived', 'Archivé localement'),
        ('failed', 'Échec'),
    ]
    
    course = models.ForeignKey(Course, on_delete=models.CASCADE, related_name='sessions')
    uploaded_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='uploaded_sessions',
        help_text="Utilisateur ayant déposé l'audio (isolation et notifications).",
    )
    professeur_fk = models.ForeignKey('Professeur', on_delete=models.SET_NULL, related_name='sessions', null=True, blank=True)
    date = models.DateTimeField()
    professeur = models.CharField(max_length=200, blank=True, default='')  # Nom texte pour compatibilité (optionnel)
    audio_file = models.FileField(upload_to='audio_sessions/', blank=True, null=True)
    audio_duration = models.FloatField(default=0, help_text="Durée de l'audio en secondes")
    summary_title = models.CharField(max_length=200, blank=True, default='', help_text="Titre du résumé à générer")
    summary_price = models.FloatField(default=0.0, help_text="Prix du résumé à générer")
    processing_status = models.CharField(max_length=20, choices=PROCESSING_STATUS_CHOICES, default='pending')
    error_message = models.TextField(blank=True, null=True, help_text="Message d'erreur en cas d'échec")
    submitted_at = models.DateTimeField(blank=True, null=True, help_text="Date de soumission au traitement")
    audio_purged_at = models.DateTimeField(
        null=True, blank=True,
        help_text="Date de suppression de l'audio après traitement (cours personnel).",
    )
    processed_at = models.DateTimeField(blank=True, null=True, help_text="Date de fin de traitement")

    # CLÉ D'IDEMPOTENCE (tâche 40, étape C).
    #
    # Un envoi de plusieurs mégaoctets peut être interrompu par un verrouillage
    # d'écran ou une coupure réseau APRÈS que le serveur a créé la session mais
    # AVANT que l'application n'ait reçu la réponse. L'application rejoue alors
    # la même tentative — et sans cette clé, le serveur créerait une SECONDE
    # session pour le même enregistrement : un doublon, exactement ce que la
    # tâche interdit.
    #
    # La clé est produite par l'application, une fois par envoi, et renvoyée à
    # l'identique à chaque reprise. Le serveur la retrouve et rend SA session
    # au lieu d'en créer une autre. `unique=True` garantit qu'une même clé ne
    # peut désigner deux sessions, même si deux reprises arrivent en même temps.
    #
    # Nullable : les envois d'anciennes versions de l'application n'en portent
    # pas, et Postgres autorise plusieurs NULL dans un index unique.
    idempotence_key = models.CharField(
        max_length=64, blank=True, null=True, unique=True,
        help_text="Identifiant d'envoi fourni par l'application, contre les doublons",
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return f"{self.course.nom} - {self.date.strftime('%d/%m/%Y')}"
    
    @property
    def audio_duration_formatted(self):
        """Retourne la durée formatée (HH:MM:SS)"""
        if self.audio_duration <= 0:
            return "00:00"
        hours = int(self.audio_duration // 3600)
        minutes = int((self.audio_duration % 3600) // 60)
        seconds = int(self.audio_duration % 60)
        if hours > 0:
            return f"{hours:02d}:{minutes:02d}:{seconds:02d}"
        return f"{minutes:02d}:{seconds:02d}"
    
    @property
    def is_duration_valid(self):
        """Vérifie si la durée est <= 3 heures (10800 secondes)"""
        return self.audio_duration <= 10800
    
    class Meta:
        verbose_name = "Séance"
        verbose_name_plural = "Séances"
        ordering = ['-date']


class UploadToken(models.Model):
    """Jeton court et à usage limité pour le moteur de transfert natif.

    Il remplace le jeton d'accès principal dans les métadonnées persistantes
    du plugin `background_downloader` / Background Fetch. Il est lié au compte
    et à une clé d'idempotence précise : il ne peut pas servir à une autre
    transaction ni à un autre compte. Le jeton en clair n'est jamais stocké :
    seule son empreinte SHA-256 est conservée.
    """

    user = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name='upload_tokens',
    )
    idempotence_key = models.CharField(max_length=64)
    token_hash = models.CharField(max_length=64, unique=True)
    created_at = models.DateTimeField(auto_now_add=True)
    expires_at = models.DateTimeField()
    # Audit : renseigné quand le serveur a effectivement une session pour ce
    # transfert (création ou reprise idempotente).
    used_at = models.DateTimeField(null=True, blank=True)
    session = models.ForeignKey(
        Session,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='upload_tokens',
    )

    class Meta:
        verbose_name = "Jeton d'upload audio"
        verbose_name_plural = "Jetons d'upload audio"
        constraints = [
            models.UniqueConstraint(
                fields=['user', 'idempotence_key'],
                name='unique_upload_token_per_transfer',
            ),
        ]
        indexes = [
            models.Index(fields=['expires_at'], name='upload_token_exp_idx'),
        ]

    def est_valide(self, maintenant=None):
        maintenant = maintenant or timezone.now()
        return self.expires_at > maintenant

    def __str__(self):
        return (
            f"UploadToken(user={self.user_id}, "
            f"clé={self.idempotence_key[:24]}…)"
        )


class Transcription(models.Model):
    """
    Modèle pour stocker les transcriptions audio (Étape 1)
    La transcription brute de Deepgram est stockée ici avant d'être résumée
    """
    STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('processing', 'En cours'),
        ('completed', 'Terminée'),
        ('failed', 'Échouée'),
    ]
    
    session = models.ForeignKey(Session, on_delete=models.CASCADE, related_name='transcriptions')
    texte_transcription = models.TextField(help_text="Texte brut transcrit par Deepgram")
    langue = models.CharField(max_length=10, default='fr')
    duree_audio = models.FloatField(default=0, help_text="Durée de l'audio en secondes")
    confidence = models.FloatField(default=0, help_text="Score de confiance Deepgram (0-1)")
    status = models.CharField(max_length=20, choices=STATUS_CHOICES, default='pending')
    error_message = models.TextField(blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return f"Transcription - {self.session} ({self.status})"
    
    class Meta:
        verbose_name = "Transcription"
        verbose_name_plural = "Transcriptions"
        ordering = ['-created_at']


class Summary(models.Model):
    """
    Modèle pour stocker les résumés (Étape 2)
    Le résumé est généré à partir d'une transcription
    """
    AUTHOR_CHOICES = [
        ('cp', 'Chef de Promo'),
        ('ai', 'Intelligence Artificielle'),
    ]
    
    titre = models.CharField(max_length=200)
    texte_resume = models.TextField()
    professeur = models.ForeignKey('Professeur', on_delete=models.SET_NULL, related_name='summaries', null=True, blank=True)
    session = models.ForeignKey(Session, on_delete=models.CASCADE, related_name='summaries', blank=True, null=True)
    course = models.ForeignKey(Course, on_delete=models.CASCADE, related_name='summaries')
    transcription = models.ForeignKey(Transcription, on_delete=models.SET_NULL, related_name='summaries', blank=True, null=True, help_text="Transcription source du résumé")
    author_type = models.CharField(max_length=10, choices=AUTHOR_CHOICES, default='cp')
    author_user = models.ForeignKey(User, on_delete=models.SET_NULL, blank=True, null=True, related_name='authored_summaries')
    pdf_file = models.FileField(upload_to='summaries/pdfs/', blank=True, null=True)
    prix = models.DecimalField(max_digits=10, decimal_places=2, default=0.00)
    is_free = models.BooleanField(default=False)
    is_validated = models.BooleanField(default=False, help_text="Validation par le CP pour rendre le résumé public")
    # `shared` : catalogue validé par un CP. `personal` : résumé privé de
    # l'espace personnel, consultable dès la génération, jamais mis en vente.
    scope = models.CharField(
        max_length=10,
        choices=[('shared', 'Partagé'), ('personal', 'Personnel')],
        default='shared',
        db_index=True,
    )
    client_id = models.UUIDField(
        null=True, blank=True, unique=True, db_index=True,
        help_text="Identifiant hors-ligne généré par l'application.",
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return f"{self.titre} - {self.course.nom}"
    
    def save(self, *args, **kwargs):
        """
        Méthode save personnalisée pour auto-valider les résumés créés manuellement
        """
        # Si c'est un nouveau résumé créé manuellement par un CP, le valider automatiquement
        if not self.pk and self.author_type == 'cp':
            self.is_validated = True
        
        super().save(*args, **kwargs)
    
    @property
    def can_generate_exercises(self):
        """Vérifie si ce résumé peut générer des exercices"""
        return self.is_validated
    
    @property
    def author_badge(self):
        """Retourne le badge d'auteur pour l'affichage"""
        badges = {
            'ai': {
                'label': 'IA',
                'color': '#3B82F6',  # Bleu
                'icon': '🤖',
                'description': 'Généré par Intelligence Artificielle'
            },
            'cp': {
                'label': 'CP',
                'color': '#10B981',  # Vert
                'icon': '✍️',
                'description': 'Rédigé par Chef de Promotion'
            }
        }
        return badges.get(self.author_type, badges['cp'])
    
    def get_author_display_for_user(self, user):
        """Retourne les informations d'auteur selon les permissions de l'utilisateur"""
        # Seuls les CP et Admin peuvent voir les badges de distinction
        if hasattr(user, 'profile') and (user.profile.is_cp or user.profile.is_admin):
            return {
                'show_badge': True,
                'author_type': self.author_type,
                'badge': self.author_badge,
                'author_name': self.author_user.get_full_name() if self.author_user else 'Système IA'
            }
        else:
            # Les étudiants ne voient pas les badges
            return {
                'show_badge': False,
                'author_type': None,
                'badge': None,
                'author_name': 'Résumé+ Team'
            }
    
    class Meta:
        verbose_name = "Résumé"
        verbose_name_plural = "Résumés"
        ordering = ['-created_at']
        indexes = [
            # Les listes/recherches étudiantes filtrent toujours sur
            # is_validated=True puis trient par created_at décroissant.
            models.Index(
                fields=['is_validated', '-created_at'],
                name='summary_valid_created_idx',
            ),
            # Statistiques financières CP : résumés créés par un CP sur une
            # période, et comptage des résumés publiés.
            models.Index(
                fields=['author_user', 'created_at'],
                name='summary_author_created_idx',
            ),
        ]


class Professeur(models.Model):
    """
    Modèle pour les professeurs enseignants
    """
    user = models.OneToOneField(User, on_delete=models.CASCADE, related_name='professeur')
    telephone = models.CharField(max_length=20, blank=True, null=True)
    specialite = models.CharField(max_length=200, blank=True, null=True, help_text="Matière ou domaine d'expertise")
    universite = models.ForeignKey(Universite, on_delete=models.CASCADE, related_name='professeurs')
    filieres = models.ManyToManyField(Filiere, related_name='professeurs', blank=True)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return f"{self.user.get_full_name() or self.user.username} - {self.specialite or 'Professeur'}"
    
    class Meta:
        verbose_name = "Professeur"
        verbose_name_plural = "Professeurs"
        ordering = ['user__last_name', 'user__first_name']


class Dispense(models.Model):
    """
    Table métier de liaison entre Professeur, Cours, Université, Filière et Promotion.
    Source officielle pour déterminer quel professeur dispense quel cours.
    """
    professeur = models.ForeignKey(
        Professeur,
        on_delete=models.CASCADE,
        related_name='dispenses'
    )
    cours = models.ForeignKey(
        Course,
        on_delete=models.CASCADE,
        related_name='dispenses'
    )
    universite = models.ForeignKey(
        Universite,
        on_delete=models.CASCADE,
        related_name='dispenses'
    )
    filiere = models.ForeignKey(
        Filiere,
        on_delete=models.CASCADE,
        related_name='dispenses'
    )
    promotion = models.ForeignKey(
        Promotion,
        on_delete=models.CASCADE,
        related_name='dispenses'
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "Dispense"
        verbose_name_plural = "Dispenses"
        unique_together = ('cours', 'professeur', 'promotion')
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.professeur} dispense {self.cours} ({self.promotion})"


class Service(models.Model):
    nom = models.CharField(max_length=200, unique=True)
    description = models.TextField(blank=True, null=True)
    prix = models.DecimalField(max_digits=10, decimal_places=2)
    is_active = models.BooleanField(default=True, help_text="Service actif et disponible à l'abonnement")
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return self.nom
    
    class Meta:
        verbose_name = "Service"
        verbose_name_plural = "Services"
        ordering = ['nom']


class Abonnement(models.Model):
    DEVISE_CHOICES = [
        ('CDF', 'Franc Congolais'),
        ('USD', 'Dollar Américain'),
        ('EUR', 'Euro'),
    ]
    
    description = models.CharField(max_length=500, blank=True, null=True)
    service = models.ForeignKey(Service, on_delete=models.CASCADE, related_name='abonnements')
    etudiant = models.ForeignKey(User, on_delete=models.CASCADE, related_name='course_abonnements')
    date_debut = models.DateTimeField()
    date_fin = models.DateTimeField()
    montant = models.DecimalField(max_digits=10, decimal_places=2)
    devise = models.CharField(max_length=3, choices=DEVISE_CHOICES, default='CDF')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    
    def __str__(self):
        return f"{self.etudiant.username} - {self.service.nom}"
    
    @property
    def is_active(self):
        from django.utils import timezone
        now = timezone.now()
        return self.date_debut <= now <= self.date_fin
    
    class Meta:
        verbose_name = "Abonnement"
        verbose_name_plural = "Abonnements"
        ordering = ['-created_at']


class Exercise(models.Model):
    """
    Modèle pour les exercices QCM générés par IA
    """
    STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('generating', 'Génération en cours'),
        ('completed', 'Terminé'),
        ('failed', 'Échec'),
    ]
    
    summary = models.ForeignKey(Summary, on_delete=models.CASCADE, related_name='exercises')
    created_by = models.ForeignKey(User, on_delete=models.SET_NULL, related_name='exercises', null=True, blank=True)
    titre = models.CharField(max_length=200)
    description = models.TextField(blank=True, null=True)
    difficulty = models.CharField(max_length=20, default='medium', choices=[('easy', 'Facile'), ('medium', 'Moyen'), ('hard', 'Difficile')])
    status = models.CharField(max_length=20, choices=STATUS_CHOICES, default='pending')
    generated_by_ai = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    # Tâche 57 — unité de quota = PACK (les 3 niveaux d'un résumé).
    # Ce champ est renseigné sur l'exercice qui a payé le pack pour la période
    # d'abonnement courante. Les autres niveaux du même résumé/période restent
    # gratuits.
    quota_periode_debut = models.DateTimeField(
        null=True, blank=True,
        help_text="Début de la période d'abonnement pour laquelle le pack QCM de ce résumé a été consommé",
    )

    def __str__(self):
        return f"Exercice - {self.summary.titre}"

    @property
    def questions_count(self):
        return self.questions.count()

    class Meta:
        verbose_name = "Exercice"
        verbose_name_plural = "Exercices"
        ordering = ['-created_at']
        indexes = [
            models.Index(
                fields=['created_by', 'summary', 'quota_periode_debut'],
                name='courses_ex_qcm_pack_idx',
            ),
        ]


class ExerciseQuestion(models.Model):
    """
    Modèle pour les questions d'exercices QCM
    """
    exercise = models.ForeignKey(Exercise, on_delete=models.CASCADE, related_name='questions')
    question_text = models.TextField()
    option_a = models.CharField(max_length=500)
    option_b = models.CharField(max_length=500)
    option_c = models.CharField(max_length=500)
    option_d = models.CharField(max_length=500)
    correct_answer = models.CharField(max_length=1, choices=[('A', 'A'), ('B', 'B'), ('C', 'C'), ('D', 'D')])
    explanation = models.TextField(blank=True, null=True, help_text="Explication de la bonne réponse")
    code_language = models.CharField(
        max_length=50, blank=True, null=True,
        help_text="Langage ou type du contenu technique (python, latex, sql, formula, algorithm, etc.)"
    )
    code_block = models.TextField(
        blank=True, null=True,
        help_text="Contenu technique (code source, formule, algorithme, commande, pseudo-code)"
    )
    order = models.IntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    
    def __str__(self):
        return f"Question {self.order} - {self.exercise.titre}"
    
    class Meta:
        verbose_name = "Question d'exercice"
        verbose_name_plural = "Questions d'exercices"
        ordering = ['exercise', 'order']


class ExerciseAttempt(models.Model):
    """
    Modèle pour les tentatives d'exercices par les étudiants
    """
    exercise = models.ForeignKey(Exercise, on_delete=models.CASCADE, related_name='attempts')
    student = models.ForeignKey(User, on_delete=models.CASCADE, related_name='exercise_attempts')
    answers = models.JSONField(default=dict, help_text="Réponses de l'étudiant {question_id: 'A/B/C/D'}")
    score = models.FloatField(default=0.0, help_text="Score en pourcentage")
    completed_at = models.DateTimeField(auto_now_add=True)
    
    def __str__(self):
        return f"{self.student.username} - {self.exercise.titre} ({self.score}%)"
    
    def calculate_score(self):
        """Calcule le score basé sur les réponses"""
        if not self.answers:
            return 0.0
        
        correct_answers = 0
        total_questions = self.exercise.questions.count()
        
        for question in self.exercise.questions.all():
            user_answer = self.answers.get(str(question.id))
            if user_answer == question.correct_answer:
                correct_answers += 1
        
        if total_questions > 0:
            self.score = (correct_answers / total_questions) * 100
        else:
            self.score = 0.0
        
        self.save()
        return self.score

    class Meta:
        verbose_name = "Tentative d'exercice"
        verbose_name_plural = "Tentatives d'exercices"
        ordering = ['-completed_at']


# ═══════════════════════════════════════════════════════════════════════════════
#  USER PERSONALIZED EXERCISES (NOUVEAU - QCM personnalisés par utilisateur)
# ═══════════════════════════════════════════════════════════════════════════════

class UserPersonalizedExercise(models.Model):
    """
    Exercice QCM personnalisé généré pour UN utilisateur spécifique.
    Chaque utilisateur a ses propres questions uniques pour chaque résumé.
    Isolé du modèle Exercise existant (pas de FK) pour garantir l'anti-triche.
    """
    DIFFICULTY_CHOICES = [
        ('easy', 'Facile'),
        ('medium', 'Moyen'),
        ('hard', 'Difficile'),
    ]

    STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('generating', 'Génération en cours'),
        ('completed', 'Terminé'),
        ('failed', 'Échec'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE,
        related_name='personalized_exercises',
        help_text="Utilisateur propriétaire de cet exercice personnalisé"
    )
    summary = models.ForeignKey(
        Summary, on_delete=models.CASCADE,
        related_name='personalized_exercises',
        help_text="Résumé source sur lequel est basé l'exercice"
    )

    # Difficulté choisie par l'utilisateur
    difficulty = models.CharField(
        max_length=10, choices=DIFFICULTY_CHOICES, default='medium',
        help_text="Niveau de difficulté sélectionné"
    )

    # Gestion de la régénération
    seed = models.IntegerField(
        help_text="Seed aléatoire utilisée pour la génération (permet variation)"
    )
    regenerated_count = models.IntegerField(
        default=0,
        help_text="Nombre de fois que l'utilisateur a régénéré cet exercice"
    )

    # Statut de génération
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default='pending'
    )
    generated_by_ai = models.BooleanField(default=False)

    # Tâche 57 — unité de quota = PACK (les 3 niveaux d'un résumé).
    # Renseigné sur l'exercice qui a payé le pack pour la période courante ;
    # les deux autres niveaux du même résumé/période ne consomment rien.
    quota_periode_debut = models.DateTimeField(
        null=True, blank=True,
        help_text="Début de la période d'abonnement pour laquelle le pack QCM de ce résumé a été consommé",
    )

    # Timestamps
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    last_accessed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        verbose_name = "Exercice Personnalisé Utilisateur"
        verbose_name_plural = "Exercices Personnalisés Utilisateurs"
        ordering = ['-created_at']
        # 1 exercice perso par user, par résumé ET par niveau de difficulté.
        # Comme dans l'ancien système standard (Exercise + difficulty), chaque
        # niveau possède son propre exercice : une tentative Facile ne peut
        # jamais pointer vers les questions Moyennes ou Difficiles.
        unique_together = ['user', 'summary', 'difficulty']
        indexes = [
            models.Index(fields=['user', 'summary', 'difficulty']),
            models.Index(fields=['status']),
            models.Index(fields=['difficulty']),
            models.Index(
                fields=['user', 'summary', 'quota_periode_debut'],
                name='courses_perso_qcm_pack_idx',
            ),
        ]

    def __str__(self):
        return f"Exercice perso - {self.user.username} - {self.summary.titre} ({self.difficulty})"

    @property
    def questions_count(self):
        return self.questions.count()

    def mark_accessed(self):
        """Met à jour la date du dernier accès"""
        self.last_accessed_at = timezone.now()
        self.save(update_fields=['last_accessed_at'])


class UserPersonalizedQuestion(models.Model):
    """
    Question d'un exercice personnalisé — ligne SÉPARÉE rattachée à l'exercice,
    exactement comme ExerciseQuestion dans le système standard.
    Chaque questionnaire contient ses réponses, son explication, code_language
    et code_block, et appartient à un exercice précis → à son niveau.
    """
    personalized_exercise = models.ForeignKey(
        UserPersonalizedExercise, on_delete=models.CASCADE,
        related_name='questions',
        help_text="Exercice personnalisé auquel appartient cette question"
    )
    question_text = models.TextField()
    options = models.JSONField(
        default=dict,
        help_text="Options au format {'A': ..., 'B': ..., 'C': ..., 'D': ...}"
    )
    correct_answer = models.CharField(
        max_length=1, choices=[('A', 'A'), ('B', 'B'), ('C', 'C'), ('D', 'D')]
    )
    explanation = models.TextField(
        blank=True, null=True,
        help_text="Explication de la bonne réponse"
    )
    code_language = models.CharField(
        max_length=50, blank=True, null=True,
        help_text="Langage ou type du contenu technique (python, latex, sql, formula, algorithm, etc.)"
    )
    code_block = models.TextField(
        blank=True, null=True,
        help_text="Contenu technique (code source, formule, algorithme, commande, pseudo-code)"
    )
    order = models.IntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Question {self.order} - {self.personalized_exercise}"

    class Meta:
        verbose_name = "Question d'exercice personnalisé"
        verbose_name_plural = "Questions d'exercices personnalisés"
        ordering = ['personalized_exercise', 'order']


class UserPersonalizedAttempt(models.Model):
    """
    Tentative d'un utilisateur sur son exercice personnalisé.
    Equivalent à ExerciseAttempt mais pour les QCM personnalisés :
    la tentative ne contient PAS les questions — elles sont relues depuis la
    table UserPersonalizedQuestion (structure 3 tables du système standard).
    """
    personalized_exercise = models.ForeignKey(
        UserPersonalizedExercise, on_delete=models.CASCADE,
        related_name='attempts',
        help_text="Exercice personnalisé concerné"
    )
    user = models.ForeignKey(
        User, on_delete=models.CASCADE,
        related_name='personalized_exercise_attempts',
        help_text="Utilisateur qui a tenté (redondant mais pratique)"
    )

    # Réponses au format {question_index: "A/B/C/D"} (index = ordre de la question)
    answers = models.JSONField(
        default=dict,
        help_text="Réponses de l'utilisateur {index_question: 'A/B/C/D'}"
    )

    score = models.FloatField(
        default=0.0,
        help_text="Score en pourcentage (0-100)"
    )
    correct_answers_count = models.IntegerField(
        default=0,
        help_text="Nombre de bonnes réponses"
    )

    # Timings
    started_at = models.DateTimeField(auto_now_add=True)
    completed_at = models.DateTimeField(null=True, blank=True)
    time_spent_seconds = models.IntegerField(
        default=0,
        help_text="Temps passé en secondes"
    )

    class Meta:
        verbose_name = "Tentative d'exercice personnalisé"
        verbose_name_plural = "Tentatives d'exercices personnalisés"
        ordering = ['-started_at']

    def __str__(self):
        return f"{self.user.username} - {self.personalized_exercise.summary.titre} ({self.score}%)"

    def build_results(self):
        """
        Reconstruit le détail des résultats depuis les lignes de questions
        (UserPersonalizedQuestion) — la tentative ne stocke plus les questions.
        """
        results = []
        for idx, question in enumerate(
            self.personalized_exercise.questions.all().order_by('order')
        ):
            user_answer = self.answers.get(str(idx), '')
            results.append({
                'question_index': idx,
                'question_text': question.question_text,
                'user_answer': user_answer,
                'correct_answer': question.correct_answer,
                'is_correct': user_answer.upper() == question.correct_answer.upper(),
                'explanation': question.explanation or '',
                'options': question.options,
                'code_language': question.code_language,
                'code_block': question.code_block,
            })
        return results

    def calculate_results(self, time_spent_seconds=None):
        """
        Calcule le score en comparant les réponses avec les lignes de questions
        (équivalent du calculate_score du système standard).
        Retourne la liste des résultats détaillés (construits à la volée).

        [time_spent_seconds] : durée RÉELLE mesurée par le chronomètre de l'app,
        démarré à l'affichage des questions. Elle est indispensable ici :
        `started_at` est posé par `auto_now_add` au moment de la CRÉATION de la
        ligne, c'est-à-dire pendant la requête de soumission elle-même — le
        delta `completed_at - started_at` vaut donc quelques millisecondes et
        s'arrondit à 0 s. Laissé à None, cet ancien calcul est conservé pour ne
        pas casser les appels existants (migration, admin, scripts).
        """
        questions = list(
            self.personalized_exercise.questions.all().order_by('order')
        )

        if not self.answers or not questions:
            self.score = 0.0
            self.correct_answers_count = 0
            self.save()
            return self.build_results()

        correct_count = 0
        for idx, question in enumerate(questions):
            user_answer = self.answers.get(str(idx), '')
            if user_answer.upper() == question.correct_answer.upper():
                correct_count += 1

        total = len(questions)
        self.score = (correct_count / total * 100) if total > 0 else 0.0
        self.correct_answers_count = correct_count
        self.completed_at = timezone.now()

        # Temps passé : on fait foi à la durée mesurée par l'app (seule source
        # fiable, cf. docstring). Repli sur le delta started_at/completed_at
        # quand elle n'est pas fournie.
        if time_spent_seconds is not None:
            self.time_spent_seconds = max(0, int(time_spent_seconds))
        elif self.started_at and self.completed_at:
            delta = self.completed_at - self.started_at
            self.time_spent_seconds = int(delta.total_seconds())

        self.save()
        return self.build_results()


class SyncOperation(models.Model):
    """Journal idempotent des opérations hors-ligne (Prompt 3).

    Une opération est identifiée par une clé générée côté client. Rejouer la
    même clé renvoie le résultat déjà appliqué sans rien modifier.
    """
    STATUS_CHOICES = [
        ('applied', 'Appliquée'),
        ('conflict', 'Conflit'),
        ('rejected', 'Rejetée'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='sync_operations',
    )
    idempotence_key = models.UUIDField(unique=True, db_index=True)
    entity = models.CharField(max_length=30)
    action = models.CharField(max_length=20)
    client_id = models.UUIDField(null=True, blank=True, db_index=True)
    payload = models.JSONField(default=dict, blank=True)
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default='applied',
    )
    server_id = models.IntegerField(null=True, blank=True)
    error = models.TextField(blank=True, default='')
    server_updated_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    applied_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Opération de synchronisation"
        verbose_name_plural = "Opérations de synchronisation"
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['user', '-created_at'], name='sync_user_created_idx'),
            models.Index(fields=['user', 'entity'], name='sync_user_entity_idx'),
        ]


class SummaryQuotaConfig(models.Model):
    """Configuration administrable des générations de résumés gratuites."""
    free_summary_quota = models.PositiveIntegerField(
        default=3,
        help_text="Générations gratuites accordées à un utilisateur (0 = aucune)",
    )
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Configuration quota résumés"
        verbose_name_plural = "Configurations quota résumés"
        ordering = ['-created_at']


class SummaryGenerationUsage(models.Model):
    """Historique des générations de résumés et de leur consommation."""
    SOURCES = [('free', 'Gratuit'), ('trial', 'Période d’essai'),
               ('subscription', 'Abonnement'), ('admin', 'Administrateur'),
               ('referral_bonus', 'Bonus de parrainage'), ('hours', 'Crédits d’heures')]
    STATUS = [('reserved', 'Réservé'), ('completed', 'Terminé'),
              ('failed', 'Échoué'), ('refunded', 'Remboursé')]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='summary_generations',
    )
    session = models.ForeignKey(
        Session, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='summary_generations',
    )
    summary = models.ForeignKey(
        Summary, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='generation_usages',
    )
    abonnement = models.ForeignKey(
        'payments.Abonnement', on_delete=models.SET_NULL, null=True, blank=True,
        related_name='summary_generations',
    )
    trial = models.ForeignKey(
        'payments.UserTrial', on_delete=models.SET_NULL, null=True, blank=True,
        related_name='generations',
    )
    source = models.CharField(max_length=20, choices=SOURCES)
    status = models.CharField(max_length=20, choices=STATUS, default='reserved')
    period_start = models.DateTimeField(null=True, blank=True)
    consumed_at = models.DateTimeField(auto_now_add=True)
    completed_at = models.DateTimeField(null=True, blank=True)
    failure_reason = models.CharField(max_length=255, blank=True, default='')

    class Meta:
        verbose_name = "Consommation de génération de résumé"
        verbose_name_plural = "Consommations de générations de résumés"
        ordering = ['-consumed_at']
        indexes = [
            models.Index(fields=['user', 'status'],
                         name='summary_usage_user_status_idx'),
            models.Index(fields=['user', 'source'],
                         name='summary_usage_user_source_idx'),
        ]


class LocalArchiveRecord(models.Model):
    """Trace serveur d'une confirmation d'archive locale (idempotence)."""
    user = models.ForeignKey(User, on_delete=models.CASCADE,
                             related_name='local_archive_records')
    session_id = models.IntegerField(unique=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']
