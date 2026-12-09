"""
Module financier des Chefs de Promotion (CP).

Règles :
- Seuls les résumés dont `Summary.author_user` est le CP connecté sont pris en
  compte.
- Seules les ventes individuelles de résumés comptent. Les abonnements
  (`Purchase.service`) sont exclus.
- Une vente est confirmée par `Purchase.status == 'completed'`. La date de
  confirmation est `completed_at`, avec repli sur `created_at` pour les
  anciennes lignes.
- Le nombre de résumés vendus est le nombre de résumés DISTINCTS ayant au moins
  une vente confirmée sur la période ; le nombre de transactions est exposé
  séparément.
- La commission CP est calculée côté serveur avec `Decimal` et le barème
  historisé (`CommissionRate`, 30 % par défaut).
- Les paiements confirmés sont lus dans `CommissionPayment` ; un paiement non
  confirmé n'est jamais compté.
"""
import logging
from datetime import datetime, timedelta
from decimal import Decimal, ROUND_HALF_UP

from django.conf import settings
from django.core.cache import cache
from django.db.models import Count, Q, Sum
from django.db.models.functions import Coalesce, TruncDay
from django.utils import timezone

from analytics import commissions
from analytics.periods import day_key, iso, local_now, resolve_period
from courses.models import Summary
from payments.models import Purchase

logger = logging.getLogger(__name__)

MONEY_QUANT = Decimal('0.01')
MONTHS_FR = (
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
)
CACHE_TTL = 60
CACHE_VERSION_PREFIX = 'cp_finance:version:'


def _ttl():
    return int(getattr(settings, 'CP_FINANCIAL_CACHE_TTL', CACHE_TTL) or 0)


def _money(value):
    """Decimal → chaîne à 2 décimales (calcul financier conservé côté serveur)."""
    if value is None:
        value = Decimal('0')
    return str(Decimal(value).quantize(MONEY_QUANT, rounding=ROUND_HALF_UP))


def _make_aware(dt):
    if settings.USE_TZ and timezone.is_naive(dt):
        return timezone.make_aware(dt, timezone.get_default_timezone())
    return dt


def _month_bounds(year, month):
    start = _make_aware(datetime(year, month, 1))
    if month == 12:
        end = _make_aware(datetime(year + 1, 1, 1))
    else:
        end = _make_aware(datetime(year, month + 1, 1))
    return start, end


def _previous_month(year, month):
    if month == 1:
        return year - 1, 12
    return year, month - 1


def resolve_cp_period(params):
    """
    Période financière CP.

    - `period=month&month=YYYY-MM` (mois précis)
    - `period=this_month`
    - `period=last_month`
    - `period=custom&start_date=YYYY-MM-DD&end_date=YYYY-MM-DD`

    Les bornes sont demi-ouvertes [start, end) et calculées dans le fuseau
    Django (Africa/Kinshasa).
    """
    key = (params.get('period') or 'this_month').strip()
    now = local_now()

    if key == 'month':
        month_param = (params.get('month') or now.strftime('%Y-%m')).strip()
        try:
            parsed = datetime.strptime(month_param, '%Y-%m')
        except (TypeError, ValueError):
            raise ValueError('Le paramètre month doit être au format YYYY-MM.')
        year, month = parsed.year, parsed.month
        start, end = _month_bounds(year, month)
        prev_year, prev_month = _previous_month(year, month)
        previous_start, previous_end = _month_bounds(prev_year, prev_month)
        return {
            'key': 'month',
            'label': f"{MONTHS_FR[month - 1]} {year}",
            'start': start,
            'end': end,
            'previous_start': previous_start,
            'previous_end': previous_end,
        }

    if key == 'custom':
        start_raw = (params.get('start_date') or '').strip()
        end_raw = (params.get('end_date') or '').strip()
        try:
            start_day = datetime.strptime(start_raw, '%Y-%m-%d')
            end_day = datetime.strptime(end_raw, '%Y-%m-%d')
        except (TypeError, ValueError):
            raise ValueError(
                'start_date et end_date sont requis au format YYYY-MM-DD.'
            )
        if start_day > end_day:
            raise ValueError('La date de début doit précéder la date de fin.')
        if (end_day - start_day).days > 366:
            raise ValueError('La période personnalisée ne peut pas dépasser 366 jours.')
        start = _make_aware(start_day)
        end = _make_aware(end_day + timedelta(days=1))  # fin inclusive
        span = end - start
        return {
            'key': 'custom',
            'label': f'Du {start_raw} au {end_raw}',
            'start': start,
            'end': end,
            'previous_start': start - span,
            'previous_end': start,
        }

    if key not in ('this_month', 'last_month'):
        raise ValueError(
            'Période invalide. Utilisez this_month, last_month, month ou custom.'
        )
    period = resolve_period(key)
    return period


