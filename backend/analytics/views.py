"""
Endpoints administrateur de statistiques de Résumé+.

Tous les endpoints :
- sont réservés aux administrateurs autorisés (staff/superuser Django
  ou profil groupe ADMIN) ;
- ne retournent que des données agrégées et anonymisées (aucun email,
  téléphone, nom, token ou contenu personnel) ;
- acceptent le filtre de période : today, last_7_days, last_30_days,
  this_week, this_month, last_month, custom (start_date/end_date).

Endpoints :
/api/admin/statistics/overview/
/api/admin/statistics/users/
/api/admin/statistics/summaries/
/api/admin/statistics/qcm/
/api/admin/statistics/transactions/
/api/admin/statistics/purchases/
/api/admin/statistics/subscriptions/
/api/admin/statistics/revenue/
/api/admin/statistics/export/excel/
/api/admin/statistics/export/csv/
"""
from django.http import HttpResponse
import logging

from django.contrib.auth.mixins import LoginRequiredMixin
from django.core.cache import caches
from django.core.exceptions import PermissionDenied
from django.views.generic import TemplateView
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from . import admin_commissions, commission_pdf, cp_financial, president, services
from .exports import build_excel_response, build_csv_response
from .periods import PERIOD_CHOICES, iso, resolve_period
from .permissions import (
    IsAdminStatisticsUser, IsCPFinancialUser, IsPresidentUser,
)

logger = logging.getLogger(__name__)

TRANSACTION_TYPES = ('summary', 'service')


class _StatsBaseView(APIView):
    """Base commune : admin uniquement + résolution de période."""
    permission_classes = [IsAuthenticated, IsAdminStatisticsUser]

    def get_period(self, request):
        period_key = request.query_params.get('period', 'last_30_days')
        if period_key not in PERIOD_CHOICES:
            raise ValueError(f"Période inconnue: {period_key}")
        return resolve_period(
            period_key,
            start_date=request.query_params.get('start_date'),
            end_date=request.query_params.get('end_date'),
        )

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            data = self.get_stats(period, request)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)
        return Response({
            'period': {
                'key': period['key'],
                'label': period['label'],
                'start': iso(period['start']),
                'end': iso(period['end']),
            },
            'data': data,
        })

    def get_stats(self, period, request):
        raise NotImplementedError


class OverviewStatsView(_StatsBaseView):
    """Cartes principales du dashboard (tous domaines agrégés)."""

    def get_stats(self, period, request):
        return services.overview_stats(period['start'], period['end'])


class UsersStatsView(_StatsBaseView):
    """Utilisateurs : total, nouveaux et évolution par jour/semaine/mois."""

    def get_stats(self, period, request):
        return services.users_stats(period['start'], period['end'])


class SummariesStatsView(_StatsBaseView):
    """Résumés générés : total, fenêtres fixes et évolutions."""

    def get_stats(self, period, request):
        return services.summaries_stats(period['start'], period['end'])


class QcmStatsView(_StatsBaseView):
    """QCM générés : total, fenêtres fixes et évolutions (classiques + personnalisés)."""

    def get_stats(self, period, request):
        return services.qcm_stats(period['start'], period['end'])


class TransactionsStatsView(_StatsBaseView):
    """
    Transactions : lancées / réussies / échouées / annulées, taux de réussite,
    évolutions. Filtres : status (pending|completed|failed|refunded),
    type (summary|service).
    """

    def get_stats(self, period, request):
        status = request.query_params.get('status')
        if status and status not in services.TRANSACTION_STATUSES:
            raise ValueError(f"Statut inconnu: {status}")
        txn_type = request.query_params.get('type')
        if txn_type and txn_type not in TRANSACTION_TYPES:
            raise ValueError(f"Type inconnu: {txn_type}")
        return services.transactions_stats(
            period['start'], period['end'], status=status, txn_type=txn_type,
        )


class PurchasesStatsView(_StatsBaseView):
    """Achats de résumés : quantités et montants (transactions réussies uniquement)."""

    def get_stats(self, period, request):
        return services.purchases_stats(period['start'], period['end'])


