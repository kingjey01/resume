"""Conversion FC/USD basée sur un taux administrable."""
from datetime import date
from decimal import Decimal, ROUND_HALF_UP

from django.utils import timezone

from .models import ExchangeRate


class TauxIndisponible(Exception):
    pass


def _taux_pair(from_currency, to_currency, jour):
    """Retourne (facteur appliqué, taux de référence affichable)."""
    if from_currency == to_currency:
        return Decimal('1'), Decimal('1')
    jour = jour or timezone.localdate()
    taux = ExchangeRate.objects.filter(
        from_currency=from_currency, to_currency=to_currency,
        is_active=True, effective_from__lte=jour,
    ).order_by('-effective_from', '-id').first()
    if taux is not None:
        return taux.rate, taux.rate

    inverse = ExchangeRate.objects.filter(
        from_currency=to_currency, to_currency=from_currency,
        is_active=True, effective_from__lte=jour,
    ).order_by('-effective_from', '-id').first()
    if inverse is not None and inverse.rate:
        return (Decimal('1') / inverse.rate), inverse.rate

    raise TauxIndisponible(
        f"Aucun taux {from_currency}->{to_currency} configuré")


def convertir(montant, from_currency, to_currency, jour=None):
    """Retourne (montant converti, taux de référence)."""
    montant = Decimal(str(montant))
    facteur, taux_reference = _taux_pair(
        from_currency, to_currency, jour)
    resultat = montant * facteur
    if to_currency == 'USD':
        resultat = resultat.quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)
    else:
        resultat = resultat.quantize(Decimal('1'), rounding=ROUND_HALF_UP)
    return resultat, taux_reference
