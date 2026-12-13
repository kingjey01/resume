"""Quotas de génération de résumés (gratuit + abonnement)."""
from datetime import timedelta

from django.db import transaction
from django.utils import timezone

from payments.models import Abonnement

from .models import SummaryGenerationUsage, SummaryQuotaConfig
from .qcm_quota import _debut_periode

PERIODE_JOURS = 30


def get_active_summary_subscription(user, now=None):
    now = now or timezone.now()
    return Abonnement.objects.filter(
        user=user, status='active', date_debut__lte=now,
        date_fin__gte=now, allow_summary_generation=True,
    ).select_related('service').order_by('-date_fin').first()


def free_quota():
    config = SummaryQuotaConfig.objects.filter(is_active=True).first()
    return config.free_summary_quota if config else 3


def free_used(user):
    return SummaryGenerationUsage.objects.filter(
        user=user, source='free',
        status__in=('reserved', 'completed'),
    ).count()


def _plafond_journalier(sub):
    # Le plafond journalier des résumés est uniquement celui configuré : pas
    # de dérivation automatique, sinon une petite formule (5/mois) serait
    # limitée à 1 génération par jour.
    return sub.plafond_resumes_journalier or 0


def _normaliser(sub, now):
    champs = []
    periode = sub.quota_resumes_periode_debut or _debut_periode(
        sub.date_debut, now)
    conso = sub.quota_resumes_consomme
    attendue = _debut_periode(sub.date_debut, now)
    if periode < attendue:
        periode = attendue
        conso = 0
        sub.quota_resumes_periode_debut = periode
        sub.quota_resumes_consomme = 0
        champs.extend(['quota_resumes_periode_debut', 'quota_resumes_consomme'])
    elif sub.quota_resumes_periode_debut is None:
        sub.quota_resumes_periode_debut = periode
        champs.append('quota_resumes_periode_debut')

    if sub.quota_resumes_jour != now.date():
        conso_jour = 0
        sub.quota_resumes_jour = now.date()
        sub.quota_resumes_jour_consomme = 0
        champs.extend(['quota_resumes_jour', 'quota_resumes_jour_consomme'])
    else:
        conso_jour = sub.quota_resumes_jour_consomme
    return champs, periode, conso, conso_jour


def quota_snapshot(user, now=None):
    now = now or timezone.now()
    sub = get_active_summary_subscription(user, now)
    gratuit_total = free_quota()
    gratuit_utilise = free_used(user)

    if sub is None:
        return {
            'free_quota': gratuit_total,
            'free_used': gratuit_utilise,
            'free_remaining': max(0, gratuit_total - gratuit_utilise),
            'subscription_quota': 0,
            'subscription_used': 0,
            'subscription_remaining': None,
            'plafond_journalier': 0,
            'jour_consomme': 0,
            'date_fin': None,
            'peut_generer': gratuit_utilise < gratuit_total,
            'raison_blocage': (
                None if gratuit_utilise < gratuit_total
                else 'subscription_required'),
            'message_blocage': (
                None if gratuit_utilise < gratuit_total
                else 'Quota gratuit épuisé. Souscrivez un abonnement.'),
        }

    _, _, conso, conso_jour = _normaliser(sub, now)
    quota = sub.quota_resumes_mensuel or 0
    plafond = _plafond_journalier(sub)
    restant = None if quota == 0 else max(0, quota - conso)
    actif = sub.status == 'active' and sub.date_debut <= now <= sub.date_fin
    raison = None
    message = None
    if not actif:
        raison, message = 'subscription_required', 'Abonnement inactif.'
    elif quota > 0 and conso >= quota:
        raison, message = 'quota_exhausted', 'Quota de résumés épuisé.'
    elif plafond > 0 and conso_jour >= plafond:
        raison, message = 'daily_quota_exhausted', 'Plafond journalier atteint.'

    peut = gratuit_utilise < gratuit_total or (
        actif and raison is None and (quota == 0 or conso < quota))
    return {
        'free_quota': gratuit_total,
        'free_used': gratuit_utilise,
        'free_remaining': max(0, gratuit_total - gratuit_utilise),
        'subscription_quota': quota,
        'subscription_used': conso,
        'subscription_remaining': restant,
        'plafond_journalier': plafond,
        'jour_consomme': conso_jour,
        'date_debut': sub.date_debut.isoformat(),
        'date_fin': sub.date_fin.isoformat(),
        'peut_generer': peut,
        'raison_blocage': raison if not peut else None,
        'message_blocage': message if not peut else None,
    }


