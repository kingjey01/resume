from django.db import models
from django.contrib.auth.models import User
from courses.models import Summary
from django.utils import timezone
from datetime import timedelta


PAYMENT_SOURCE_CHOICES = [
    ('flexpay', 'FlexPay'),
    ('apple', 'Apple In-App Purchase'),
    ('other', 'Autre'),
]


class Service(models.Model):
    SERVICE_TYPES = [
        ('premium', 'Premium'),
        ('vip', 'VIP'),
        ('basic', 'Basic'),
    ]
    
    CURRENCY_CHOICES = [
        ('CDF', 'Franc Congolais'),
        ('USD', 'Dollar Américain'),
        #('EUR', 'Euro'),
    ]
    
    nom = models.CharField(max_length=100)
    description = models.TextField()
    type = models.CharField(max_length=20, choices=SERVICE_TYPES)
    price = models.DecimalField(max_digits=10, decimal_places=2)
    currency = models.CharField(max_length=3, choices=CURRENCY_CHOICES, default='CDF')
    duree_mois = models.IntegerField(help_text="Durée en mois")
    features = models.JSONField(default=list, help_text="Liste des fonctionnalités")
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)

    # QUOTA DE GÉNÉRATIONS QCM (tâche 57, prompt 2).
    #
    # L'unité est UNE GÉNÉRATION COMPLÈTE pour un résumé : le pack de ses
    # 3 niveaux de difficulté (8 questions × 3 = 24 questions), et non chaque
    # question ni chaque niveau isolé. Le plafond de 24 questions par résumé
    # reste une règle de contenu, distincte de ce quota d'abonnement.
    # `0` = illimité, ce qui laisse les plans existants fonctionner sans
    # changement tant que l'administrateur n'a pas fixé de valeur.
    # Types de générations autorisés par la formule.
    allow_summary_generation = models.BooleanField(
        default=False,
        help_text="La formule autorise la génération de résumés personnels",
    )
    allow_qcm_generation = models.BooleanField(
        default=True,
        help_text="La formule autorise la génération de QCM",
    )
    # Parrainage : nombre de générations de résumés offertes au parrain
    # lorsqu'un filleul souscrit cette formule (0 = formule non éligible).
    referral_bonus_generations = models.PositiveIntegerField(
        default=0,
        help_text="Générations de résumés offertes au parrain pour cette formule (0 = non éligible)",
    )
    # Quota de générations de RÉSUMÉS (une unité = un résumé réussi).
    quota_resumes_mensuel = models.PositiveIntegerField(
        default=0,
        help_text="Générations de résumés incluses par période de 30 jours (0 = illimité)",
    )
    plafond_resumes_journalier = models.PositiveIntegerField(
        default=0,
        help_text="Plafond journalier de générations de résumés (0 = dérivé du mensuel)",
    )
    quota_qcm_mensuel = models.PositiveIntegerField(
        default=0,
        help_text="Générations complètes de QCM (3 niveaux) par période de 30 jours (0 = illimité)",
    )
    plafond_qcm_journalier = models.PositiveIntegerField(
        default=0,
        help_text=(
            "Générations complètes de QCM autorisées par jour. "
            "0 = plafond dérivé du quota mensuel (quota / 30, minimum 1)."
        ),
    )

    # Tâche 71 — identifiant du produit d'abonnement auto-renouvelable Apple.
    # Vide tant que le produit n'a pas été créé dans App Store Connect.
    apple_product_id = models.CharField(
        max_length=200, blank=True, default='',
        help_text="Identifiant du produit d'abonnement Apple (App Store Connect)",
    )
    # Prix réellement configuré côté App Store, déclaré explicitement : aucune
    # conversion automatique entre le prix CDF du service et le prix Apple.
    apple_price = models.DecimalField(
        max_digits=10, decimal_places=2, null=True, blank=True,
        help_text="Prix Apple déclaré (ex. 0.99), sans conversion automatique",
    )
    apple_currency = models.CharField(
        max_length=3, blank=True, default='',
        help_text="Devise du prix Apple (ex. USD)",
    )

    def get_date_fin(self, date_debut=None):
        """
        Calcule la date de fin d'un abonnement à ce service.
        Utilise timedelta(days=duree_mois * 30) pour 1 mois ≈ 30 jours.
        """
        from datetime import timedelta
        from django.utils import timezone
        debut = date_debut or timezone.now()
        return debut + timedelta(days=self.duree_mois * 30)

    def __str__(self):
        return f"{self.nom} - {self.price} {self.currency}"

    class Meta:
        verbose_name = "Service"
        verbose_name_plural = "Services"
        ordering = ['-created_at']


