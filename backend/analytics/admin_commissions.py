"""Vue financière globale de l'administration : commissions, filtres, paiements."""
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth.models import User
from django.db.models import Q

from . import commissions, cp_financial
from .models import CommissionPayment, PresidentMandate


def _cp_rows(period, universite_id=None, president_id=None, cp_id=None):
    qs = User.objects.filter(profile__groupe='CP')
    if universite_id:
        qs = qs.filter(profile__universite_id=universite_id)
    if president_id:
        unis = PresidentMandate.objects.filter(
            president_id=president_id,
        ).values_list('universite_id', flat=True)
        qs = qs.filter(profile__universite_id__in=unis)
    if cp_id:
        qs = qs.filter(id=cp_id)
    rows = []
    for cp in qs.select_related('profile').order_by('username'):
        parts = commissions.period_commission_for_cp(
            cp, period['start'], period['end'],
        )
        if Decimal(parts['amount']) == 0 and Decimal(parts['cp_commission']) == 0:
            if not cp_id:
                continue
        paid = commissions.paid_total(
            cp, CommissionPayment.BENEFICIARY_CP,
            period['start'], period['end'],
        )
        acquired = Decimal(parts['cp_commission'])
        status, label = commissions.payment_status(acquired, paid)
        rows.append({
            'id': cp.id,
            'name': cp.get_full_name() or cp.username,
            'universite': (
                cp.profile.universite.nom
                if cp.profile.universite else None
            ),
            'sales_amount': parts['amount'],
            'cp_commission': parts['cp_commission'],
            'president_commission': parts['president_commission'],
            'platform_commission': parts['platform_commission'],
            'paid': cp_financial._money(paid),
            'remaining': cp_financial._money(max(acquired - paid, 0)),
            'status': status,
            'status_label': label,
        })
    return rows


def _president_rows(period, universite_id=None, president_id=None):
    qs = PresidentMandate.objects.select_related('president', 'universite')
    if universite_id:
        qs = qs.filter(universite_id=universite_id)
    if president_id:
        qs = qs.filter(president_id=president_id)
    qs = qs.filter(
        Q(end_date__isnull=True) | Q(end_date__gte=period['start'].date())
    ).filter(start_date__lte=period['end'].date())

    rows = []
    for mandate in qs.order_by('universite__nom', 'president__username'):
        parts = commissions.period_commission_for_mandate(
            mandate, period['start'], period['end'],
        )
        paid = commissions.paid_total(
            mandate.president, CommissionPayment.BENEFICIARY_PRESIDENT,
            period['start'], period['end'], universite=mandate.universite,
        )
        acquired = Decimal(parts['president_commission'])
        status, label = commissions.payment_status(acquired, paid)
        rows.append({
            'id': mandate.id,
            'president_id': mandate.president_id,
            'name': (
                mandate.president.get_full_name() or mandate.president.username
            ),
            'universite': mandate.universite.nom,
            'academic_year': mandate.academic_year,
            'cp_count': parts['cp_count'],
            'sales_amount': parts['amount'],
            'president_commission': parts['president_commission'],
            'paid': cp_financial._money(paid),
            'remaining': cp_financial._money(max(acquired - paid, 0)),
            'status': status,
            'status_label': label,
        })
    return rows


def admin_commission_summary(period, universite_id=None, president_id=None,
                             cp_id=None):
    cp_rows = _cp_rows(period, universite_id, president_id, cp_id)
    president_rows = _president_rows(period, universite_id, president_id)

    total_sales = sum(Decimal(r['sales_amount']) for r in cp_rows)
    total_cp = sum(Decimal(r['cp_commission']) for r in cp_rows)
    total_president = sum(
        Decimal(r['president_commission']) for r in cp_rows
    )
    total_platform = sum(Decimal(r['platform_commission']) for r in cp_rows)
    total_cp_paid = sum(Decimal(r['paid']) for r in cp_rows)
    total_president_paid = sum(
        Decimal(r['paid']) for r in president_rows
    )

    return {
        'currency': 'CDF',
        'period': {
            'key': period['key'],
            'label': period['label'],
            'start': cp_financial.iso(period['start']),
            'end': cp_financial.iso(period['end']),
        },
        'global': {
            'sales_amount': cp_financial._money(total_sales),
            'cp_commission': cp_financial._money(total_cp),
            'president_commission': cp_financial._money(total_president),
            'platform_commission': cp_financial._money(total_platform),
            'cp_paid': cp_financial._money(total_cp_paid),
            'president_paid': cp_financial._money(total_president_paid),
            'cp_remaining': cp_financial._money(max(total_cp - total_cp_paid, 0)),
            'president_remaining': cp_financial._money(
                max(total_president - total_president_paid, 0)
            ),
        },
        'cp_rows': cp_rows,
        'president_rows': president_rows,
    }


def admin_commission_filters():
    return {
        'universities': list(
            PresidentMandate.objects.values(
                'universite_id', 'universite__nom'
            ).distinct().order_by('universite__nom')
        ),
        'presidents': list(
            PresidentMandate.objects.values(
                'president_id', 'president__username',
                'president__first_name', 'president__last_name',
            ).distinct().order_by('president__username')
        ),
        'cps': list(
            User.objects.filter(profile__groupe='CP').values(
                'id', 'username', 'first_name', 'last_name',
            ).order_by('username')
        ),
    }
