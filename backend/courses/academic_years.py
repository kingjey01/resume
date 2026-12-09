"""Clôture, archivage et purge contrôlée des années académiques."""
import logging
from datetime import timedelta

from django.conf import settings
from django.db import transaction
from django.db.models import Q
from django.utils import timezone

from .cache_catalogue import invalider_catalogue
from .models import AcademicYear, Course, Summary

logger = logging.getLogger(__name__)


def retention_days():
    return int(getattr(settings, 'ACADEMIC_RETENTION_DAYS', 90))


def close_academic_year(year_id, actor=None):
    """Clôture idempotente d'une année pour UNE université.

    Les cours sont archivés, les profils étudiants marqués à actualiser.
    Aucune donnée n'est supprimée ici.
    """
    with transaction.atomic():
        year = AcademicYear.objects.select_for_update().select_related(
            'universite'
        ).get(pk=year_id)
        if year.is_closed:
            return {'already_closed': True, 'year': year, 'courses': 0, 'profiles': 0}

        now = timezone.now()
        year.is_closed = True
        year.closed_at = now
        year.purge_after = now + timedelta(days=retention_days())
        year.closed_by = actor
        year.save(update_fields=[
            'is_closed', 'closed_at', 'purge_after', 'closed_by',
        ])

        courses_count = Course.objects.filter(
            academic_year=year,
        ).update(is_archived=True)

        # Les profils rattachés à cette année sont marqués. Les profils legacy
        # sans année mais appartenant à l'université sont également couverts.
        from users.models import UserProfile
        profiles = UserProfile.objects.filter(
            groupe='ETUDIANT',
        ).filter(
            Q(academic_year=year) |
            Q(academic_year__isnull=True,
                     universite=year.universite)
        )
        profiles_count = profiles.update(
            profile_update_required=True,
            academic_year=year,
        )

    invalider_catalogue()
    logger.info(
        'Année %s (%s) clôturée par %s : %s cours archivés, %s profils à actualiser',
        year.label, year.universite.nom,
        getattr(actor, 'username', 'système'), courses_count, profiles_count,
    )
    return {
        'already_closed': False,
        'year': year,
        'courses': courses_count,
        'profiles': profiles_count,
    }


def purge_preview(year):
    courses = Course.objects.filter(academic_year=year, is_archived=True)
    protected = courses.filter(summaries__purchases__isnull=False).distinct()
    eligible = courses.exclude(pk__in=protected.values('pk'))
    return {
        'courses_total': courses.count(),
        'courses_eligible': eligible.count(),
        'courses_protected': protected.count(),
        'summaries_total': Summary.objects.filter(course__in=courses).count(),
        'summaries_eligible': Summary.objects.filter(course__in=eligible).count(),
        'purchases_protected': Summary.objects.filter(
            course__in=protected
        ).values('purchases').count(),
        'purge_after': year.purge_after,
        'purge_blocked': year.purge_blocked,
    }


def purge_academic_year(year_id, force=False):
    """Purge pédagogique contrôlée.

    Les cours ayant au moins un achat sont PROTÉGÉS : aucune suppression en
    cascade ne doit effacer une trace financière. Les autres cours archivés
    sont supprimés avec leurs données pédagogiques.
    """
    with transaction.atomic():
        year = AcademicYear.objects.select_for_update().get(pk=year_id)
        if not year.is_closed:
            raise ValueError("Impossible de purger une année non clôturée.")
        if year.purge_blocked:
            raise ValueError("La purge de cette année est bloquée.")
        if year.purge_after and year.purge_after > timezone.now() and not force:
            raise ValueError("Le délai de conservation n'est pas expiré.")
        if year.purged_at:
            return {'already_purged': True, 'deleted_courses': 0}

        preview = purge_preview(year)
        protected_ids = Course.objects.filter(
            academic_year=year,
            summaries__purchases__isnull=False,
        ).values_list('id', flat=True)
        eligible = Course.objects.filter(
            academic_year=year,
        ).exclude(id__in=protected_ids)
        deleted = eligible.count()
        eligible.delete()

        if preview['courses_protected'] == 0:
            year.purged_at = timezone.now()
            year.save(update_fields=['purged_at'])

    invalider_catalogue()
    logger.info(
        'Purge année %s : %s cours pédagogiques supprimés, %s protégés',
        year.label, deleted, preview['courses_protected'],
    )
    return {
        'already_purged': False,
        'deleted_courses': deleted,
        'protected_courses': preview['courses_protected'],
        'preview': preview,
    }