class Abonnement(models.Model):
    STATUS_CHOICES = [
        ('active', 'Actif'),
        ('expired', 'Expiré'),
        ('cancelled', 'Annulé'),
        ('pending', 'En attente'),
    ]
    
    # `user` est le BÉNÉFICIAIRE de l'abonnement (celui qui y a droit).
    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name='abonnements')
    # `payer` est celui qui a financé l'abonnement. Il vaut `user` pour un
    # achat personnel ; il en diffère pour un abonnement offert (tâche 70).
    payer = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='abonnements_offerts',
        help_text="Compte payeur ; NULL pour les abonnements antérieurs à la tâche 70",
    )
    # Tâche 71 — source de l'abonnement (FlexPay, Apple IAP).
    source = models.CharField(
        max_length=20, choices=PAYMENT_SOURCE_CHOICES, default='flexpay',
    )
    apple_original_transaction_id = models.CharField(
        max_length=100, blank=True, null=True, db_index=True,
        help_text="Identifiant de transaction d'origine Apple",
    )
    apple_environment = models.CharField(max_length=20, blank=True, null=True)
    service = models.ForeignKey(Service, on_delete=models.CASCADE, related_name='abonnements')
    date_debut = models.DateTimeField(default=timezone.now)
    date_fin = models.DateTimeField()
    status = models.CharField(max_length=20, choices=STATUS_CHOICES, default='active')
    auto_renew = models.BooleanField(default=False)
    progress = models.IntegerField(default=0, help_text="Progression en pourcentage")
    created_at = models.DateTimeField(auto_now_add=True)

    # ── QUOTA DE GÉNÉRATIONS QCM (tâche 57, prompt 2) ──────────────────────
    #
    # Ces valeurs sont figées à la création de l'abonnement : une modification
    # ultérieure du Service ne change pas un abonnement déjà vendu.
    #
    # Les compteurs (`consomme`, `jour_consomme`) sont la SEULE source de
    # vérité. Ils ne sont jamais alimentés par l'application Flutter ; les vues
    # les incrémentent sous `select_for_update()` pour empêcher deux requêtes
    # simultanées de dépasser le quota.
    quota_qcm_mensuel = models.PositiveIntegerField(
        default=0,
        help_text="Générations complètes de QCM (3 niveaux) par période de 30 jours (0 = illimité)",
    )
    plafond_qcm_journalier = models.PositiveIntegerField(
        default=0,
        help_text="Générations complètes de QCM autorisées par jour (0 = dérivé du mensuel)",
    )
    quota_qcm_consomme = models.PositiveIntegerField(
        default=0,
        help_text="Packs de QCM consommés sur la période courante",
    )
    quota_qcm_periode_debut = models.DateTimeField(
        null=True, blank=True,
        help_text="Début de la période de consommation courante (30 jours)",
    )
    quota_qcm_jour = models.DateField(
        null=True, blank=True,
        help_text="Jour du compteur journalier courant",
    )
    allow_summary_generation = models.BooleanField(default=False)
    allow_qcm_generation = models.BooleanField(default=True)
    quota_resumes_mensuel = models.PositiveIntegerField(
        default=0,
        help_text="Générations de résumés incluses sur la période (0 = illimité)",
    )
    plafond_resumes_journalier = models.PositiveIntegerField(
        default=0,
        help_text="Plafond journalier de générations de résumés (0 = dérivé)",
    )
    quota_resumes_consomme = models.PositiveIntegerField(
        default=0,
        help_text="Générations de résumés consommées sur la période courante",
    )
    quota_resumes_periode_debut = models.DateTimeField(
        null=True, blank=True,
        help_text="Début de la période de consommation des résumés",
    )
    quota_resumes_jour = models.DateField(
        null=True, blank=True,
        help_text="Jour du compteur journalier des résumés",
    )
    quota_resumes_jour_consomme = models.PositiveIntegerField(
        default=0,
        help_text="Générations de résumés consommées aujourd'hui",
    )
    quota_qcm_jour_consomme = models.PositiveIntegerField(
        default=0,
        help_text="Packs de QCM consommés aujourd'hui",
    )

    def save(self, *args, **kwargs):
        if self._state.adding:
            # Figer le plan au moment de l'achat. Un `0` explicite reste
            # possible : il signifie « illimité », sauf si le service vendu
            # définit lui-même un quota.
            if self.service_id:
                self.allow_summary_generation = (
                    self.service.allow_summary_generation)
                self.allow_qcm_generation = self.service.allow_qcm_generation
            if not self.quota_resumes_mensuel and self.service_id:
                self.quota_resumes_mensuel = self.service.quota_resumes_mensuel or 0
            if not self.plafond_resumes_journalier and self.service_id:
                self.plafond_resumes_journalier = (
                    self.service.plafond_resumes_journalier or 0)
            if not self.quota_qcm_mensuel and self.service_id:
                self.quota_qcm_mensuel = self.service.quota_qcm_mensuel or 0
            if not self.plafond_qcm_journalier and self.service_id:
                self.plafond_qcm_journalier = self.service.plafond_qcm_journalier or 0
            if self.quota_resumes_periode_debut is None:
                self.quota_resumes_periode_debut = self.date_debut or timezone.now()
            if self.quota_qcm_periode_debut is None:
                self.quota_qcm_periode_debut = self.date_debut or timezone.now()
        if not self.date_fin:
            self.date_fin = self.service.get_date_fin(self.date_debut)
        super().save(*args, **kwargs)
    
    @property
    def is_active(self):
        return self.status == 'active' and self.date_fin > timezone.now()

    @property
    def est_cadeau(self):
        """Vrai si l'abonnement a été financé par un autre compte."""
        return bool(self.payer_id and self.payer_id != self.user_id)
    
    def __str__(self):
        return f"{self.user.username} - {self.service.nom}"
    
    class Meta:
        verbose_name = "Abonnement"
        verbose_name_plural = "Abonnements"
        ordering = ['-created_at']