class SubscriptionsStatsView(_StatsBaseView):
    """
    Abonnements : actifs / nouveaux / expirés / annulés et revenus.
    Filtre : service_id (type d'abonnement).
    """

    def get_stats(self, period, request):
        service_id = request.query_params.get('service_id')
        if service_id is not None:
            try:
                service_id = int(service_id)
            except (TypeError, ValueError):
                raise ValueError("service_id doit être un entier")
        return services.subscriptions_stats(period['start'], period['end'], service_id)


class RevenueStatsView(_StatsBaseView):
    """
    Revenus : achats de résumés, abonnements, total, évolution
    et comparaison avec la période précédente (transactions réussies uniquement).
    """

    def get_stats(self, period, request):
        service_id = request.query_params.get('service_id')
        if service_id is not None:
            try:
                service_id = int(service_id)
            except (TypeError, ValueError):
                raise ValueError("service_id doit être un entier")
        return services.revenue_stats(period['start'], period['end'], service_id)


# ══════════════════════════════════════════════════════════════════
# SUIVI FINANCIER DES CHEFS DE PROMOTION (CP)
# ══════════════════════════════════════════════════════════════════

class CPFinancialThrottle(UserRateThrottle):
    """Limite raisonnable : deux écrans, lecture seule, cache 60 s.

    Le cache local du processus est utilisé volontairement : la limitation ne
    doit pas dépendre de Redis pour fonctionner (et ne bloque pas les tests
    lorsqu'il est absent). En multi-worker, la limite est appliquée par worker.
    """
    rate = '60/min'
    cache = caches['fallback']


class _CPFinancialBaseView(APIView):
    permission_classes = [IsAuthenticated, IsCPFinancialUser]
    throttle_classes = [CPFinancialThrottle]

    def get_period(self, request):
        return cp_financial.resolve_cp_period(request.query_params)


class CPFinancialSummaryView(_CPFinancialBaseView):
    """Tableau de bord financier du CP connecté (ses résumés uniquement)."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            data = cp_financial.get_cp_financial_summary(request.user, period)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)
        except Exception as exc:
            logger.exception(
                'Erreur suivi financier CP user=%s: %s', request.user.id, exc
            )
            return Response(
                {'error': 'Impossible de calculer les statistiques financières.'},
                status=500,
            )

        logger.info(
            'Suivi financier CP user=%s période=%s (%s → %s)',
            request.user.id, period['key'], period['start'], period['end'],
        )
        return Response(data)


class CPFinancialSalesView(_CPFinancialBaseView):
    """Historique paginé des ventes individuelles des résumés du CP."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            page = int(request.query_params.get('page', 1))
            page_size = int(request.query_params.get('page_size', 20))
            if page < 1 or page_size < 1:
                raise ValueError('page et page_size doivent être positifs.')
            data = cp_financial.get_cp_financial_sales(
                request.user, period, page=page, page_size=page_size,
            )
        except (TypeError, ValueError) as exc:
            return Response({'error': str(exc)}, status=400)
        except Exception as exc:
            logger.exception(
                'Erreur ventes financières CP user=%s: %s', request.user.id, exc
            )
            return Response(
                {'error': 'Impossible de charger l’historique des ventes.'},
                status=500,
            )

        logger.info(
            'Ventes financières CP user=%s période=%s page=%s',
            request.user.id, period['key'], data['page'],
        )
        return Response(data)


class CPFinancialPdfView(_CPFinancialBaseView):
    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            return commission_pdf.cp_pdf(request.user, period)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)


class _PresidentFinancialBaseView(APIView):
    permission_classes = [IsAuthenticated, IsPresidentUser]
    throttle_classes = [CPFinancialThrottle]

    def get_period(self, request):
        return cp_financial.resolve_cp_period(request.query_params)


