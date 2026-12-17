"""Quotas de génération de résumés : période d'essai + abonnement."""
from django.db import transaction
from django.utils import timezone

from payments.models import Abonnement, UserTrial
from payments.trials import configuration_essai, essai_snapshot

from .models import SummaryGenerationUsage
from .qcm_quota import _debut_periode

PERIODE_JOURS = 30


def _wallet_snapshot(user):
    from payments.models import HourWallet
    w = HourWallet.objects.filter(user=user).first()
    if w is None:
        return {'solde_secondes': 0, 'solde_minutes': 0.0,
                'essai_secondes': 0, 'bonus_secondes': 0,
                'achete_secondes': 0, 'existe': False}
    return {
        'existe': True,
        'solde_secondes': w.available_seconds,
        'solde_minutes': round(w.available_seconds / 60.0, 2),
        'essai_secondes': w.trial_seconds,
        'bonus_secondes': w.bonus_seconds,
        'achete_secondes': w.purchased_seconds,
    }


def _bonus_credits(user):
    try:
        return int(user.profile.summary_bonus_credits or 0)
    except Exception:
        return 0


def get_active_summary_subscription(user, now=None):
    now = now or timezone.now()
    return Abonnement.objects.filter(
        user=user, status='active', date_debut__lte=now,
        date_fin__gte=now, allow_summary_generation=True,
    ).select_related('service').order_by('-date_fin').first()


def _plafond_journalier(sub):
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
    essai = essai_snapshot(user, now)
    sub = get_active_summary_subscription(user, now)

    if sub is None:
        bonus = _bonus_credits(user)
        solde_heures = _wallet_snapshot(user)['solde_secondes']
        peut = ((essai['active'] and essai['remaining_today'] > 0)
                or bonus > 0 or solde_heures > 0)
        raison = None
        message = None
        if not peut:
            if essai['active'] and essai['remaining_total'] <= 0:
                raison = 'trial_total_limit'
                message = (
                    f"Vous avez atteint la limite totale de "
                    f"{essai['total_limit']} résumés de votre période d'essai. "
                    "Souscrivez un abonnement pour continuer."
                )
            elif essai['active'] and essai['remaining_today'] <= 0:
                raison = 'trial_daily_limit'
                message = (
                    f"Vous avez atteint votre limite de "
                    f"{essai['daily_limit']} résumés pour aujourd'hui. Vous "
                    "pourrez générer de nouveaux résumés demain ou souscrire "
                    "un abonnement."
                )
            else:
                raison = 'subscription_required'
                message = (
                    "Votre période d'essai gratuite est terminée. Pour "
                    "continuer à envoyer vos cours et générer vos résumés, "
                    "souscrivez un abonnement."
                )
        return {
            'trial': essai,
            'trial_active': essai['active'],
            'trial_remaining_today': essai['remaining_today'],
            'trial_remaining_total': essai['remaining_total'],
            'bonus_remaining': bonus,
            'credits_heures': _wallet_snapshot(user),
            'free_quota': 0,
            'free_used': 0,
            'free_remaining': 0,
            'subscription_quota': 0,
            'subscription_used': 0,
            'subscription_remaining': None,
            'plafond_journalier': 0,
            'jour_consomme': 0,
            'date_fin': None,
            'peut_generer': peut,
            'raison_blocage': raison,
            'message_blocage': message,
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

    bonus = _bonus_credits(user)
    peut_essai = essai['active'] and essai['remaining_today'] > 0
    peut_abo = actif and raison is None and (quota == 0 or conso < quota)
    peut = (peut_essai or peut_abo or bonus > 0
            or _wallet_snapshot(user)['solde_secondes'] > 0)
    return {
        'trial': essai,
        'trial_active': essai['active'],
        'trial_remaining_today': essai['remaining_today'],
        'trial_remaining_total': essai['remaining_total'],
        'bonus_remaining': bonus,
        'credits_heures': _wallet_snapshot(user),
        'free_quota': 0,
        'free_used': 0,
        'free_remaining': 0,
        'subscription_quota': quota,
        'subscription_used': conso,
        'subscription_remaining': restant,
        'plafond_journalier': plafond,
        'jour_consomme': conso_jour,
        'date_debut': sub.date_debut.isoformat(),
        'date_fin': sub.date_fin.isoformat(),
        'peut_generer': peut,
        'raison_blocage': None if peut else raison,
        'message_blocage': None if peut else message,
    }


def reserver_generation(user, session, now=None):
    """Réserve une génération : essai d'abord, puis abonnement."""
    now = now or timezone.now()
    existante = SummaryGenerationUsage.objects.filter(
        user=user, session=session,
        status__in=('reserved', 'completed'),
    ).first()
    if existante is not None:
        return True, quota_snapshot(user, now), existante.id

    with transaction.atomic():
        from payments.models import HourWallet
        wallet_existe = HourWallet.objects.filter(user=user).exists()
        wallet_solde = _wallet_snapshot(user)['solde_secondes']
        essai = UserTrial.objects.select_for_update().filter(user=user).first()
        config = configuration_essai()
        # Les comptes disposant d'un portefeuille d'heures utilisent le
        # nouveau modèle (essai 30 min inclus) ; les anciennes périodes
        # d'essai restent honorées pour les comptes sans portefeuille.
        if essai is not None and config.enabled and not wallet_existe:
            if essai.status == 'active' and essai.end_at <= now:
                essai.status = 'expired'
                essai.save(update_fields=['status'])
            if essai.status == 'active' and essai.end_at > now:
                if essai.day_date != now.date():
                    essai.day_date = now.date()
                    essai.day_used = 0
                if (essai.total_used < essai.total_limit and
                        essai.day_used < essai.daily_limit):
                    essai.total_used += 1
                    essai.day_used += 1
                    essai.save(update_fields=[
                        'day_date', 'day_used', 'total_used'])
                    usage = SummaryGenerationUsage.objects.create(
                        user=user, session=session, trial=essai,
                        source='trial', status='reserved', period_start=now,
                    )
                    return True, quota_snapshot(user, now), usage.id
                essai.save(update_fields=['day_date', 'day_used'])

        sub = get_active_summary_subscription(user, now)
        consomme_abo = False
        if sub is not None:
            verrou = Abonnement.objects.select_for_update().get(pk=sub.pk)
            champs, periode, conso, conso_jour = _normaliser(verrou, now)
            quota = verrou.quota_resumes_mensuel or 0
            plafond = _plafond_journalier(verrou)
            quota_ok = not (quota > 0 and conso >= quota)
            jour_ok = not (plafond > 0 and conso_jour >= plafond)
            if quota_ok and jour_ok:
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
                    source='subscription', status='reserved',
                    period_start=periode,
                )
                consomme_abo = True
            elif champs:
                verrou.save(update_fields=list(set(champs)))

        if consomme_abo:
            pass
        else:
            # Nouveau portefeuille de crédits d'heures : déduction unique de
            # la durée réelle de la session (transcription + résumé).
            if wallet_existe:
                from payments.hours import reserver_heures
                ok, info = reserver_heures(user, session)
                if not ok:
                    snap = quota_snapshot(user, now)
                    snap['peut_generer'] = False
                    snap['raison_blocage'] = 'credits_insuffisants'
                    snap['message_blocage'] = info.get('message')
                    return False, snap, None
                usage = SummaryGenerationUsage.objects.create(
                    user=user, session=session, source='hours',
                    status='reserved', period_start=now,
                )
            else:
                # Bonus historique de parrainage (générations), conservé pour
                # compatibilité des comptes sans portefeuille.
                from users.models import UserProfile
                profil = UserProfile.objects.select_for_update().filter(
                    user=user).first()
                if profil is None or (profil.summary_bonus_credits or 0) <= 0:
                    snap = quota_snapshot(user, now)
                    if (not snap.get('peut_generer') and
                            snap.get('raison_blocage') in (
                                None, 'subscription_required')):
                        snap['raison_blocage'] = 'credits_insuffisants'
                        snap['message_blocage'] = (
                            "Crédits d'heures insuffisants : achetez un forfait "
                            "d'heures dans Résumé → Forfaits d'heures pour "
                            "lancer cet enregistrement.")
                    return False, snap, None
                profil.summary_bonus_credits -= 1
                profil.save(update_fields=['summary_bonus_credits'])
                usage = SummaryGenerationUsage.objects.create(
                    user=user, session=session,
                    source='referral_bonus', status='reserved', period_start=now,
                )
    return True, quota_snapshot(user, now), usage.id