# ─── Cache par CP ────────────────────────────────────────────────────

def _cache_version(cp_id):
    if _ttl() <= 0:
        return None
    try:
        version = cache.get(f'{CACHE_VERSION_PREFIX}{cp_id}')
        if version is None:
            cache.add(f'{CACHE_VERSION_PREFIX}{cp_id}', 1, timeout=None)
            version = cache.get(f'{CACHE_VERSION_PREFIX}{cp_id}') or 1
        return version
    except Exception as exc:
        logger.warning('Cache financier CP indisponible (version): %s', exc)
        return None


def invalidate_cp_finance_cache(cp_id):
    """Invalide le cache agrégé d'un CP après une vente/remboursement."""
    if not cp_id or _ttl() <= 0:
        return
    try:
        key = f'{CACHE_VERSION_PREFIX}{cp_id}'
        try:
            cache.incr(key)
        except ValueError:
            cache.set(key, 2, timeout=None)
    except Exception as exc:
        logger.warning('Cache financier CP indisponible (invalidation): %s', exc)


def _cache_key(cp_id, start, end):
    version = _cache_version(cp_id)
    if version is None:
        return None
    return f'cp_finance:data:{version}:{cp_id}:{start.isoformat()}:{end.isoformat()}'


# ─── Requêtes de base ────────────────────────────────────────────────

def _sales_queryset(cp):
    """Ventes individuelles confirmées des résumés du CP."""
    return Purchase.objects.filter(
        summary__isnull=False,
        service__isnull=True,
        summary__author_user=cp,
        status='completed',
    ).annotate(
        confirmed_at=Coalesce('completed_at', 'created_at'),
    )


def _sales_in_period(cp, start, end):
    return _sales_queryset(cp).filter(
        confirmed_at__gte=start,
        confirmed_at__lt=end,
    )


def _generated_in_period(cp, start, end):
    return Summary.objects.filter(
        author_user=cp,
        created_at__gte=start,
        created_at__lt=end,
    )


def _period_metrics(period, cp):
    start, end = period['start'], period['end']
    generated_qs = _generated_in_period(cp, start, end)
    generated_count = generated_qs.count()
    generated_ids = generated_qs.values('id')

    sales = _sales_in_period(cp, start, end)
    sold_summaries_count = sales.values('summary_id').distinct().count()
    transaction_count = sales.count()
    sold_generated_count = sales.filter(
        summary_id__in=generated_ids,
    ).values('summary_id').distinct().count()

    amount = sales.aggregate(total=Sum('amount'))['total'] or Decimal('0')
    parts = commissions.period_commission_for_cp(cp, start, end)
    commission = Decimal(parts['cp_commission'])
    platform = Decimal(parts['platform_commission'])
    unsold_count = max(generated_count - sold_generated_count, 0)
    rate = (
        round(sold_generated_count / generated_count * 100, 1)
        if generated_count else 0.0
    )

    daily_rows = (
        sales.annotate(day=TruncDay('confirmed_at'))
        .values('day')
        .annotate(count=Count('id'), total=Sum('amount'))
        .order_by('day')
    )
    daily_by_key = {
        day_key(row['day']): {
            'date': day_key(row['day']),
            'count': row['count'],
            'total': _money(row['total']),
        }
        for row in daily_rows
    }
    daily = []
    cursor = start
    while cursor < end:
        key = day_key(cursor)
        daily.append(daily_by_key.get(key, {
            'date': key,
            'count': 0,
            'total': _money(0),
        }))
        cursor += timedelta(days=1)

    top_days = sorted(
        daily,
        key=lambda d: (Decimal(d['total']), d['count']),
        reverse=True,
    )[:5]

    return {
        'generated_count': generated_count,
        'sold_summaries_count': sold_summaries_count,
        'sold_generated_count': sold_generated_count,
        'transaction_count': transaction_count,
        'unsold_count': unsold_count,
        'commercialization_rate': rate,
        'amount_sales': _money(amount),
        'commission': _money(commission),
        'platform_share': _money(platform),
        'daily_sales': daily,
        'top_days': top_days,
    }


