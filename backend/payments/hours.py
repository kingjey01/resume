"""Portefeuille de crédits d'heures : forfaits, réservation, bonus, cache."""
import math
import logging
from django.core.cache import cache
from django.db import transaction
from django.utils import timezone

from .models import (
    HourPack, HourWallet, HourCreditTransaction, ReferralConfig,
    ReferralPurchaseBonus, Purchase,
)

logger = logging.getLogger(__name__)

CACHE_PACKS_KEY = 'hour_packs_actifs_v1'
CACHE_REFERRAL_KEY = 'referral_config_v1'
CACHE_TTL = 300


def invalider_cache_forfaits():
    try:
        cache.delete(CACHE_PACKS_KEY)
    except Exception:
        pass


def invalider_cache_parrainage():
    try:
        cache.delete(CACHE_REFERRAL_KEY)
    except Exception:
        pass


def forfaits_actifs():
    try:
        data = cache.get(CACHE_PACKS_KEY)
    except Exception:
        data = None
    if data is None:
        data = list(
            HourPack.objects.filter(is_active=True)
            .order_by('display_order', 'minutes', 'id')
            .values('id', 'nom', 'description', 'minutes', 'price',
                    'currency', 'is_promo', 'display_order')
        )
        try:
            cache.set(CACHE_PACKS_KEY, data, CACHE_TTL)
        except Exception:
            pass
    return data


def config_parrainage():
    try:
        data = cache.get(CACHE_REFERRAL_KEY)
    except Exception:
        data = None
    if data is None:
        c = ReferralConfig.get_solo()
        data = {
            'enabled': c.enabled,
            'signup_bonus_minutes': c.signup_bonus_minutes,
            'referral_bonus_minutes': c.referral_bonus_minutes,
            'referral_min_eligible_minutes': c.referral_min_eligible_minutes,
            'referral_bonus_cost_fc': c.referral_bonus_cost_fc,
        }
        try:
            cache.set(CACHE_REFERRAL_KEY, data, CACHE_TTL)
        except Exception:
            pass
    return data


def get_wallet(user, lock=False):
    qs = HourWallet.objects
    if lock:
        qs = qs.select_for_update()
    wallet, _ = qs.get_or_create(user=user)
    if lock and not wallet._state.adding:
        # Relecture sous verrou.
        wallet = qs.get(pk=wallet.pk)
    return wallet


def _ledger(user, operation, seconds, before, after, **kwargs):
    return HourCreditTransaction.objects.create(
        user=user, operation=operation, seconds=seconds,
        balance_before=before, balance_after=after, **kwargs)


def attribuer_bonus_inscription(user):
    """Crédit d'essai unique (30 min par défaut) à la création du compte."""
    config = config_parrainage()
    if not config['enabled'] or config['signup_bonus_minutes'] <= 0:
        return False
    seconds = config['signup_bonus_minutes'] * 60
    with transaction.atomic():
        existant = HourCreditTransaction.objects.filter(
            user=user, operation__in=('trial_signup', 'referral_signup')).exists()
        if existant:
            return False
        wallet = get_wallet(user, lock=True)
        before = wallet.available_seconds
        wallet.trial_seconds += seconds
        wallet.save(update_fields=['trial_seconds', 'updated_at'])
        referred = None
        try:
            referred = user.profile.referred_by_id
        except Exception:
            pass
        _ledger(
            user, 'referral_signup' if referred else 'trial_signup', seconds,
            before, wallet.available_seconds, source='signup',
            reference=f'trial-{user.id}',
            metadata={'referred_by': referred},
        )
        return True


