"""Administration des barèmes, mandats et paiements de commissions."""
from django.contrib import admin, messages
from django.db import models
from django.utils import timezone

from . import commissions
from .models import CommissionPayment, CommissionRate, Expense, PresidentMandate


@admin.register(CommissionRate)
class CommissionRateAdmin(admin.ModelAdmin):
    list_display = [
        'effective_from', 'cp_rate', 'president_rate', 'platform_rate',
        'created_at',
    ]
    readonly_fields = ['created_at', 'created_by']
    ordering = ['-effective_from']

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)

    def has_change_permission(self, request, obj=None):
        # Un barème existant ne se modifie pas : on ajoute un nouveau barème,
        # ce qui préserve l'historique des ventes déjà confirmées.
        return obj is None and super().has_change_permission(request, obj)


@admin.register(PresidentMandate)
class PresidentMandateAdmin(admin.ModelAdmin):
    list_display = [
        'president', 'universite', 'academic_year', 'start_date', 'end_date',
    ]
    list_filter = ['universite', 'academic_year']
    search_fields = ['president__username', 'president__first_name',
                     'president__last_name', 'universite__nom']
    readonly_fields = ['created_at', 'created_by']

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)


def _payment_remaining(payment):
    """Solde restant avant ce paiement (CP ou président)."""
    from datetime import timedelta
    from decimal import Decimal
    from . import commissions

    start = commissions._aware_datetime(payment.period_start)
    end = commissions._aware_datetime(
        payment.period_end + timedelta(days=1)
    )
    if payment.beneficiary_type == 'cp':
        acquired = Decimal(commissions.period_commission_for_cp(
            payment.user, start, end,
        )['cp_commission'])
        paid = commissions.paid_total(
            payment.user, 'cp', start, end,
        )
    else:
        total = Decimal('0')
        for mandate in commissions.PresidentMandate.objects.filter(
            president=payment.user,
            universite=payment.universite,
            start_date__lte=payment.period_end,
        ).filter(
            models.Q(end_date__isnull=True) |
            models.Q(end_date__gte=payment.period_start)
        ):
            total += Decimal(commissions.period_commission_for_mandate(
                mandate, start, end,
            )['president_commission'])
        acquired = total
        paid = commissions.paid_total(
            payment.user, 'president', start, end,
            universite=payment.universite,
        )
    return max(acquired - paid, Decimal('0'))


def _notify(payment):
    from notifications.models import AppNotification, UserNotification
    from notifications.tasks import send_fcm_notification
    from . import commissions

    label = payment.get_beneficiary_type_display()
    remaining = _payment_remaining(payment)
    status = 'payé intégralement' if remaining <= 0 else (
        'partiellement payé' if payment.amount > 0 else 'non payé'
    )
    notif = AppNotification.objects.create(
        title='💳 Commission payée',
        body=(
            f'{label} : paiement de {payment.amount} CDF enregistré pour la '
            f'période du {payment.period_start} au {payment.period_end}. '
            f'Statut : {status}. Solde restant : {remaining} CDF. '
            f'Référence : {payment.reference or "—"}.'
        ),
        notification_type='payment',
        sender=payment.created_by,
    )
    un, created = UserNotification.objects.get_or_create(
        user=payment.user, notification=notif,
    )
    if created:
        send_fcm_notification.apply_async(args=[[un.id]], countdown=1)


@admin.register(CommissionPayment)
class CommissionPaymentAdmin(admin.ModelAdmin):
    list_display = [
        'beneficiary_type', 'user', 'universite', 'period_start',
        'period_end', 'amount', 'reference', 'confirmed_at',
    ]
    list_filter = ['beneficiary_type', 'universite', 'confirmed_at']
    search_fields = ['user__username', 'reference']
    readonly_fields = ['confirmed_at', 'created_at', 'created_by']
    actions = ['confirmer_les_paiements']

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)

    @admin.action(description='Confirmer les paiements sélectionnés')
    def confirmer_les_paiements(self, request, queryset):
        confirmes = 0
        refuses = 0
        for payment in queryset.filter(confirmed_at__isnull=True):
            remaining = _payment_remaining(payment)
            if payment.amount > remaining:
                refuses += 1
                self.message_user(
                    request,
                    f'Paiement {payment.reference or payment.id} refusé : '
                    f'{payment.amount} CDF dépasse le solde restant '
                    f'({remaining} CDF).',
                    level=messages.ERROR,
                )
                continue
            commissions.confirm_payment(payment, actor=request.user)
            _notify(payment)
            confirmes += 1
        self.message_user(
            request,
            f'{confirmes} paiement(s) confirmé(s) et notifié(s)'
            + (f', {refuses} refusé(s).' if refuses else '.'),
            level=messages.SUCCESS if not refuses else messages.WARNING,
        )


@admin.register(Expense)
class ExpenseAdmin(admin.ModelAdmin):
    list_display = ['spent_on', 'category', 'label', 'amount', 'created_by']
    list_filter = ['category', 'spent_on']
    search_fields = ['label', 'note']
    date_hierarchy = 'spent_on'
    readonly_fields = ['created_at', 'created_by']

    def save_model(self, request, obj, form, change):
        if not obj.created_by_id:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)
