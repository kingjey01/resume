"""Tests clôture/archivage/purge des années académiques."""
from datetime import date, timedelta
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase
from django.utils import timezone

from courses.academic_years import (
    close_academic_year, purge_academic_year, purge_preview,
)
from courses.models import (
    AcademicYear, Course, Summary, Universite,
)
from payments.models import Purchase
from users.models import UserProfile


class AcademicYearLifecycleTests(TestCase):
    def setUp(self):
        self.u1 = Universite.objects.create(nom='U1')
        self.u2 = Universite.objects.create(nom='U2')
        self.y1 = AcademicYear.objects.create(
            universite=self.u1, label='2025-2026',
            start_date=date(2025, 9, 1), end_date=date(2026, 7, 31),
        )
        self.y2 = AcademicYear.objects.create(
            universite=self.u2, label='2025-2026',
            start_date=date(2025, 9, 1), end_date=date(2026, 7, 31),
        )
        self.course1 = Course.objects.create(
            nom='C1', filiere='Info', university='U1', academic_year=self.y1,
        )
        self.course2 = Course.objects.create(
            nom='C2', filiere='Info', university='U2', academic_year=self.y2,
        )
        self.student = User.objects.create_user(username='s1', password='x')
        UserProfile.objects.create(
            user=self.student, groupe='ETUDIANT', universite=self.u1,
            academic_year=self.y1,
        )

    def test_cloture_isolee_et_idempotente(self):
        result = close_academic_year(self.y1.id)
        self.assertFalse(result['already_closed'])
        self.y1.refresh_from_db()
        self.course1.refresh_from_db()
        self.course2.refresh_from_db()
        self.student.profile.refresh_from_db()
        self.assertTrue(self.y1.is_closed)
        self.assertTrue(self.course1.is_archived)
        self.assertFalse(self.course2.is_archived)
        self.assertTrue(self.student.profile.profile_update_required)
        self.assertIsNotNone(self.y1.purge_after)

        again = close_academic_year(self.y1.id)
        self.assertTrue(again['already_closed'])

    def test_purge_refuse_avant_echeance(self):
        close_academic_year(self.y1.id)
        with self.assertRaises(ValueError):
            purge_academic_year(self.y1.id)

    def test_purge_protege_les_cours_achetes(self):
        close_academic_year(self.y1.id)
        self.y1.refresh_from_db()
        self.y1.purge_after = timezone.now() - timedelta(seconds=1)
        self.y1.save(update_fields=['purge_after'])

        summary = Summary.objects.create(
            titre='Acheté', texte_resume='x', course=self.course1,
            author_type='cp', prix=Decimal('500.00'), is_validated=True,
        )
        buyer = User.objects.create_user(username='buyer', password='x')
        Purchase.objects.create(
            user=buyer, summary=summary, amount=Decimal('500.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='ay-purchase',
        )

        preview = purge_preview(self.y1)
        self.assertEqual(preview['courses_protected'], 1)
        result = purge_academic_year(self.y1.id)
        self.assertEqual(result['deleted_courses'], 0)
        self.assertTrue(Course.objects.filter(id=self.course1.id).exists())
