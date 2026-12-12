"""Règles de l'espace personnel : normalisation et détection de doublons."""
import re
import unicodedata

from .models import Course


def normaliser_nom(nom):
    """Normalise un nom de cours pour comparer les saisies.

    Ignore la casse, les accents, les espaces multiples et les espaces de bord.
    «  Droit   Civil », « droit civil » et « DROIT CIVIL » sont équivalents.
    """
    texte = (nom or '').strip()
    texte = unicodedata.normalize('NFKD', texte)
    texte = ''.join(c for c in texte if not unicodedata.combining(c))
    texte = texte.lower()
    texte = re.sub(r'\s+', ' ', texte)
    return texte


def doublon_personnel(owner, nom, exclude_id=None):
    """Retourne un cours personnel équivalent du même propriétaire, ou None."""
    cible = normaliser_nom(nom)
    if not cible or owner is None:
        return None
    queryset = Course.objects.filter(scope='personal', owner=owner)
    if exclude_id:
        queryset = queryset.exclude(pk=exclude_id)
    for cours in queryset.only('id', 'nom'):
        if normaliser_nom(cours.nom) == cible:
            return cours
    return None