class Purchase(models.Model):
    PAYMENT_METHODS = [
        ('mobile_money', 'Mobile Money'),
        ('card', 'Carte bancaire'),
        ('apple', 'Apple In-App Purchase'),
        #('card', 'Carte Bancaire'),
        #('points', 'Points'),
    ]
    
    STATUS_CHOICES = [
        ('pending', 'En attente'),
        ('completed', 'Complété'),
        ('failed', 'Échoué'),
        ('refunded', 'Remboursé'),
    ]
    
    # `user` est le BÉNÉFICIAIRE de l'achat (celui qui reçoit le droit d'accès).
    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name='purchases')
    # Traçabilité « Payer pour un autre » (tâche 70).
    payer = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='purchases_payees',
        help_text="Compte initiateur/financeur ; NULL pour les achats antérieurs",
    )
    payer_phone = models.CharField(
        max_length=20, blank=True, null=True,
        help_text="Numéro Mobile Money réellement utilisé pour payer",
    )
    beneficiary_phone = models.CharField(
        max_length=20, blank=True, null=True,
        help_text="Numéro du compte bénéficiaire",
    )
    # Tâche 71 — source du paiement et traçabilité Apple.
    source = models.CharField(
        max_length=20, choices=PAYMENT_SOURCE_CHOICES, default='flexpay',
    )
    apple_transaction_id = models.CharField(
        max_length=100, unique=True, null=True, blank=True,
        help_text="Identifiant de transaction Apple (unique)",
    )
    apple_original_transaction_id = models.CharField(
        max_length=100, blank=True, null=True, db_index=True,
    )
    apple_environment = models.CharField(max_length=20, blank=True, null=True)
    summary = models.ForeignKey(Summary, on_delete=models.CASCADE, related_name='purchases', null=True, blank=True)
    service = models.ForeignKey(Service, on_delete=models.SET_NULL, null=True, blank=True, related_name='purchases')
    hour_pack = models.ForeignKey('HourPack', on_delete=models.SET_NULL, null=True, blank=True, related_name='purchases')
    hour_pack_name = models.CharField(max_length=120, blank=True, default='')
    hour_pack_minutes = models.PositiveIntegerField(null=True, blank=True)
    hour_pack_seconds = models.PositiveIntegerField(null=True, blank=True)
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    # Devise réellement payée et traçabilité d'une éventuelle conversion.
    payment_currency = models.CharField(max_length=3, blank=True, default='')
    service_amount = models.DecimalField(
        max_digits=10, decimal_places=2, null=True, blank=True,
        help_text="Montant dans la devise du service",
    )
    exchange_rate = models.DecimalField(
        max_digits=12, decimal_places=4, null=True, blank=True,
        help_text="Taux appliqué (1 USD = X CDF) si conversion",
    )
    payment_method = models.CharField(max_length=20, choices=PAYMENT_METHODS)
    status = models.CharField(max_length=20, choices=STATUS_CHOICES, default='pending')
    transaction_id = models.CharField(max_length=100, unique=True, blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    completed_at = models.DateTimeField(blank=True, null=True)

    # Tâche 78 — réconciliation FlexPay.
    provider_order_number = models.CharField(
        max_length=100, blank=True, null=True, db_index=True,
        help_text="orderNumber retourné par FlexPay à l'initiation",
    )
    last_checked_at = models.DateTimeField(blank=True, null=True)
    check_attempts = models.PositiveIntegerField(default=0)
    next_check_at = models.DateTimeField(blank=True, null=True, db_index=True)
    needs_review = models.BooleanField(default=False, db_index=True)
    reconciliation_note = models.TextField(blank=True, default='')
    provider_last_response = models.JSONField(blank=True, null=True)
    
    def __str__(self):
        summary_name = self.summary.titre if self.summary else 'Abonnement'
        return f"{self.user.username} - {summary_name} - {self.amount}€"

    @property
    def est_cadeau(self):
        """Vrai si l'achat a été financé par un autre compte."""
        return bool(self.payer_id and self.payer_id != self.user_id)

    @property
    def type_operation(self):
        """Type lisible de l'opération (traçabilité)."""
        if self.summary_id:
            return 'achat_resume'
        if self.service_id:
            return 'abonnement_qcm'
        if self.hour_pack_id:
            return 'forfait_heures'
        return 'inconnu'

    class Meta:
        verbose_name = "Achat"
        verbose_name_plural = "Achats"
        ordering = ['-created_at']
        indexes = [
            models.Index(
                fields=['status', 'next_check_at'],
                name='purchase_flex_recon_idx',
            ),
            # Statistiques CP : ventes d'un résumé confirmées dans une période.
            models.Index(
                fields=['summary', 'status', 'completed_at'],
                name='purchase_cp_finance_idx',
            ),
        ]


class AppleTransaction(models.Model):
    """Journal des transactions Apple validées (tâche 71).

    Sert de source d'idempotence : un `transaction_id` Apple ne peut être
    traité qu'une seule fois. Aucune donnée de paiement sensible (carte,
    Apple ID, reçu brut) n'est stockée ici.
    """

    KIND_CHOICES = [
        ('consumable', 'Achat consommable'),
        ('subscription', 'Abonnement'),
    ]
    STATUS_CHOICES = [
        ('granted', 'Droit accordé'),
        ('refunded', 'Remboursé'),
        ('revoked', 'Révoqué'),
        ('ignored', 'Ignoré'),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='apple_transactions',
    )
    product_id = models.CharField(max_length=200, db_index=True)
    transaction_id = models.CharField(max_length=100, unique=True)
    original_transaction_id = models.CharField(
        max_length=100, blank=True, null=True, db_index=True,
    )
    purchase_date = models.DateTimeField(null=True, blank=True)
    expires_date = models.DateTimeField(null=True, blank=True)
    environment = models.CharField(max_length=20)
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default='granted',
    )
    kind = models.CharField(max_length=20, choices=KIND_CHOICES)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Transaction Apple"
        verbose_name_plural = "Transactions Apple"
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['user', 'product_id']),
            models.Index(fields=['original_transaction_id', '-created_at']),
        ]

    def __str__(self):
        return f"{self.user.username} - {self.product_id} - {self.status}"


