from unittest.mock import MagicMock, patch
from django.test import SimpleTestCase, override_settings
from users.sms_service import envoyer_sms_keccel, formater_destinataire_sms


@override_settings(SMS_URL='https://api.keccel.net/kcl-message',
                   KECCEL_SMS_TOKEN='tok-test', SMS_SENDER='Muhtasari')
class KeccelSmsTests(SimpleTestCase):
    def test_format_destinataire(self):
        for saisi in ('0996816806', '+243996816806', '243996816806',
                      '996816806', '+243 996 816 806', '0996-816-806'):
            self.assertEqual(formater_destinataire_sms(saisi), '243996816806')

    @patch('users.sms_service.requests.post')
    def test_payload_et_reponse_sent(self, post):
        r = MagicMock(); r.status_code = 200
        r.json.return_value = {
            'status': 'SENT', 'messageID': 'msg-123',
            'description': 'Message submitted to the mobile operator'}
        post.return_value = r
        res = envoyer_sms_keccel('0996816806', 'Code 1234')
        self.assertTrue(res['sent'])
        self.assertEqual(res['message_id'], 'msg-123')
        kwargs = post.call_args.kwargs
        self.assertEqual(post.call_args.args[0],
                         'https://api.keccel.net/kcl-message')
        import json
        payload = json.loads(kwargs['data'])
        self.assertEqual(set(payload.keys()), {'to', 'from', 'message', 'token'})
        self.assertEqual(payload['to'], '243996816806')
        self.assertEqual(payload['from'], 'Muhtasari')
        self.assertEqual(payload['message'], 'Code 1234')
        self.assertEqual(payload['token'], 'tok-test')
        self.assertEqual(kwargs['headers']['Content-Type'], 'application/json')

    @patch('users.sms_service.requests.post')
    def test_reponse_non_sent_est_un_echec(self, post):
        r = MagicMock(); r.status_code = 200
        r.json.return_value = {'status': 'FAILED', 'description': 'Numéro invalide'}
        post.return_value = r
        res = envoyer_sms_keccel('0996816806', 'Code')
        self.assertFalse(res['sent'])
        self.assertIn('invalide', res['error'])

    @patch('users.sms_service.requests.post')
    def test_timeout_et_token_absent(self, post):
        import requests
        post.side_effect = requests.Timeout()
        res = envoyer_sms_keccel('0996816806', 'Code')
        self.assertFalse(res['sent'])
        with override_settings(KECCEL_SMS_TOKEN=''):
            res2 = envoyer_sms_keccel('0996816806', 'Code')
        self.assertFalse(res2['sent'])
        self.assertIn('configuré', res2['error'])
