from django.contrib import admin, messages

from .models import (
    Purchase, Service, Abonnement, ExchangeRate, TrialConfig, UserTrial,
)
from .tasks import verifier_purchase_flexpay_task


@admin.action(description='Interroger FlexPay maintenant')
def verifier_flexpay_maintenant(modeladmin, request, queryset):
    """Programme une vérification directe du statut officiel FlexPay.

    Aucune attribution n'est faite depuis l'administration : la tâche applique
    les mêmes contrôles (référence, montant, devise, idempotence) que la
    réconciliation automatique.
    """
    cibles = queryset.filter(source='flexpay', status='pending')
    envoyes = 0
    ignores = 0
    for purchase in cibles:
        if not purchase.provider_order_number:
            ignores += 1
            continue
        verifier_purchase_flexpay_task.delay(purchase.id)
        envoyes += 1
    if envoyes:
        modeladmin.message_user(
            request,
            f'{envoyes} vérification(s) FlexPay programmée(s).',
            messages.SUCCESS,
        )
    if ignores:
        modeladmin.message_user(
            request,
            f'{ignores} transaction(s) sans orderNumber : interrogation '
            'impossible, renseignez l’identifiant fournisseur.',
            messages.WARNING,
        )


@admin.register(Purchase)
class PurchaseAdmin(admin.ModelAdmin):
    list_display = [
        'user', 'summary', 'amount', 'payment_method', 'source', 'status',
        'needs_review', 'provider_order_number', 'next_check_at', 'created_at',
    ]
    list_filter = [
        'payment_method', 'source', 'status', 'needs_review', 'created_at',
    ]
    search_fields = [
        'user__username', 'summary__titre', 'transaction_id',
        'provider_order_number',
    ]
    readonly_fields = [
        'created_at', 'completed_at', 'provider_order_number',
        'last_checked_at', 'check_attempts', 'next_check_at', 'needs_review',
        'reconciliation_note', 'provider_last_response',
    ]
    date_hierarchy = 'created_at'
    actions = [verifier_flexpay_maintenant]

    def get_queryset(self, request):
        return super().get_queryset(request).select_related(
            'user', 'summary', 'service', 'payer'
        )


@admin.register(Service)
class ServiceAdmin(admin.ModelAdmin):
    list_display = ['nom', 'type', 'price', 'currency', 'duree_mois',
                    'allow_summary_generation', 'allow_qcm_generation',
                    'quota_resumes_mensuel', 'plafond_resumes_journalier',
                    'quota_qcm_mensuel', 'plafond_qcm_journalier',
                    'referral_bonus_generations',
                    'is_active', 'created_at']
    list_filter = ['type', 'currency', 'is_active', 'created_at']
    search_fields = ['nom', 'description']
    readonly_fields = ['created_at']
    date_hierarchy = 'created_at'
    list_editable = ['is_active']


@admin.register(Abonnement)
class AbonnementAdmin(admin.ModelAdmin):
    list_display = ['user', 'service', 'status', 'date_debut', 'date_fin',
                    'quota_resumes_mensuel', 'quota_resumes_consomme',
                    'quota_resumes_jour_consomme',
                    'quota_qcm_mensuel', 'quota_qcm_consomme',
                    'quota_qcm_jour_consomme', 'auto_renew', 'progress']
    list_filter = ['status', 'auto_renew', 'date_debut', 'date_fin']
    search_fields = ['user__username', 'service__nom']
    readonly_fields = ['created_at', 'quota_resumes_consomme',
                       'quota_resumes_periode_debut', 'quota_resumes_jour',
                       'quota_resumes_jour_consomme',
                       'quota_qcm_consomme',
                       'quota_qcm_periode_debut', 'quota_qcm_jour',
                       'quota_qcm_jour_consomme']
    date_hierarchy = 'date_debut'
    list_editable = ['status', 'auto_renew', 'progress']


@admin.register(ExchangeRate)
class ExchangeRateAdmin(admin.ModelAdmin):
    list_display = ['from_currency', 'to_currency', 'rate',
                    'effective_from', 'is_active', 'created_at']
    list_filter = ['from_currency', 'to_currency', 'is_active']
    ordering = ['-effective_from']


@admin.register(TrialConfig)
class TrialConfigAdmin(admin.ModelAdmin):
    list_display = ['id', 'enabled', 'duration_days', 'daily_limit',
                    'total_limit', 'updated_at']
    list_display_links = ['id']
    list_editable = ['enabled', 'duration_days', 'daily_limit', 'total_limit']


@admin.register(UserTrial)
class UserTrialAdmin(admin.ModelAdmin):
    list_display = ['user', 'status', 'start_at', 'end_at',
                    'total_used', 'total_limit', 'day_used', 'day_date']
    list_filter = ['status']
    search_fields = ['user__username']
    readonly_fields = ['start_at', 'end_at', 'total_used', 'day_used',
                       'day_date', 'created_at']


from .models import ReferralConfig, ReferralBonus


@admin.register(ReferralConfig)
class ReferralConfigAdmin(admin.ModelAdmin):
    list_display = ['id', 'enabled', 'updated_at']
    list_display_links = ['id']


@admin.register(ReferralBonus)
class ReferralBonusAdmin(admin.ModelAdmin):
    list_display = ['id', 'parrain', 'filleul', 'abonnement',
                    'generations', 'created_at']
    list_filter = ['generations', 'created_at']
    search_fields = ['parrain__username', 'filleul__username']
    readonly_fields = ['parrain', 'filleul', 'abonnement', 'generations',
                       'created_at', 'note']


from .models import HourPack, HourWallet, HourCreditTransaction, ReferralPurchaseBonus as _RPB


@admin.register(HourPack)
class HourPackAdmin(admin.ModelAdmin):
    list_display = ['nom', 'minutes', 'price', 'currency', 'is_active',
                    'is_promo', 'display_order']
    list_editable = ['is_active', 'is_promo', 'display_order']
    list_filter = ['is_active', 'is_promo', 'currency']


@admin.register(HourWallet)
class HourWalletAdmin(admin.ModelAdmin):
    list_display = ['user', 'trial_seconds', 'bonus_seconds',
                    'purchased_seconds', 'updated_at']
    search_fields = ['user__username']
    readonly_fields = ['user', 'trial_seconds', 'bonus_seconds',
                       'purchased_seconds', 'updated_at']

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(HourCreditTransaction)
class HourCreditTransactionAdmin(admin.ModelAdmin):
    list_display = ['user', 'operation', 'seconds', 'status',
                    'balance_after', 'created_at']
    list_filter = ['operation', 'status']
    search_fields = ['user__username', 'reference']
    readonly_fields = [f.name for f in HourCreditTransaction._meta.fields]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(_RPB)
class ReferralPurchaseBonusAdmin(admin.ModelAdmin):
    list_display = ['parrain', 'filleul', 'seconds', 'seuil_secondes',
                    'achats_eligibles_secondes', 'statut', 'created_at']
    list_filter = ['statut']
    readonly_fields = ['parrain', 'filleul', 'purchase', 'seconds',
                       'seuil_secondes', 'achats_eligibles_secondes',
                       'statut', 'created_at']

    def has_add_permission(self, request):
        return False
