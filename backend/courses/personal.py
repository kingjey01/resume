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


def purger_audio_personnel(session):
    """Supprime l'audio d'une session personnelle après traitement.

    Les cours partagés conservent leur audio (lecture publique). Pour un cours
    personnel, l'audio n'est qu'une matière première temporaire : le fichier
    est effacé et la session garde uniquement ses métadonnées et le résumé.
    Retourne True si un fichier a été supprimé.
    """
    from django.utils import timezone

    course = getattr(session, 'course', None)
    if course is None or getattr(course, 'scope', 'shared') != 'personal':
        return False
    if not session.audio_file:
        session.audio_purged_at = timezone.now()
        session.save(update_fields=['audio_purged_at'])
        return False
    try:
        session.audio_file.delete(save=False)
    except Exception:
        return False
    session.audio_file = None
    session.audio_purged_at = timezone.now()
    session.save(update_fields=['audio_file', 'audio_purged_at'])
    return True
