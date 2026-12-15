"""Programme de parrainage : validation des codes et attribution des bonus."""
from django.db import transaction
from django.utils import timezone

from .models import Abonnement, ReferralBonus, ReferralConfig, Service


def normaliser_code(code):
    return (code or '').strip().upper()


def trouver_parrain(code):
    code = normaliser_code(code)
    if not code:
        return None
    from users.models import UserProfile
    return UserProfile.objects.select_related('user').filter(
        public_id__iexact=code).first()


def peut_etre_parraine(profil_parrain, futur_user=None):
    if profil_parrain is None:
        return False, 'Identifiant de parrainage introuvable.'
    if futur_user is not None and profil_parrain.user_id == futur_user.id:
        return False, 'Vous ne pouvez pas vous parrainer vous-même.'
    return True, None


def attribuer_bonus_parrainage(abonnement):
    """Attribue le bonus au parrain une seule fois par abonnement éligible.

    Idempotent : l'unicité de ReferralBonus.abonnement + verrou de ligne
    protègent contre les webhooks/Celery rejoués.
    """
    if abonnement.status != 'active':
        return None
    config = ReferralConfig.get_solo()
    if not config.enabled:
        return None
    service = abonnement.service
    generations = int(getattr(service, 'referral_bonus_generations', 0) or 0)
    if generations <= 0 or not service.allow_summary_generation:
        return None

    from users.models import UserProfile
    filleul_profil = UserProfile.objects.filter(user_id=abonnement.user_id).first()
    if filleul_profil is None or filleul_profil.referred_by_id is None:
        return None
    parrain_profil = filleul_profil.referred_by
    if parrain_profil is None or parrain_profil.user_id == abonnement.user_id:
        return None

    with transaction.atomic():
        bonus, cree = ReferralBonus.objects.get_or_create(
            abonnement=abonnement,
            defaults={
                'parrain_id': parrain_profil.user_id,
                'filleul_id': abonnement.user_id,
                'generations': generations,
                'note': f'Formule {service.nom}',
            },
        )
        if not cree:
            return bonus
        verrou = UserProfile.objects.select_for_update().get(pk=parrain_profil.pk)
        verrou.summary_bonus_credits = (verrou.summary_bonus_credits or 0) + generations
        verrou.save(update_fields=['summary_bonus_credits'])
        return bonus
