"""Tableau de bord financier des présidents des CP."""
from datetime import timedelta
from decimal import Decimal
from functools import reduce
from operator import or_

from django.contrib.auth.models import User
from django.db.models import Q, Sum
from django.utils import timezone

from . import commissions, cp_financial
from .models import PresidentMandate


def active_mandates(user, period):
    """Mandats du président qui chevauchent la période demandée."""
    start_day = period['start'].date()
    end_day = period['end'].date()
    return list(
        PresidentMandate.objects.filter(president=user)
        .filter(Q(end_date__isnull=True) | Q(end_date__gte=start_day))
        .filter(start_date__lte=end_day)
        .select_related('universite')
        .order_by('start_date')
    )


def _mandate_q(mandate, start, end):
    mandate_start = commissions._aware_datetime(mandate.start_date)
    mandate_end = (
        commissions._aware_datetime(mandate.end_date, end_of_day=True)
        if mandate.end_date else None
    )
    q = Q(
        summary__author_user__profile__universite=mandate.universite,
        confirmed_at__gte=max(start, mandate_start),
    )
    if mandate_end:
        q &= Q(confirmed_at__lte=mandate_end)
    return q


def president_sales(user, period):
    mandates = active_mandates(user, period)
    if not mandates:
        return commissions.sales_queryset().none(), mandates
    query = reduce(
        or_,
        [_mandate_q(m, period['start'], period['end']) for m in mandates],
    )
    sales = commissions.sales_queryset().filter(
        query, confirmed_at__gte=period['start'], confirmed_at__lt=period['end'],
    ).distinct()
    return sales, mandates


def get_president_summary(user, period):
    sales, mandates = president_sales(user, period)
    amount = sales.aggregate(total=Sum('amount'))['total'] or Decimal('0')

    commission_total = Decimal('0')
    cp_ids = set()
    for mandate in mandates:
        part = commissions.period_commission_for_mandate(
            mandate, period['start'], period['end'],
        )
        commission_total += Decimal(part['president_commission'])
        cp_ids.update(
            commissions.sales_for_mandate(
                mandate, period['start'], period['end'],
            ).values_list('summary__author_user_id', flat=True)
        )

    paid = commissions.paid_total(
        user, commissions.CommissionPayment.BENEFICIARY_PRESIDENT,
        period['start'], period['end'],
    )
    status_code, status_label = commissions.payment_status(
        commission_total, paid,
    )
    payment_rows = [
        {
            'date': cp_financial.iso(p.confirmed_at),
            'amount': cp_financial._money(p.amount),
            'reference': p.reference or '',
            'period_start': p.period_start.isoformat(),
            'period_end': p.period_end.isoformat(),
        }
        for p in commissions.payment_rows(
            user, commissions.CommissionPayment.BENEFICIARY_PRESIDENT,
            period['start'], period['end'],
        )
    ]

    by_cp = []
    for cp in User.objects.filter(id__in=cp_ids).order_by('username'):
        cp_sales = sales.filter(summary__author_user=cp)
        cp_amount = cp_sales.aggregate(total=Sum('amount'))['total'] or Decimal('0')
        cp_part = Decimal('0')
        for sale in cp_sales:
            rate = commissions.rate_at(sale.confirmed_at)
            cp_part += sale.amount * rate.president_rate / Decimal('100')
        by_cp.append({
            'cp_id': cp.id,
            'cp_name': cp.get_full_name() or cp.username,
            'sales_amount': cp_financial._money(cp_amount),
            'president_commission': cp_financial._money(cp_part),
        })

    daily = []
    cursor = period['start']
    while cursor < period['end']:
        daily.append({'date': cp_financial.day_key(cursor)})
        cursor += timedelta(days=1)
    daily_amounts = {}
    for sale in sales:
        key = cp_financial.day_key(sale.confirmed_at)
        daily_amounts[key] = daily_amounts.get(key, Decimal('0')) + sale.amount
    for point in daily:
        point['amount'] = cp_financial._money(daily_amounts.get(point['date'], 0))

    return {
        'currency': 'CDF',
        'period': {
            'key': period['key'],
            'label': period['label'],
            'start': cp_financial.iso(period['start']),
            'end': cp_financial.iso(period['end']),
        },
        'mandates': [
            {
                'id': m.id,
                'universite': m.universite.nom,
                'academic_year': m.academic_year,
                'start_date': m.start_date.isoformat(),
                'end_date': m.end_date.isoformat() if m.end_date else None,
            }
            for m in mandates
        ],
        'cp_count': len(cp_ids),
        'sales_count': sales.values('summary_id').distinct().count(),
        'sales_amount': cp_financial._money(amount),
        'commission': {
            'rate': float(
                commissions.rate_at(
                    period['end'] - timedelta(microseconds=1)
                ).president_rate
            ),
            'acquired': cp_financial._money(commission_total),
            'paid': cp_financial._money(paid),
            'remaining': cp_financial._money(
                max(commission_total - paid, Decimal('0'))
            ),
            'status': status_code,
            'status_label': status_label,
            'payments': payment_rows,
        },
        'by_cp': by_cp,
        'daily': daily,
    }


def get_president_sales(user, period, page=1, page_size=20):
    sales, mandates = president_sales(user, period)
    total = sales.count()
    page = max(1, int(page))
    page_size = min(100, max(1, int(page_size)))
    start = (page - 1) * page_size
    rows = sales.select_related(
        'summary', 'summary__course', 'summary__author_user',
    ).order_by('-confirmed_at', '-id')[start:start + page_size]

    results = []
    for sale in rows:
        rate = commissions.rate_at(sale.confirmed_at)
        commission = (
            sale.amount * rate.president_rate / Decimal('100')
        ).quantize(commissions.MONEY_QUANT)
        results.append({
            'id': sale.id,
            'date': cp_financial.iso(sale.confirmed_at),
            'cp_id': sale.summary.author_user_id,
            'cp_name': (
                sale.summary.author_user.get_full_name()
                or sale.summary.author_user.username
            ) if sale.summary.author_user else '—',
            'summary_title': sale.summary.titre,
            'course_name': sale.summary.course.nom,
            'amount': cp_financial._money(sale.amount),
            'commission': cp_financial._money(commission),
            'status': 'completed',
        })

    return {
        'currency': 'CDF',
        'count': total,
        'page': page,
        'page_size': page_size,
        'total_pages': (total + page_size - 1) // page_size,
        'mandates': [
            {
                'universite': m.universite.nom,
                'academic_year': m.academic_year,
            }
            for m in mandates
        ],
        'results': results,
    }