class PresidentFinancialSummaryView(_PresidentFinancialBaseView):
    """Tableau de bord du président, limité à ses universités et mandats."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            data = president.get_president_summary(request.user, period)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)
        except Exception as exc:
            logger.exception(
                'Erreur président financier user=%s: %s', request.user.id, exc
            )
            return Response(
                {'error': 'Impossible de calculer les statistiques du président.'},
                status=500,
            )
        return Response(data)


class PresidentFinancialSalesView(_PresidentFinancialBaseView):
    """Historique paginé des ventes attribuées aux mandats du président."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            page = int(request.query_params.get('page', 1))
            page_size = int(request.query_params.get('page_size', 20))
            if page < 1 or page_size < 1:
                raise ValueError('page et page_size doivent être positifs.')
            data = president.get_president_sales(
                request.user, period, page=page, page_size=page_size,
            )
        except (TypeError, ValueError) as exc:
            return Response({'error': str(exc)}, status=400)
        except Exception as exc:
            logger.exception(
                'Erreur ventes président user=%s: %s', request.user.id, exc
            )
            return Response(
                {'error': 'Impossible de charger l’historique du président.'},
                status=500,
            )
        return Response(data)


class PresidentFinancialPdfView(_PresidentFinancialBaseView):
    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            return commission_pdf.president_pdf(request.user, period)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)


# ══════════════════════════════════════════════════════════════════
# DASHBOARD ADMIN (page web)
# ══════════════════════════════════════════════════════════════════

class PresidentDashboardView(LoginRequiredMixin, TemplateView):
    """Espace web autonome du président des CP (session Django)."""

    template_name = 'president_dashboard.html'
    login_url = '/president-login/'

    def get_context_data(self, **kwargs):
        context = super().get_context_data(**kwargs)
        from .models import PresidentMandate
        if not PresidentMandate.objects.filter(
            president=self.request.user
        ).exists():
            raise PermissionDenied("Aucun mandat de président pour ce compte.")
        try:
            period = cp_financial.resolve_cp_period(self.request.GET)
            summary = president.get_president_summary(self.request.user, period)
        except ValueError as exc:
            period = cp_financial.resolve_cp_period({})
            summary = president.get_president_summary(self.request.user, period)
            context['period_error'] = str(exc)
        context['summary'] = summary
        context['period'] = summary['period']
        return context


class AdminCommissionsView(_StatsBaseView):
    """Commissions globales avec filtres université / président / CP."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
            def _int(name):
                value = request.query_params.get(name)
                if value in (None, ''):
                    return None
                return int(value)
            data = admin_commissions.admin_commission_summary(
                period,
                universite_id=_int('universite_id'),
                president_id=_int('president_id'),
                cp_id=_int('cp_id'),
            )
        except (TypeError, ValueError) as exc:
            return Response({'error': str(exc)}, status=400)
        # MÊME ENVELOPPE QUE LES AUTRES ENDPOINTS DU DASHBOARD : le frontend
        # lit `response.data`. Renvoyer le dictionnaire brut faisait échouer
        # l'onglet Commissions sur `data.global` (data undefined).
        return Response({'data': data})


class AdminCommissionFiltersView(APIView):
    permission_classes = [IsAuthenticated, IsAdminStatisticsUser]

    def get(self, request, *args, **kwargs):
        return Response(admin_commissions.admin_commission_filters())


class AdminDashboardView(TemplateView):
    """
    Page « Statistiques » du dashboard administrateur.
    La page elle-même ne contient aucune donnée : tout est chargé via les
    endpoints /api/admin/statistics/* après connexion (username + mot de passe
    d'un compte administrateur — staff/superuser ou groupe ADMIN).
    """
    template_name = 'admin_dashboard.html'


# ══════════════════════════════════════════════════════════════════
# EXPORTS (Excel / CSV) — statistiques agrégées, période + filtres respectés
# ══════════════════════════════════════════════════════════════════

CSV_SECTIONS = ('overview', 'users', 'summaries', 'qcm', 'transactions',
                'purchases', 'subscriptions', 'revenue')


class ExportExcelView(_StatsBaseView):
    """Export Excel (multi-feuilles) des statistiques agrégées de la période."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)
        response = build_excel_response(period, request)
        return response


class ExportCsvView(_StatsBaseView):
    """Export CSV de la section demandée (?section=...), période respectée."""

    def get(self, request, *args, **kwargs):
        try:
            period = self.get_period(request)
        except ValueError as exc:
            return Response({'error': str(exc)}, status=400)
        section = request.query_params.get('section', 'overview')
        if section not in CSV_SECTIONS:
            return Response({'error': f"Section inconnue: {section}"}, status=400)
        response = build_csv_response(period, request, section)
        return response