def reserver_heures(user, session, seconds=None):
    """Réserve les secondes de la durée réelle, atomiquement et une seule fois."""
    if seconds is None:
        seconds = int(round(session.audio_duration or 0))
    if seconds <= 0:
        seconds = 60
    with transaction.atomic():
        existante = HourCreditTransaction.objects.select_for_update().filter(
            user=user, session=session, operation='reservation',
            status__in=('reserved', 'completed'),
        ).first()
        if existante is not None:
            return True, {'raison': None}
        wallet = get_wallet(user, lock=True)
        if wallet.available_seconds < seconds:
            return False, {
                'raison': 'credits_insuffisants',
                'message': (
                    "Crédits d'heures insuffisants pour cet enregistrement : "
                    f"{math.ceil(seconds / 60)} min nécessaires, "
                    f"{wallet.available_seconds // 60} min disponibles."
                ),
                'disponible_secondes': wallet.available_seconds,
                'requis_secondes': seconds,
            }
        before = wallet.available_seconds
        reste = seconds
        pris = {'trial': 0, 'bonus': 0, 'purchased': 0}
        for champ, bucket in (('trial_seconds', 'trial'),
                              ('bonus_seconds', 'bonus'),
                              ('purchased_seconds', 'purchased')):
            if reste <= 0:
                break
            dispo = getattr(wallet, champ)
            n = min(dispo, reste)
            setattr(wallet, champ, dispo - n)
            pris[bucket] = n
            reste -= n
        wallet.save(update_fields=[
            'trial_seconds', 'bonus_seconds', 'purchased_seconds', 'updated_at'])
        _ledger(
            user, 'reservation', -seconds, before, wallet.available_seconds,
            status='reserved', source='session', reference=f'session-{session.id}',
            session=session, metadata={'breakdown': pris, 'seconds': seconds},
        )
        return True, {'raison': None}


def consommer_reservation(session, user=None):
    with transaction.atomic():
        resa = HourCreditTransaction.objects.select_for_update().filter(
            session=session, operation='reservation', status='reserved',
        ).first()
        if resa is None:
            return False
        wallet = get_wallet(resa.user, lock=True)
        before = wallet.available_seconds
        resa.status = 'completed'
        resa.save(update_fields=['status'])
        _ledger(
            resa.user, 'consumption', 0, before, wallet.available_seconds,
            source='session', reference=f'session-{session.id}', session=session,
            metadata={'reservation_id': resa.id, 'seconds': abs(resa.seconds)},
        )
        return True


def liberer_reservation(session, operation='refund', raison=''):
    """Rend au bon bucket les crédits réservés (échec/annulation idempotent)."""
    with transaction.atomic():
        resa = HourCreditTransaction.objects.select_for_update().filter(
            session=session, operation='reservation', status='reserved',
        ).first()
        if resa is None:
            return False
        wallet = get_wallet(resa.user, lock=True)
        before = wallet.available_seconds
        pris = (resa.metadata or {}).get('breakdown', {})
        for bucket, champ in (('trial', 'trial_seconds'),
                              ('bonus', 'bonus_seconds'),
                              ('purchased', 'purchased_seconds')):
            n = int(pris.get(bucket, 0) or 0)
            if n:
                setattr(wallet, champ, getattr(wallet, champ) + n)
        wallet.save(update_fields=[
            'trial_seconds', 'bonus_seconds', 'purchased_seconds', 'updated_at'])
        resa.status = 'refunded' if operation == 'refund' else 'released'
        resa.metadata = {**(resa.metadata or {}), 'raison': raison}
        resa.save(update_fields=['status', 'metadata'])
        _ledger(
            resa.user, operation, abs(resa.seconds), before,
            wallet.available_seconds, source='session',
            reference=f'session-{session.id}', session=session,
            metadata={'reservation_id': resa.id, 'raison': raison},
        )
        return True