def reserver_generation(user, session, now=None):
    """Réserve une génération. Retourne (ok, snapshot, usage_id)."""
    now = now or timezone.now()
    existante = SummaryGenerationUsage.objects.filter(
        user=user, session=session,
        status__in=('reserved', 'completed'),
    ).first()
    if existante is not None:
        return True, quota_snapshot(user, now), existante.id

    with transaction.atomic():
        gratuit = free_quota()
        if free_used(user) < gratuit:
            usage = SummaryGenerationUsage.objects.create(
                user=user, session=session, source='free',
                status='reserved', period_start=now,
            )
            return True, quota_snapshot(user, now), usage.id

        sub = get_active_summary_subscription(user, now)
        if sub is None:
            return False, quota_snapshot(user, now), None

        verrou = Abonnement.objects.select_for_update().get(pk=sub.pk)
        champs, periode, conso, conso_jour = _normaliser(verrou, now)
        quota = verrou.quota_resumes_mensuel or 0
        plafond = _plafond_journalier(verrou)
        if quota > 0 and conso >= quota:
            if champs:
                verrou.save(update_fields=list(set(champs)))
            return False, quota_snapshot(user, now), None
        if plafond > 0 and conso_jour >= plafond:
            if champs:
                verrou.save(update_fields=list(set(champs)))
            return False, quota_snapshot(user, now), None

        verrou.quota_resumes_consomme = conso + 1
        verrou.quota_resumes_jour_consomme = conso_jour + 1
        verrou.quota_resumes_periode_debut = periode
        verrou.quota_resumes_jour = now.date()
        verrou.save(update_fields=[
            'quota_resumes_consomme', 'quota_resumes_jour_consomme',
            'quota_resumes_periode_debut', 'quota_resumes_jour',
        ])
        usage = SummaryGenerationUsage.objects.create(
            user=user, session=session, abonnement=verrou,
            source='subscription', status='reserved', period_start=periode,
        )
    return True, quota_snapshot(user, now), usage.id


def finaliser_generation(usage_id, summary=None):
    if not usage_id:
        return
    SummaryGenerationUsage.objects.filter(
        id=usage_id, status='reserved',
    ).update(
        status='completed', completed_at=timezone.now(), summary=summary,
    )


def rembourser_generation(usage_id, raison=''):
    if not usage_id:
        return
    with transaction.atomic():
        usage = SummaryGenerationUsage.objects.select_for_update().filter(
            id=usage_id, status='reserved').first()
        if usage is None:
            return
        if usage.source == 'subscription' and usage.abonnement_id:
            sub = Abonnement.objects.select_for_update().filter(
                pk=usage.abonnement_id).first()
            if sub is not None:
                champs = []
                if (sub.quota_resumes_periode_debut == usage.period_start and
                        sub.quota_resumes_consomme > 0):
                    sub.quota_resumes_consomme -= 1
                    champs.append('quota_resumes_consomme')
                if (sub.quota_resumes_jour == usage.consumed_at.date() and
                        sub.quota_resumes_jour_consomme > 0):
                    sub.quota_resumes_jour_consomme -= 1
                    champs.append('quota_resumes_jour_consomme')
                if champs:
                    sub.save(update_fields=champs)
        usage.status = 'refunded'
        usage.failure_reason = (raison or '')[:255]
        usage.save(update_fields=['status', 'failure_reason'])
