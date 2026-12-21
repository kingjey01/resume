"""Parrainage : identifiants, OTP, bonus configurable et quotas."""
from datetime import timedelta

from django.contrib.auth.models import User
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, SummaryGenerationUsage
from courses.summary_quota import quota_snapshot, reserver_generation, rembourser_generation
from payments.models import Abonnement, ReferralBonus, ReferralConfig, Service
from payments.referrals import attribuer_bonus_parrainage, peut_etre_parraine
from payments.trials import attribuer_essai
from users.models import UserProfile


class ReferralTests(TestCase):
    def setUp(self):
        from unittest.mock import patch as _patch
        self._sms_patch = _patch(
            'users.sms_service.envoyer_sms_keccel',
            return_value={'sent': True, 'status': 'SENT',
                          'message_id': 'TEST-SMS'})
        self._sms_patch.start()
        ReferralConfig.objects.all().delete()
        ReferralConfig.objects.create(enabled=True)
        self.parrain_user = User.objects.create_user(
            username='parrain', password='x', first_name='P', last_name='R')
        self.parrain = UserProfile.objects.create(
            user=self.parrain_user, groupe='ETUDIANT', phone='+243900000101',
            public_id='0001A')
        self.service = Service.objects.create(
            nom='Formule 8', description='', type='premium', price=10,
            duree_mois=1, allow_summary_generation=True,
            allow_qcm_generation=False, quota_resumes_mensuel=8,
            referral_bonus_generations=2)
        TrialConfigOff = None
        from payments.models import TrialConfig
        TrialConfig.objects.update(enabled=False)
        self.course = Course.objects.create(
            nom='Cours', filiere='', university='',
            owner=self.parrain_user, scope='personal')

    def _abonnement(self, user, service=None):
        now = timezone.now()
        return Abonnement.objects.create(
            user=user, service=service or self.service, status='active',
            date_debut=now, date_fin=now + timedelta(days=30))

    def tearDown(self):
        self._sms_patch.stop()

    def test_identifiant_public_court_et_unique(self):
        codes = set()
        for _ in range(50):
            code = UserProfile.generer_public_id()
            self.assertEqual(len(code), 5)
            self.assertTrue(code.isalnum())
            self.assertNotIn(code, codes)
            codes.add(code)

    def test_otp_parrainage_valide_puis_association_apres_verification(self):
        client = APIClient()
        r = client.post('/api/auth/otp/request/', {
            'phone': '+243900000202', 'referral_code': '0001a'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        profile = UserProfile.objects.get(phone__endswith='900000202')
        self.assertEqual(profile.referral_pending_code, '0001A')
        self.assertIsNone(profile.referred_by)

        code = profile.generate_otp()
        v = client.post('/api/auth/otp/verify/', {
            'phone': '+243900000202', 'otp_code': code}, format='json')
        self.assertEqual(v.status_code, 200, v.data)
        profile.refresh_from_db()
        self.assertEqual(profile.referred_by_id, self.parrain.id)
        self.assertTrue(profile.referral_locked)
        self.assertEqual(profile.referral_pending_code, '')

    def test_otp_refuse_identifiant_inexistant(self):
        client = APIClient()
        r = client.post('/api/auth/otp/request/', {
            'phone': '+243900000203', 'referral_code': 'ZZZZZ'}, format='json')
        self.assertEqual(r.status_code, 400)
        self.assertFalse(UserProfile.objects.filter(phone__endswith='900000203').exists())

    def test_refus_auto_parrainage(self):
        ok, err = peut_etre_parraine(self.parrain, futur_user=self.parrain_user)
        self.assertFalse(ok)
        self.assertIn('vous-même', err)

    def _filleul_avec_parrain(self):
        u = User.objects.create_user(username='filleul', password='x')
        UserProfile.objects.create(user=u, groupe='ETUDIANT',
                                   phone='+243900000303',
                                   referred_by=self.parrain,
                                   referral_locked=True)
        return u

    def test_bonus_attribue_une_seule_fois_par_abonnement(self):
        filleul = self._filleul_avec_parrain()
        abo = self._abonnement(filleul)
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 2)
        self.assertEqual(ReferralBonus.objects.count(), 1)
        # Webhook / save répété : aucun second bonus.
        abo.save()
        attribuer_bonus_parrainage(abo)
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 2)
        self.assertEqual(ReferralBonus.objects.count(), 1)
        bonus = ReferralBonus.objects.get()
        self.assertEqual(bonus.filleul_id, filleul.id)
        self.assertEqual(bonus.abonnement_id, abo.id)

    def test_bonus_respecte_la_configuration_par_formule(self):
        service3 = Service.objects.create(
            nom='Formule 3', description='', type='vip', price=20,
            duree_mois=1, allow_summary_generation=True,
            quota_resumes_mensuel=8, referral_bonus_generations=3)
        filleul = self._filleul_avec_parrain()
        self._abonnement(filleul, service3)
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 3)

    def test_programme_desactive_aucun_bonus(self):
        ReferralConfig.objects.update(enabled=False)
        filleul = self._filleul_avec_parrain()
        self._abonnement(filleul)
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 0)

    def test_creation_compte_sans_abonnement_aucun_bonus(self):
        self._filleul_avec_parrain()
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 0)

    def test_bonus_utilisable_quand_quota_zero_et_rembourse(self):
        self.parrain.summary_bonus_credits = 1
        self.parrain.save(update_fields=['summary_bonus_credits'])
        session = Session.objects.create(
            course=self.course, date=timezone.now(), summary_title='S1')
        snap = quota_snapshot(self.parrain_user)
        self.assertEqual(snap['bonus_remaining'], 1)
        self.assertTrue(snap['peut_generer'])
        ok, _, usage_id = reserver_generation(self.parrain_user, session)
        self.assertTrue(ok)
        usage = SummaryGenerationUsage.objects.get(id=usage_id)
        self.assertEqual(usage.source, 'referral_bonus')
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 0)
        s2 = Session.objects.create(
            course=self.course, date=timezone.now(), summary_title='S2')
        ok2, snap2, _ = reserver_generation(self.parrain_user, s2)
        self.assertFalse(ok2)
        self.assertFalse(snap2['peut_generer'])
        rembourser_generation(usage_id, 'test')
        self.parrain.refresh_from_db()
        self.assertEqual(self.parrain.summary_bonus_credits, 1)

    def test_bonus_sajoute_au_quota_existant(self):
        abo = self._abonnement(self.parrain_user)
        abo.quota_resumes_consomme = 5  # reste 3 sur 8
        abo.save(update_fields=['quota_resumes_consomme'])
        self.parrain.summary_bonus_credits = 1
        self.parrain.save(update_fields=['summary_bonus_credits'])
        snap = quota_snapshot(self.parrain_user)
        self.assertEqual(snap['subscription_remaining'], 3)
        self.assertEqual(snap['bonus_remaining'], 1)