def _crediter_bonus_parrain(filleul, purchase):
    config = config_parrainage()
    if not config['enabled'] or config['referral_bonus_minutes'] <= 0:
        return None
    if (purchase.hour_pack_seconds or 0) < config['referral_min_eligible_minutes'] * 60:
        return None
    try:
        parrain_profil = filleul.profile.referred_by
        parrain = parrain_profil.user if parrain_profil else None
    except Exception:
        parrain = None
    if parrain is None or parrain.id == filleul.id:
        return None
    if ReferralPurchaseBonus.objects.filter(filleul=filleul).exists():
        return None
    seconds = config['referral_bonus_minutes'] * 60
    bonus = ReferralPurchaseBonus.objects.create(
        parrain=parrain, filleul=filleul, purchase=purchase, seconds=seconds)
    wallet = get_wallet(parrain, lock=True)
    before = wallet.available_seconds
    wallet.bonus_seconds += seconds
    wallet.save(update_fields=['bonus_seconds', 'updated_at'])
    _ledger(
        parrain, 'referral_bonus', seconds, before, wallet.available_seconds,
        source='referral', reference=f'filleul-{filleul.id}',
        purchase=purchase, hour_pack=purchase.hour_pack,
        metadata={'filleul_id': filleul.id, 'bonus_id': bonus.id},
    )
    return bonus


def crediter_forfait_purchase(purchase):
    """Crédite le forfait une seule fois à la confirmation du paiement."""
    logger.info('FLEXPAY_CREDIT_START purchase=%s user=%s pack=%s status=%s',
                purchase.id, purchase.user_id, purchase.hour_pack_name, purchase.status)
    with transaction.atomic():
        # Pas de select_related sur hour_pack (FK nullable) avec FOR UPDATE :
        # PostgreSQL refuse FOR UPDATE sur le côté nullable d'un OUTER JOIN.
        p = Purchase.objects.select_for_update().get(pk=purchase.pk)
        if p.hour_pack_id is None or p.status != 'completed':
            logger.warning('FLEXPAY_CREDIT_SKIPPED purchase=%s raison=non_eligible pack=%s status=%s',
                           p.id, p.hour_pack_id, p.status)
            return False
        if HourCreditTransaction.objects.filter(
                purchase=p, operation='purchase').exists():
            logger.info('FLEXPAY_CREDIT_ALREADY_DONE purchase=%s user=%s', p.id, p.user_id)
            return True
        seconds = int(p.hour_pack_seconds or (p.hour_pack.seconds if p.hour_pack else 0))
        if seconds <= 0:
            return False
        wallet = get_wallet(p.user, lock=True)
        before = wallet.available_seconds
        wallet.purchased_seconds += seconds
        wallet.save(update_fields=['purchased_seconds', 'updated_at'])
        _ledger(
            p.user, 'purchase', seconds, before, wallet.available_seconds,
            source=p.source, reference=p.transaction_id or f'purchase-{p.id}',
            purchase=p, hour_pack=p.hour_pack,
            metadata={'pack_name': p.hour_pack_name,
                      'minutes': p.hour_pack_minutes,
                      'amount': str(p.amount),
                      'currency': p.payment_currency},
        )
        logger.info('FLEXPAY_CREDIT_SUCCESS purchase=%s user=%s seconds=%s solde_apres=%s',
                    p.id, p.user_id, seconds, wallet.available_seconds)
        _crediter_bonus_parrain(p.user, p)
        return True


def ajuster_admin(user, seconds, motif, admin=None):
    with transaction.atomic():
        wallet = get_wallet(user, lock=True)
        before = wallet.available_seconds
        nouveau = before + seconds
        if nouveau < 0:
            raise ValueError('Solde insuffisant pour cet ajustement.')
        if seconds > 0:
            wallet.bonus_seconds += seconds
        else:
            reste = -seconds
            for champ in ('bonus_seconds', 'purchased_seconds', 'trial_seconds'):
                n = min(getattr(wallet, champ), reste)
                setattr(wallet, champ, getattr(wallet, champ) - n)
                reste -= n
        wallet.save(update_fields=['trial_seconds', 'bonus_seconds',
                                   'purchased_seconds', 'updated_at'])
        _ledger(user, 'adjustment', seconds, before, wallet.available_seconds,
                source='admin', reference=f'admin-{admin.id if admin else 0}',
                metadata={'motif': motif})
        return wallet