class AppleNotification(models.Model):
    """Journal idempotent des App Store Server Notifications V2."""

    notification_uuid = models.CharField(max_length=100, unique=True)
    notification_type = models.CharField(max_length=50)
    subtype = models.CharField(max_length=50, blank=True, null=True)
    transaction_id = models.CharField(
        max_length=100, blank=True, null=True, db_index=True,
    )
    original_transaction_id = models.CharField(
        max_length=100, blank=True, null=True, db_index=True,
    )
    environment = models.CharField(max_length=20, blank=True, null=True)
    processing_status = models.CharField(
        max_length=20, default='received',
        help_text="received / processed / ignored / error",
    )
    error_message = models.CharField(max_length=255, blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    processed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        verbose_name = "Notification Apple"
        verbose_name_plural = "Notifications Apple"
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.notification_type} - {self.notification_uuid}"


class ExchangeRate(models.Model):
    """Taux de change administrable et historisé."""
    from_currency = models.CharField(max_length=3, default='USD')
    to_currency = models.CharField(max_length=3, default='CDF')
    rate = models.DecimalField(
        max_digits=12, decimal_places=4,
        help_text="1 unité de from_currency = rate unités de to_currency",
    )
    effective_from = models.DateField()
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "Taux de change"
        verbose_name_plural = "Taux de change"
        ordering = ['-effective_from', '-id']
        constraints = [
            models.UniqueConstraint(
                fields=['from_currency', 'to_currency', 'effective_from'],
                name='exchange_rate_pair_date_unique',
            ),
        ]

    def __str__(self):
        return f'1 {self.from_currency} = {self.rate} {self.to_currency}'