def get_cp_financial_summary(cp, period):
    """
    Tableau de bord financier agrégé du CP pour une période.
    Le cache est strictement privé au CP et versionné par CP.
    """
    cache_key = _cache_key(cp.id, period['start'], period['end'])
    if cache_key:
        try:
            cached = cache.get(cache_key)
            if cached is not None:
                return cached
        except Exception as exc:
            logger.warning('Cache financier CP indisponible (get): %s', exc)

    current = _period_metrics(period, cp)
    previous = None
    if period.get('previous_start') and period.get('previous_end'):
        previous = _period_metrics({
            'start': period['previous_start'],
            'end': period['previous_end'],
        }, cp)

    previous_amount = (
        Decimal(previous['amount_sales']) if previous else Decimal('0')
    )
    current_amount = Decimal(current['amount_sales'])
    if previous is None or previous_amount == 0:
        evolution = None if current_amount != 0 else 0.0
    else:
        evolution = round(
            float((current_amount - previous_amount) / previous_amount * 100), 1
        )

    published_qs = Summary.objects.filter(author_user=cp, is_validated=True)
    published_total = published_qs.count()
    published_in_period = _generated_in_period(
        cp, period['start'], period['end']
    ).filter(is_validated=True).count()
    rate = commissions.rate_at(period['end'] - timedelta(microseconds=1))
    paid = commissions.paid_total(
        cp, commissions.CommissionPayment.BENEFICIARY_CP,
        period['start'], period['end'],
    )
    acquired = Decimal(current['commission'])
    status_code, status_label = commissions.payment_status(acquired, paid)
    payment_rows = [
        {
            'date': iso(p.confirmed_at),
            'amount': _money(p.amount),
            'reference': p.reference or '',
            'period_start': p.period_start.isoformat(),
            'period_end': p.period_end.isoformat(),
        }
        for p in commissions.payment_rows(
            cp, commissions.CommissionPayment.BENEFICIARY_CP,
            period['start'], period['end'],
        )
    ]

    data = {
        'currency': 'CDF',
        'commission_rate': float(commissions.rate_at(period['end'] - timedelta(microseconds=1)).cp_rate),
        'period': {
            'key': period['key'],
            'label': period['label'],
            'start': iso(period['start']),
            'end': iso(period['end']),
        },
        'production': {
            'generated_count': current['generated_count'],
            'published_total': published_total,
            'published_in_period': published_in_period,
            'available_for_sale_total': published_total,
        },
        'sales': {
            'sold_summaries_count': current['sold_summaries_count'],
            'sold_generated_in_period': current['sold_generated_count'],
            'transaction_count': current['transaction_count'],
            'amount': current['amount_sales'],
        },
        'unsold': {
            'count': current['unsold_count'],
        },
        'commercialization_rate': current['commercialization_rate'],
        'commission': {
            'rate': float(rate.cp_rate),
            'president_rate': float(rate.president_rate),
            'platform_rate': float(rate.platform_rate),
            'acquired': current['commission'],
            'platform_share': current['platform_share'],
            'paid': _money(paid),
            'remaining': _money(max(acquired - paid, Decimal('0'))),
            'status': status_code,
            'status_label': status_label,
            'payment_tracking_available': True,
            'payments': payment_rows,
        },
        'comparison': {
            'previous_amount': previous['amount_sales'] if previous else None,
            'previous_generated': previous['generated_count'] if previous else None,
            'evolution_percent': evolution,
        },
        'daily_sales': current['daily_sales'],
        'top_days': current['top_days'],
    }

    if cache_key:
        try:
            cache.set(cache_key, data, timeout=_ttl())
        except Exception as exc:
            logger.warning('Cache financier CP indisponible (set): %s', exc)
    return data


def get_cp_financial_sales(cp, period, page=1, page_size=20):
    """Historique paginé des ventes individuelles du CP sur la période."""
    page = max(1, int(page))
    page_size = min(100, max(1, int(page_size)))
    sales = (
        _sales_in_period(cp, period['start'], period['end'])
        .select_related('summary', 'summary__course')
        .prefetch_related(
            'summary__course__promotions',
            'summary__course__filieres',
        )
        .order_by('-confirmed_at', '-id')
    )
    total = sales.count()
    start = (page - 1) * page_size
    rows = sales[start:start + page_size]

    results = []
    for sale in rows:
        summary = sale.summary
        course = summary.course
        promotion = course.promotions.first()
        filiere = course.filieres.first()
        sale_rate = commissions.rate_at(sale.confirmed_at)
        commission = (sale.amount * sale_rate.cp_rate / Decimal('100')).quantize(
            MONEY_QUANT, rounding=ROUND_HALF_UP
        )
        results.append({
            'id': sale.id,
            'date': iso(sale.confirmed_at),
            'summary_id': summary.id,
            'summary_title': summary.titre,
            'course_name': course.nom,
            'promotion': promotion.nom if promotion else None,
            'filiere': filiere.nom if filiere else None,
            'amount': _money(sale.amount),
            'commission': _money(commission),
            'status': 'completed',
            'status_label': 'Complété',
        })

    return {
        'currency': 'CDF',
        'commission_rate': float(commissions.rate_at(period['end'] - timedelta(microseconds=1)).cp_rate),
        'period': {
            'key': period['key'],
            'label': period['label'],
            'start': iso(period['start']),
            'end': iso(period['end']),
        },
        'count': total,
        'page': page,
        'page_size': page_size,
        'total_pages': (total + page_size - 1) // page_size,
        'results': results,
    }
