import sys
try:
    sys.stdout.reconfigure(encoding='utf-8')
    sys.stderr.reconfigure(encoding='utf-8')
except Exception:
    pass
"""Crédits d'heures : forfaits, portefeuille, barème, parrainage, cache."""
from datetime import timedelta
from unittest.mock import MagicMock, patch
from django.contrib.auth.models import User
from django.core.cache import cache
from django.db import transaction
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, SummaryGenerationUsage
from courses.summary_quota import (
    finaliser_generation, quota_snapshot, rembourser_generation,
    reserver_generation,
)
from payments.hours import (
    ajuster_admin, attribuer_bonus_inscription, crediter_forfait_purchase,
    forfaits_actifs, get_wallet,
)
from payments.models import (
    Abonnement, HourCreditTransaction, HourPack, HourWallet, Purchase,
    ReferralConfig, ReferralPurchaseBonus, Service,
)
from payments.trials import configuration_essai
from users.models import UserProfile


@override_settings(CACHES={'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'}})
class HourCreditsTests(TestCase):
    def setUp(self):
        cache.clear()
        configuration_essai().enabled = False
        configuration_essai().save()
        ReferralConfig.objects.all().delete()
        self.cfg = ReferralConfig.objects.create()
        self.user = User.objects.create_user(username='h1', password='x')
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000901')
        self.course = Course.objects.create(
            nom='Cours', filiere='', university='', owner=self.user,
            scope='personal')
        self.p30 = HourPack.objects.create(
            nom='30 minutes', minutes=30, price=100, currency='CDF',
            display_order=1)
        self.p3h = HourPack.objects.create(
            nom='3 heures', minutes=180, price=500, currency='CDF',
            display_order=2)
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def _session(self, minutes):
        return Session.objects.create(
            course=self.course, date=timezone.now(), uploaded_by=self.user,
            audio_duration=minutes * 60, processing_status='pending')

    def _acheter(self, pack, minutes=None):
        p = Purchase.objects.create(
            user=self.user, payer=self.user, hour_pack=pack,
            hour_pack_name=pack.nom, hour_pack_minutes=minutes or pack.minutes,
            hour_pack_seconds=(minutes or pack.minutes) * 60,
            amount=pack.price, payment_currency=pack.currency,
            payment_method='mobile_money', status='completed',
            completed_at=timezone.now(), transaction_id=f'p-{pack.id}-{timezone.now().timestamp()}',
        )
        return p

    def test_forfaits_admin_et_cache_invalide(self):
        packs = self.client.get('/api/hour-packs/')
        self.assertEqual(packs.status_code, 200)
        self.assertEqual(len(packs.data['packs']), 2)
        self.p30.price = 150
        self.p30.save()
        packs2 = self.client.get('/api/hour-packs/').data['packs']
        self.assertEqual(float(packs2[0]['price']), 150.0)
        self.p30.is_active = False
        self.p30.save()
        self.assertEqual(len(forfaits_actifs()), 1)

    @patch('payments.hours_views.requests.post')
    def test_achat_serveur_ignore_prix_client_et_credite_une_fois(self, mock_post):
        reponse = MagicMock()
        reponse.raise_for_status.return_value = None
        reponse.json.return_value = {'code': '0', 'orderNumber': 'ORD-1'}
        mock_post.return_value = reponse
        r = self.client.post(
            f'/api/hour-packs/{self.p3h.id}/purchase/',
            {'phone_number': '0996816806', 'price': 1, 'minutes': 9999},
            format='json')
        self.assertEqual(r.status_code, 201, r.data)
        purchase = Purchase.objects.get(id=r.data['purchase_id'])
        self.assertEqual(purchase.amount, self.p3h.price)
        self.assertEqual(purchase.hour_pack_minutes, 180)
        self.assertEqual(mock_post.call_args.kwargs['json']['phone'],
                         '243996816806')
        self.assertEqual(mock_post.call_args.kwargs['json']['type'], '1')
        self.assertEqual(purchase.status, 'pending')
        self.assertEqual(get_wallet(self.user).available_seconds, 0)
        purchase.status = 'completed'
        purchase.save()
        self.assertTrue(crediter_forfait_purchase(purchase))
        self.assertTrue(crediter_forfait_purchase(purchase))
        w = get_wallet(self.user)
        self.assertEqual(w.purchased_seconds, 10800)
        self.assertEqual(HourCreditTransaction.objects.filter(
            user=self.user, operation='purchase').count(), 1)

    def test_deduction_unique_duree_reelle_et_insuffisant(self):
        self._acheter(self.p3h)
        p = Purchase.objects.filter(user=self.user).first()
        crediter_forfait_purchase(p)
        s1 = self._session(60)
        ok, snap, usage = reserver_generation(self.user, s1)
        self.assertTrue(ok, snap)
        self.assertEqual(usage and SummaryGenerationUsage.objects.get(id=usage).source, 'hours')
        self.assertEqual(get_wallet(self.user).available_seconds, 10800 - 3600)
        # Même requête/session répétée : aucune double déduction.
        ok2, _, usage2 = reserver_generation(self.user, s1)
        self.assertTrue(ok2)
        self.assertEqual(usage2, usage)
        self.assertEqual(get_wallet(self.user).available_seconds, 10800 - 3600)
        finaliser_generation(usage)
        self.assertEqual(HourCreditTransaction.objects.filter(
            user=self.user, operation='consumption').count(), 1)
        s2 = self._session(120)
        ok3, _, u3 = reserver_generation(self.user, s2)
        self.assertTrue(ok3)
        self.assertEqual(get_wallet(self.user).available_seconds, 10800 - 10800)
        s3 = self._session(30)
        ok4, snap4, _ = reserver_generation(self.user, s3)
        self.assertFalse(ok4)
        self.assertFalse(snap4['peut_generer'])

    def test_echec_rembourse(self):
        self._acheter(self.p3h)
        crediter_forfait_purchase(Purchase.objects.get(user=self.user))
        s = self._session(60)
        ok, _, usage = reserver_generation(self.user, s)
        self.assertTrue(ok)
        rembourser_generation(usage, 'échec')
        self.assertEqual(get_wallet(self.user).available_seconds, 10800)
        self.assertEqual(HourCreditTransaction.objects.filter(
            user=self.user, operation='refund').count(), 1)

    def test_bonus_inscription_une_fois_et_parametrable(self):
        self.assertTrue(attribuer_bonus_inscription(self.user))
        self.assertFalse(attribuer_bonus_inscription(self.user))
        self.assertEqual(get_wallet(self.user).trial_seconds, 1800)
        self.cfg.signup_bonus_minutes = 45
        self.cfg.save()
        autre = User.objects.create_user(username='h2', password='x')
        UserProfile.objects.create(user=autre, groupe='ETUDIANT')
        self.assertTrue(attribuer_bonus_inscription(autre))
        self.assertEqual(get_wallet(autre).trial_seconds, 2700)

    def test_parrainage_bonus_seulement_premier_achat_eligible(self):
        parrain = User.objects.create_user(username='parrain', password='x')
        UserProfile.objects.create(user=parrain, groupe='ETUDIANT')
        self.profile.referred_by = parrain.profile
        self.profile.save()
        # Premier achat < 3h : aucun bonus.
        p2h = HourPack.objects.create(nom='2h', minutes=120, price=300)
        p1 = self._acheter(p2h, minutes=120)
        crediter_forfait_purchase(p1)
        self.assertEqual(get_wallet(parrain).available_seconds, 0)
        # Premier achat éligible >= 3h : +1h au parrain, une seule fois.
        p3 = self._acheter(self.p3h)
        crediter_forfait_purchase(p3)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 3600)
        crediter_forfait_purchase(p3)
        p4 = self._acheter(self.p3h)
        crediter_forfait_purchase(p4)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 3600)
        # Paramètre admin : seuil modifiable.
        self.cfg.referral_bonus_minutes = 90
        self.cfg.referral_min_eligible_minutes = 600
        self.cfg.save()
        self.assertEqual(get_wallet(parrain).bonus_seconds, 3600)

    def test_ajustement_admin_trace(self):
        ajuster_admin(self.user, 3600, 'geste commercial')
        self.assertEqual(get_wallet(self.user).available_seconds, 3600)
        t = HourCreditTransaction.objects.get(operation='adjustment')
        self.assertEqual(t.seconds, 3600)
        self.assertEqual(t.balance_before, 0)
        self.assertEqual(t.balance_after, 3600)

    def test_migration_forfaits_test_idempotente(self):
        from importlib import import_module
        mod = import_module('payments.migrations.0020_seed_hour_packs_test')
        noms = [n for n, _ in mod.FORFAITS]
        self.assertEqual(HourPack.objects.filter(nom__in=noms).count(), 6)
        from django.apps import apps as _apps
        mod.creer_forfaits(_apps, None)
        self.assertEqual(HourPack.objects.filter(nom__in=noms).count(), 6)
        for nom, minutes in mod.FORFAITS:
            p = HourPack.objects.get(nom=nom)
            self.assertEqual(p.minutes, minutes)
            self.assertFalse(p.is_active)  # pas de prix fictif actif
            self.assertEqual(p.price, 0)


    @override_settings(FLEXPAY_CHECK_URL='')
    def test_urls_officielles_flexpay(self):
        from payments.flexpay_reconciliation import _url_check
        from payments.flexpay_integration import _flexpay_configuration
        url_init, _ = _flexpay_configuration()
        self.assertEqual(
            url_init,
            'https://corporateapi.flexpay.cd/api/rest/v1/paymentService')
        self.assertEqual(
            _url_check('ORD 1'),
            'https://apicheck.flexpaie.com/api/rest/v1/check/ORD%201')

    @patch('payments.hours_views.requests.post')
    def test_achat_carte_retourne_url_et_payload_officiel(self, mock_post):
        reponse = MagicMock()
        reponse.status_code = 200
        reponse.raise_for_status.return_value = None
        reponse.json.return_value = {
            'code': 0, 'orderNumber': 'CARD-1',
            'url': 'https://paiement.flexpay.cd/card/CARD-1'}
        mock_post.return_value = reponse
        self.client.force_authenticate(user=self.user)
        r = self.client.post(
            f'/api/hour-packs/{self.p3h.id}/purchase/',
            {'payment_method': 'card'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(r.data['payment_url'],
                         'https://paiement.flexpay.cd/card/CARD-1')
        payload = mock_post.call_args.kwargs['json']
        self.assertEqual(payload['type'], '2')
        self.assertIn('callback_url', payload)
        self.assertIn('approve_url', payload)
        self.assertIn('cancel_url', payload)
        self.assertIn('decline_url', payload)
        self.assertNotIn('phone', payload)
        p = Purchase.objects.get(id=r.data['purchase_id'])
        self.assertEqual(p.payment_method, 'card')
        self.assertEqual(p.provider_order_number, 'CARD-1')
        self.assertEqual(get_wallet(self.user).available_seconds, 0)

    @override_settings(DEBUG=False, FLEXPAY_API_TOKEN='jeton-test',
                       FLEXPAY_CHECK_URL='')
    @patch('payments.flexpay_integration.requests.post')
    def test_abonnement_par_carte(self, mock_post):
        service = Service.objects.create(
            nom='Abo carte', description='', type='premium', price=1000,
            currency='CDF', duree_mois=1, allow_summary_generation=True,
            quota_resumes_mensuel=5)
        r = MagicMock()
        r.status_code = 200
        r.raise_for_status.return_value = None
        r.json.return_value = {
            'code': 0, 'message': 'ok', 'orderNumber': 'SUB-CARD-1',
            'url': 'https://paiement.flexpay.cd/card/SUB-CARD-1'}
        mock_post.return_value = r
        self.client.force_authenticate(user=self.user)
        rep = self.client.post('/api/initiate-subscription-payment/', {
            'service_id': service.id, 'payment_method': 'card',
        }, format='json')
        self.assertEqual(rep.status_code, 200, rep.data)
        self.assertEqual(rep.data['payment_url'],
                         'https://paiement.flexpay.cd/card/SUB-CARD-1')
        import json as _json
        payload = _json.loads(mock_post.call_args.kwargs['data'])
        self.assertEqual(payload['type'], '2')
        self.assertIn('approve_url', payload)
        self.assertNotIn('phone', payload)
        achat = Purchase.objects.filter(service=service).first()
        self.assertEqual(achat.payment_method, 'card')
        self.assertEqual(achat.provider_order_number, 'SUB-CARD-1')
        self.assertEqual(achat.status, 'pending')
        self.assertEqual(Abonnement.objects.filter(service=service).count(), 0)


    @patch('payments.hours_views.requests.post')
    def test_formats_numero_mobile_money_acceptes(self, mock_post):
        from payments.beneficiary import normaliser_numero_flexpay
        for saisi in ['0996816806', '996816806', '243996816806',
                      '+243996816806', '+243 996 816 806', '0996-816-806',
                      '00243996816806', ' (099) 681.6806 ']:
            self.assertEqual(normaliser_numero_flexpay(saisi),
                             '243996816806', saisi)
        for invalide in ['', '12345', '099681680', '2430996816806',
                         'abcdefghij', '0731234567']:
            self.assertIsNone(normaliser_numero_flexpay(invalide), invalide)

        reponse = MagicMock()
        reponse.status_code = 200
        reponse.raise_for_status.return_value = None
        reponse.json.return_value = {'code': 0, 'orderNumber': 'ORD-TEL'}
        mock_post.return_value = reponse
        r = self.client.post(
            f'/api/hour-packs/{self.p3h.id}/purchase/',
            {'phone_number': '+243 996 816 806'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(mock_post.call_args.kwargs['json']['phone'],
                         '243996816806')

        mock_post.reset_mock()
        r2 = self.client.post(
            f'/api/hour-packs/{self.p3h.id}/purchase/',
            {'phone_number': '12345'}, format='json')
        self.assertEqual(r2.status_code, 400)
        mock_post.assert_not_called()

    @patch('payments.hours_views.requests.post')
    def test_timeout_fournisseur_garde_paiement_en_attente(self, mock_post):
        import requests as _rq
        mock_post.side_effect = _rq.Timeout('timeout')
        r = self.client.post(
            f'/api/hour-packs/{self.p3h.id}/purchase/',
            {'phone_number': '0996816806'}, format='json')
        self.assertEqual(r.status_code, 202)
        self.assertTrue(r.data['provider_unavailable'])
        p = Purchase.objects.get(id=r.data['purchase_id'])
        self.assertEqual(p.status, 'pending')
        self.assertEqual(get_wallet(self.user).available_seconds, 0)


    def test_api_statut_paiement_normalise_sans_cache(self):
        purchase = self._acheter(self.p1h if hasattr(self, 'p1h') else self.p30, minutes=30)
        purchase.status = 'pending'
        purchase.completed_at = None
        purchase.save(update_fields=['status', 'completed_at'])
        # pending
        r = self.client.get(f'/api/purchases/check-status/{purchase.transaction_id}/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['payment_state'], 'pending')
        self.assertIn('no-store', r['Cache-Control'])
        # confirmé + crédité
        purchase.status = 'completed'
        purchase.completed_at = timezone.now()
        purchase.save(update_fields=['status', 'completed_at'])
        crediter_forfait_purchase(purchase)
        r2 = self.client.get(f'/api/purchases/check-status/{purchase.transaction_id}/')
        self.assertEqual(r2.data['status'], 'completed')
        self.assertEqual(r2.data['payment_state'], 'success')
        self.assertEqual(r2.data['hour_pack_minutes'], 30)
        self.assertEqual(r2.data['wallet_balance_minutes'], 30.0)
        self.assertIn('no-store', r2['Cache-Control'])
        # autre utilisateur : 404 (isolation)
        autre = User.objects.create_user(username='autre_stat', password='x')
        UserProfile.objects.create(user=autre, groupe='ETUDIANT')
        c2 = APIClient(); c2.force_authenticate(user=autre)
        self.assertEqual(c2.get(
            f'/api/purchases/check-status/{purchase.transaction_id}/').status_code, 404)
        # needs_review -> verification_unavailable
        purchase.needs_review = True
        purchase.status = 'pending'
        purchase.save(update_fields=['needs_review', 'status'])
        r3 = self.client.get(f'/api/purchases/check-status/{purchase.transaction_id}/')
        self.assertEqual(r3.data['payment_state'], 'verification_unavailable')


    def _parrain_setup(self):
        parrain = User.objects.create_user(username='parrain_cum', password='x')
        UserProfile.objects.create(user=parrain, groupe='ETUDIANT',
                                   public_id='PA999', phone='+243900000888')
        self.profile.referred_by = parrain.profile
        self.profile.save(update_fields=['referred_by'])
        return parrain

    def test_parrainage_cumul_1h_plus_2h_credite_parrain_une_fois(self):
        parrain = self._parrain_setup()
        p1h = HourPack.objects.create(nom='1h cumul', minutes=60, price=100)
        p2h = HourPack.objects.create(nom='2h cumul', minutes=120, price=200)
        a1 = self._acheter(p1h, minutes=60)
        crediter_forfait_purchase(a1)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 0)
        a2 = self._acheter(p2h, minutes=120)
        crediter_forfait_purchase(a2)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 3600)
        # Le filleul ne reçoit pas le bonus de parrain dans son bucket bonus.
        self.assertEqual(get_wallet(self.user).bonus_seconds, 0)
        self.assertEqual(get_wallet(self.user).purchased_seconds, 10800)
        bonus = ReferralPurchaseBonus.objects.get(filleul=self.user)
        self.assertEqual(bonus.parrain_id, parrain.id)
        self.assertEqual(bonus.seconds, 3600)
        self.assertEqual(bonus.achats_eligibles_secondes, 10800)
        self.assertEqual(bonus.seuil_secondes, 10800)
        # Rejeu / achat suivant : jamais de second bonus.
        crediter_forfait_purchase(a2)
        a3 = self._acheter(p2h, minutes=120)
        crediter_forfait_purchase(a3)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 3600)
        self.assertEqual(ReferralPurchaseBonus.objects.filter(filleul=self.user).count(), 1)
        self.assertEqual(HourCreditTransaction.objects.filter(
            user=parrain, operation='referral_bonus').count(), 1)

    def test_parrainage_ignore_paiements_non_confirmes(self):
        parrain = self._parrain_setup()
        p3h = HourPack.objects.create(nom='3h non paye', minutes=180, price=500)
        a = self._acheter(p3h)
        a.status = 'failed'
        a.save(update_fields=['status'])
        crediter_forfait_purchase(a)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 0)
        self.assertEqual(ReferralPurchaseBonus.objects.count(), 0)

    @override_settings(OTP_TEST_MODE=True,
                       OTP_TEST_PHONE_NUMBERS=['+243900000777'])
    def test_relation_parrainage_compte_existant_et_bonus_retroactif(self):
        parrain = self._parrain_setup()
        existant = User.objects.create_user(username='existant_ref', password='x')
        UserProfile.objects.create(user=existant, groupe='ETUDIANT',
                                   phone='0900000777')
        # Achat 3 h déjà confirmé avant l'ajout du parrain.
        achat = Purchase.objects.create(
            user=existant, payer=existant, hour_pack=self.p3h,
            hour_pack_name=self.p3h.nom, hour_pack_minutes=180,
            hour_pack_seconds=10800, amount=self.p3h.price,
            payment_currency='CDF', payment_method='mobile_money',
            status='completed', completed_at=timezone.now(),
            transaction_id='ref-existant-3h')
        crediter_forfait_purchase(achat)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 0)
        c = APIClient()
        r = c.post('/api/auth/otp/request/', {
            'phone': '+243900000777', 'referral_code': 'PA999'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        prof = UserProfile.objects.get(user=existant)
        self.assertEqual(prof.referral_pending_code, 'PA999')
        self.addCleanup(lambda: None)
        r2 = c.post('/api/auth/otp/verify/', {
            'phone': '+243900000777', 'otp_code': '1234'}, format='json')
        self.assertEqual(r2.status_code, 200, r2.data)
        prof.refresh_from_db()
        self.assertEqual(prof.referred_by_id, parrain.profile.id)
        self.assertTrue(prof.referral_locked)
        self.assertEqual(get_wallet(parrain).bonus_seconds, 3600)
        self.assertEqual(ReferralPurchaseBonus.objects.filter(filleul=existant).count(), 1)

    def test_wallet_api_et_historique(self):
        attribuer_bonus_inscription(self.user)
        r = self.client.get('/api/hour-wallet/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['solde_secondes'], 1800)
        self.assertEqual(r.data['essai_secondes'], 1800)
        self.assertTrue(r.data['transactions'])


@override_settings(
    CACHES={'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'}},
    FLEXPAY_API_TOKEN='jeton-test', FLEXPAY_CHECK_URL='', DEBUG=True,
)
class ReconciliationForfaitHeuresTest(TestCase):
    @patch('payments.flexpay_reconciliation.requests.get')
    def test_paiement_confirme_par_reconciliation_credite_le_forfait(self, get):
        from types import SimpleNamespace
        UserProfile.objects.all().delete()
        user = User.objects.create_user(username='reconh', password='x')
        UserProfile.objects.create(user=user, groupe='ETUDIANT')
        pack = HourPack.objects.create(nom='3h', minutes=180, price=500)
        purchase = Purchase.objects.create(
            user=user, payer=user, hour_pack=pack,
            hour_pack_name=pack.nom, hour_pack_minutes=180,
            hour_pack_seconds=10800, amount=500, payment_currency='CDF',
            payment_method='mobile_money', status='pending',
            transaction_id='REF-HOURS-1', provider_order_number='ORD-H',
        )
        get.return_value = SimpleNamespace(
            status_code=200,
            raise_for_status=lambda: None,
            json=lambda: {'code': '0', 'transaction': {
                'reference': 'REF-HOURS-1', 'amount': '500',
                'currency': 'CDF', 'status': '0'}},
        )
        from payments.flexpay_reconciliation import verifier_purchase_flexpay
        with transaction.atomic():
            with self.captureOnCommitCallbacks(execute=True):
                resultat = verifier_purchase_flexpay(purchase.id)
        self.assertEqual(resultat, 'completed')
        from payments.hours import get_wallet
        self.assertEqual(get_wallet(user).purchased_seconds, 10800)
        # Deuxième passe : aucun double crédit.
        verifier_purchase_flexpay(purchase.id)
        self.assertEqual(get_wallet(user).purchased_seconds, 10800)

