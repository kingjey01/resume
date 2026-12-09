"""Moteur de commissions historisées : CP, président, plateforme.

Un barème (`CommissionRate`) s'applique aux ventes dont la date de
confirmation est comprise entre sa date d'effet et le barème suivant. Les
mandats de président sont attribués selon la même date de confirmation.
"""
from datetime import datetime, time, timedelta
from decimal import Decimal, ROUND_HALF_UP

from django.conf import settings
from django.db.models import Sum
from django.db.models.functions import Coalesce
from django.utils import timezone

from courses.models import Summary
from payments.models import Purchase

from .models import CommissionPayment, CommissionRate, PresidentMandate

DEFAULT_CP = Decimal('30.00')
DEFAULT_PRESIDENT = Decimal('10.00')
DEFAULT_PLATFORM = Decimal('60.00')
MONEY_QUANT = Decimal('0.01')


def money(value):
    return (Decimal(value or 0)).quantize(MONEY_QUANT, rounding=ROUND_HALF_UP)


def _aware_datetime(day, end_of_day=False):
    """Borne datetime du jour, dans le régime temporel du projet.

    La production tourne avec `USE_TZ = False` : les périodes
    (`periods.resolve_period`) sont alors NAIVES, et convertir seulement la
    borne du mandat en datetime aware provoquait le `TypeError: can't compare
    offset-naive and offset-aware datetimes` de la supervision président.
    On suit donc `settings.USE_TZ`, comme `periods._ensure_local` : aware
    quand le projet stocke en UTC, naive quand il stocke en heure locale.
    """
    dt = datetime.combine(
        day,
        time.max if end_of_day else time.min,
    )
    if settings.USE_TZ and timezone.is_naive(dt):
        return timezone.make_aware(dt, timezone.get_default_timezone())
    return dt


def rate_at(moment):
    """Barème actif à `moment` ; repli 30/10/60 si aucun barème."""
    rate = (
        CommissionRate.objects
        .filter(effective_from__lte=moment)
        .order_by('-effective_from', '-id')
        .first()
    )
    if rate:
        return rate
    return CommissionRate(
        cp_rate=DEFAULT_CP,
        president_rate=DEFAULT_PRESIDENT,
        platform_rate=DEFAULT_PLATFORM,
    )


def rate_segments(start, end):
    """Découpe [start, end) selon les barèmes, sans trou."""
    rates = list(
        CommissionRate.objects
        .filter(effective_from__lt=end)
        .order_by('effective_from', 'id')
    )
    points = [start]
    for rate in rates:
        if start < rate.effective_from < end:
            points.append(rate.effective_from)
    points.append(end)
    segments = []
    for i in range(len(points) - 1):
        seg_start, seg_end = points[i], points[i + 1]
        if seg_start >= seg_end:
            continue
        segments.append((seg_start, seg_end, rate_at(seg_start)))
    return segments


def sales_queryset():
    return Purchase.objects.filter(
        summary__isnull=False,
        service__isnull=True,
        status='completed',
    ).annotate(confirmed_at=Coalesce('completed_at', 'created_at'))


def sales_for_cp(cp):
    return sales_queryset().filter(summary__author_user=cp)


def period_commission_for_cp(cp, start, end):
    """Montants et parts CP/président/plateforme d'un CP sur la période."""
    base = sales_for_cp(cp).filter(confirmed_at__gte=start, confirmed_at__lt=end)
    amount = base.aggregate(total=Sum('amount'))['total'] or Decimal('0')
    cp_commission = Decimal('0')
    president_commission = Decimal('0')
    platform_commission = Decimal('0')

    for seg_start, seg_end, rate in rate_segments(start, end):
        seg = base.filter(confirmed_at__gte=seg_start, confirmed_at__lt=seg_end)
        seg_amount = seg.aggregate(total=Sum('amount'))['total'] or Decimal('0')
        cp_commission += seg_amount * rate.cp_rate / Decimal('100')
        president_commission += seg_amount * rate.president_rate / Decimal('100')
        platform_commission += seg_amount * rate.platform_rate / Decimal('100')

    return {
        'amount': money(amount),
        'cp_commission': money(cp_commission),
        'president_commission': money(president_commission),
        'platform_commission': money(platform_commission),
        'rate': rate_at(end - timedelta(microseconds=1)),
    }


def sales_for_mandate(mandate, start, end):
    """Ventes des CP de l'université, attribuées au mandat sur la période."""
    mandate_start = _aware_datetime(mandate.start_date)
    mandate_end = (
        _aware_datetime(mandate.end_date, end_of_day=True)
        if mandate.end_date else None
    )
    qs = (
        sales_queryset()
        .filter(
            summary__author_user__profile__universite=mandate.universite,
            confirmed_at__gte=max(start, mandate_start),
        )
        .filter(confirmed_at__lt=end)
    )
    if mandate_end:
        qs = qs.filter(confirmed_at__lte=mandate_end)
    return qs


def period_commission_for_mandate(mandate, start, end):
    base = sales_for_mandate(mandate, start, end)
    amount = base.aggregate(total=Sum('amount'))['total'] or Decimal('0')
    president_commission = Decimal('0')
    for seg_start, seg_end, rate in rate_segments(start, end):
        seg = base.filter(confirmed_at__gte=seg_start, confirmed_at__lt=seg_end)
        seg_amount = seg.aggregate(total=Sum('amount'))['total'] or Decimal('0')
        president_commission += seg_amount * rate.president_rate / Decimal('100')
    return {
        'amount': money(amount),
        'president_commission': money(president_commission),
        'cp_count': base.values('summary__author_user_id').distinct().count(),
        'sales_count': base.values('summary_id').distinct().count(),
        'rate': rate_at(end - timedelta(microseconds=1)),
    }


def confirmed_payments(user, beneficiary_type, start, end, universite=None):
    qs = CommissionPayment.objects.filter(
        user=user,
        beneficiary_type=beneficiary_type,
        confirmed_at__isnull=False,
        period_start__lt=end.date() + timedelta(days=1),
        period_end__gte=start.date(),
    )
    if universite is not None:
        qs = qs.filter(universite=universite)
    return qs


def paid_total(user, beneficiary_type, start, end, universite=None):
    return money(
        confirmed_payments(user, beneficiary_type, start, end, universite)
        .aggregate(total=Sum('amount'))['total']
    )


def payment_rows(user, beneficiary_type, start, end, universite=None):
    return confirmed_payments(user, beneficiary_type, start, end, universite).order_by('-confirmed_at')


def payment_status(acquired, paid):
    acquired, paid = Decimal(acquired), Decimal(paid)
    if paid <= 0:
        return 'unpaid', 'Non payé'
    if paid >= acquired:
        return 'paid', 'Payé intégralement'
    return 'partial', 'Partiellement payé'


def confirm_payment(payment, actor=None):
    """Confirme un paiement (une seule fois) et renvoie son état final."""
    if payment.confirmed_at is not None:
        return payment
    payment.confirmed_at = timezone.now()
    if actor and not payment.created_by_id:
        payment.created_by = actor
    payment.full_clean()
    payment.save(update_fields=['confirmed_at', 'created_by'])
    return payment