class TrialConfig(models.Model):
    """Paramètres administrables de l'offre d'essai gratuite."""
    enabled = models.BooleanField(default=True)
    duration_days = models.PositiveIntegerField(default=3)
    daily_limit = models.PositiveIntegerField(default=2)
    total_limit = models.PositiveIntegerField(default=6)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Configuration période d'essai"
        verbose_name_plural = "Configurations période d'essai"
        ordering = ['-updated_at']


class UserTrial(models.Model):
    """Période d'essai unique attribuée à un utilisateur."""
    STATUS = [('active', 'Actif'), ('expired', 'Expiré')]

    user = models.OneToOneField(
        User, on_delete=models.CASCADE, related_name='trial',
    )
    start_at = models.DateTimeField()
    end_at = models.DateTimeField()
    status = models.CharField(max_length=10, choices=STATUS, default='active')
    duration_days = models.PositiveIntegerField(default=3)
    daily_limit = models.PositiveIntegerField(default=2)
    total_limit = models.PositiveIntegerField(default=6)
    total_used = models.PositiveIntegerField(default=0)
    day_date = models.DateField(null=True, blank=True)
    day_used = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "Période d'essai utilisateur"
        verbose_name_plural = "Périodes d'essai utilisateurs"
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.user_id} — essai {self.status} ({self.total_used}/{self.total_limit})"


class ReferralConfig(models.Model):
    """Paramètres administrables du programme de parrainage."""
    enabled = models.BooleanField(default=True)
    signup_bonus_minutes = models.PositiveIntegerField(
        default=30, help_text="Crédit d'essai offert à l'inscription (minutes)")
    referral_bonus_minutes = models.PositiveIntegerField(
        default=60, help_text="Crédit offert au parrain (minutes)")
    referral_min_eligible_minutes = models.PositiveIntegerField(
        default=180, help_text="Achat minimal éligible du filleul (minutes)")
    referral_bonus_cost_fc = models.PositiveIntegerField(
        default=250, help_text="Coût économique indicatif du bonus parrain (FC)")
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Configuration parrainage"
        verbose_name_plural = "Configuration parrainage"

    @classmethod
    def get_solo(cls):
        obj = cls.objects.order_by('id').first()
        if obj is None:
            obj = cls.objects.create()
        return obj


class ReferralBonus(models.Model):
    """Historique des bonus attribués (un seul par abonnement filleul)."""
    parrain = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='referral_bonuses_given')
    filleul = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name='referral_bonuses_received')
    abonnement = models.OneToOneField(
        Abonnement, on_delete=models.CASCADE, related_name='referral_bonus')
    generations = models.PositiveIntegerField()
    created_at = models.DateTimeField(auto_now_add=True)
    note = models.CharField(max_length=255, blank=True, default='')

    class Meta:
        ordering = ['-created_at']
        verbose_name = "Bonus de parrainage"
        verbose_name_plural = "Bonus de parrainage"