def finaliser_generation(usage_id, summary=None):
    if not usage_id:
        return
    usage = SummaryGenerationUsage.objects.filter(
        id=usage_id, status='reserved').select_related('session').first()
    if usage is None:
        return
    SummaryGenerationUsage.objects.filter(id=usage_id, status='reserved').update(
        status='completed', completed_at=timezone.now(), summary=summary,
    )
    if usage.source == 'hours' and usage.session_id:
        from payments.hours import consommer_reservation
        consommer_reservation(usage.session, usage.user)


def rembourser_generation(usage_id, raison=''):
    if not usage_id:
        return
    with transaction.atomic():
        usage = SummaryGenerationUsage.objects.select_for_update().filter(
            id=usage_id, status='reserved').first()
        if usage is None:
            return
        if usage.source == 'trial' and usage.trial_id:
            essai = UserTrial.objects.select_for_update().filter(
                pk=usage.trial_id).first()
            if essai is not None:
                champs = []
                if essai.total_used > 0:
                    essai.total_used -= 1
                    champs.append('total_used')
                if (essai.day_date == usage.consumed_at.date() and
                        essai.day_used > 0):
                    essai.day_used -= 1
                    champs.append('day_used')
                if champs:
                    essai.save(update_fields=champs)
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
        if usage.source == 'hours' and usage.session_id:
            from payments.hours import liberer_reservation
            liberer_reservation(usage.session, operation='refund', raison=raison)
        if usage.source == 'referral_bonus':
            from users.models import UserProfile
            profil = UserProfile.objects.select_for_update().filter(
                user_id=usage.user_id).first()
            if profil is not None:
                profil.summary_bonus_credits = (
                    profil.summary_bonus_credits or 0) + 1
                profil.save(update_fields=['summary_bonus_credits'])
        usage.status = 'refunded'
        usage.failure_reason = (raison or '')[:255]
        usage.save(update_fields=['status', 'failure_reason'])
