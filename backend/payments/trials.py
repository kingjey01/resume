"""Attribution et lecture de la période d'essai gratuite."""
from datetime import timedelta

from django.utils import timezone

from .models import TrialConfig, UserTrial


def configuration_essai():
    config = TrialConfig.objects.first()
    if config is None:
        config = TrialConfig.objects.create()
    return config


def essai_actif(user, now=None):
    now = now or timezone.now()
    essai = UserTrial.objects.filter(user=user).first()
    return essai is not None and essai.status == 'active' and essai.end_at > now


def attribuer_essai(user, now=None):
    """Crée l'essai une seule fois pour un utilisateur."""
    config = configuration_essai()
    if not config.enabled:
        return None
    now = now or timezone.now()
    essai, cree = UserTrial.objects.get_or_create(
        user=user,
        defaults={
            'start_at': now,
            'end_at': now + timedelta(days=config.duration_days),
            'duration_days': config.duration_days,
            'daily_limit': config.daily_limit,
            'total_limit': config.total_limit,
            'status': 'active',
            'day_date': now.date(),
        },
    )
    if cree:
        try:
            from notifications.models import AppNotification, UserNotification
            notif = AppNotification.objects.create(
                title='Bienvenue sur Muhtasari+',
                body=(
                    f"Vous bénéficiez d'une période d'essai gratuite de "
                    f"{config.duration_days} jours : jusqu'à "
                    f"{config.daily_limit} résumés par jour, "
                    f"{config.total_limit} au total. À son expiration, "
                    "souscrivez un abonnement pour continuer."
                ),
                notification_type='system',
            )
            UserNotification.objects.get_or_create(
                user=user, notification=notif)
        except Exception:
            pass
    return essai


def essai_snapshot(user, now=None):
    now = now or timezone.now()
    essai = UserTrial.objects.filter(user=user).first()
    config = configuration_essai()
    if essai is None:
        return {
            'active': False, 'exists': False, 'enabled': config.enabled,
            'duration_days': config.duration_days,
            'daily_limit': config.daily_limit,
            'total_limit': config.total_limit,
            'total_used': 0, 'day_used': 0,
            'remaining_today': 0, 'remaining_total': 0,
            'end_at': None, 'status': 'none',
        }
    actif = essai.status == 'active' and essai.end_at > now
    jour = essai.day_date == now.date()
    day_used = essai.day_used if jour else 0
    remaining_total = max(0, essai.total_limit - essai.total_used)
    remaining_today = min(
        max(0, essai.daily_limit - day_used), remaining_total)
    return {
        'active': actif,
        'exists': True,
        'enabled': config.enabled,
        'status': 'active' if actif else 'expired',
        'duration_days': essai.duration_days,
        'daily_limit': essai.daily_limit,
        'total_limit': essai.total_limit,
        'total_used': essai.total_used,
        'day_used': day_used,
        'remaining_today': remaining_today,
        'remaining_total': remaining_total,
        'start_at': essai.start_at.isoformat(),
        'end_at': essai.end_at.isoformat(),
    }