class HourPack(models.Model):
    """Forfait de crédits d'heures administrable (source de vérité)."""
    nom = models.CharField(max_length=120)
    description = models.TextField(blank=True, default='')
    minutes = models.PositiveIntegerField(help_text="Volume de crédits en minutes")
    price = models.DecimalField(max_digits=10, decimal_places=2)
    currency = models.CharField(max_length=3, choices=Service.CURRENCY_CHOICES, default='CDF')
    is_active = models.BooleanField(default=True)
    is_promo = models.BooleanField(default=False)
    display_order = models.PositiveIntegerField(default=0)
    apple_product_id = models.CharField(max_length=200, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    @property
    def seconds(self):
        return int(self.minutes) * 60

    class Meta:
        ordering = ['display_order', 'minutes', 'id']
        verbose_name = "Forfait d'heures"
        verbose_name_plural = "Forfaits d'heures"

    def __str__(self):
        return f"{self.nom} ({self.minutes} min) - {self.price} {self.currency}"


class HourWallet(models.Model):
    """Portefeuille de crédits d'heures en secondes (précision entière)."""
    user = models.OneToOneField(User, on_delete=models.CASCADE, related_name='hour_wallet')
    trial_seconds = models.PositiveIntegerField(default=0)
    bonus_seconds = models.PositiveIntegerField(default=0)
    purchased_seconds = models.PositiveIntegerField(default=0)
    updated_at = models.DateTimeField(auto_now=True)

    @property
    def available_seconds(self):
        return self.trial_seconds + self.bonus_seconds + self.purchased_seconds

    class Meta:
        verbose_name = "Portefeuille d'heures"
        verbose_name_plural = "Portefeuilles d'heures"


class HourCreditTransaction(models.Model):
    OPERATIONS = [
        ('purchase', 'Achat de forfait'),
        ('trial_signup', "Crédit initial d'essai"),
        ('referral_signup', "Bonus d'inscription parrainage"),
        ('referral_bonus', 'Bonus de parrainage'),
        ('reservation', 'Réservation de crédits'),
        ('consumption', 'Consommation définitive'),
        ('release', "Libération d'une réservation"),
        ('refund', 'Remboursement après échec'),
        ('adjustment', 'Ajustement administratif'),
    ]
    STATUSES = [('pending', 'En attente'), ('reserved', 'Réservé'),
                ('completed', 'Terminé'), ('released', 'Libéré'),
                ('refunded', 'Remboursé'), ('failed', 'Échoué')]
    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name='hour_transactions')
    operation = models.CharField(max_length=24, choices=OPERATIONS)
    seconds = models.IntegerField(help_text="Positif = crédit, négatif = débit")
    balance_before = models.PositiveIntegerField(default=0)
    balance_after = models.PositiveIntegerField(default=0)
    status = models.CharField(max_length=16, choices=STATUSES, default='completed')
    source = models.CharField(max_length=40, blank=True, default='')
    reference = models.CharField(max_length=120, blank=True, default='')
    session = models.ForeignKey('courses.Session', on_delete=models.SET_NULL,
                                null=True, blank=True, related_name='hour_transactions')
    purchase = models.ForeignKey(Purchase, on_delete=models.SET_NULL,
                                 null=True, blank=True, related_name='hour_transactions')
    hour_pack = models.ForeignKey(HourPack, on_delete=models.SET_NULL,
                                  null=True, blank=True, related_name='transactions')
    metadata = models.JSONField(default=dict, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at', '-id']
        indexes = [
            models.Index(fields=['user', 'created_at'], name='hour_tx_user_date_idx'),
            models.Index(fields=['operation', 'status'], name='hour_tx_op_status_idx'),
            models.Index(fields=['session', 'operation'], name='hour_tx_session_op_idx'),
        ]
        verbose_name = "Mouvement de crédits d'heures"
        verbose_name_plural = "Mouvements de crédits d'heures"


class ReferralPurchaseBonus(models.Model):
    """Un seul bonus de parrainage par filleul, sur son premier achat éligible."""
    parrain = models.ForeignKey(User, on_delete=models.CASCADE, related_name='hour_referral_bonuses')
    filleul = models.OneToOneField(User, on_delete=models.CASCADE, related_name='hour_referral_bonus')
    purchase = models.OneToOneField(Purchase, on_delete=models.CASCADE, related_name='referral_bonus')
    seconds = models.PositiveIntegerField()
    seuil_secondes = models.PositiveIntegerField(default=0)
    achats_eligibles_secondes = models.PositiveIntegerField(default=0)
    statut = models.CharField(max_length=20, default='credited')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "Bonus parrainage (heures)"
        verbose_name_plural = "Bonus parrainage (heures)"
