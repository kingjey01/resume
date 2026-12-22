from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import SimpleTestCase, TestCase
from rest_framework.test import APIClient

from courses.audio_validation import valider_upload_audio
from courses.models import Session
from payments.trials import attribuer_essai
from users.models import UserProfile


def _iso_video():
    # ftyp + boîte hdlr avec handler_type 'vide'
    ftyp = b'\x00\x00\x00\x18ftypisom\x00\x00\x02\x00isommp42'
    hdlr = b'\x00\x00\x00\x21hdlr\x00\x00\x00\x00\x00\x00\x00\x00vide' + b'\x00' * 13
    return ftyp + b'\x00\x00\x00\x08free' + hdlr


def _iso_audio():
    ftyp = b'\x00\x00\x00\x18ftypM4A \x00\x00\x00\x00M4A mp42'
    hdlr = b'\x00\x00\x00\x21hdlr\x00\x00\x00\x00\x00\x00\x00\x00soun' + b'\x00' * 13
    return ftyp + hdlr


class AudioValidationUnitTest(SimpleTestCase):
    def _val(self, nom, contenu, mime='audio/mpeg'):
        return valider_upload_audio(
            SimpleUploadedFile(nom, contenu, content_type=mime))

    def test_mp3_wav_m4a_webm_audio_acceptes(self):
        ok, _, _ = self._val('cours.mp3', b'ID3' + b'\x00' * 64)
        self.assertTrue(ok)
        ok, _, _ = self._val('cours.wav', b'RIFF\x24\x00\x00\x00WAVEfmt ' + b'\x00' * 32, 'audio/wav')
        self.assertTrue(ok)
        ok, _, _ = self._val('cours.m4a', _iso_audio(), 'audio/mp4')
        self.assertTrue(ok)
        webm_audio = b'\x1a\x45\xdf\xa3' + b'\x00' * 20 + b'A_OPUS' + b'\x00' * 20
        ok, _, _ = self._val('cours.webm', webm_audio, 'audio/webm')
        self.assertTrue(ok)

    def test_videos_refuses(self):
        for nom, contenu, mime in [
            ('film.mp4', _iso_video(), 'video/mp4'),
            ('film.mov', _iso_video(), 'video/quicktime'),
            ('film.avi', b'RIFF\x00\x00\x00\x00AVI ' + b'\x00' * 32, 'video/x-msvideo'),
            ('film.mkv', b'\x1a\x45\xdf\xa3' + b'V_MPEG4/ISO/AVC' + b'\x00' * 20, 'video/x-matroska'),
            ('film.webm', b'\x1a\x45\xdf\xa3' + b'V_VP9' + b'\x00' * 20, 'video/webm'),
        ]:
            ok, raison, message = self._val(nom, contenu, mime)
            self.assertFalse(ok, nom)
            self.assertEqual(raison, 'video', nom)
            self.assertIn("fichier vidéo n'est pas accepté", message)

    def test_video_renomme_en_mp3_refuse(self):
        ok, raison, _ = self._val('musique.mp3', _iso_video(), 'audio/mpeg')
        self.assertFalse(ok)
        self.assertEqual(raison, 'video')

    def test_type_mime_video_refuse(self):
        ok, raison, _ = self._val('x.bin', b'RIFF' + b'\x00' * 20, 'video/mp4')
        self.assertFalse(ok)
        self.assertEqual(raison, 'video')


class AudioUploadApiValidationTest(TestCase):
    def test_upload_video_et_video_renomme_refuses_sans_session(self):
        user = User.objects.create_user(username='vid_user', password='x')
        UserProfile.objects.create(user=user, groupe='ETUDIANT')
        attribuer_essai(user)
        c = APIClient(); c.force_authenticate(user=user)
        import uuid
        for nom, mime, contenu in [
            ('film.mp4', 'video/mp4', _iso_video()),
            ('audio_renomme.mp3', 'audio/mpeg', _iso_video()),
        ]:
            r = c.post('/api/courses/sessions/upload-audio/', {
                'local_course_client_id': str(uuid.uuid4()),
                'local_course_nom': 'Test video',
                'summary_title': 'Test',
                'summary_price': '0',
                'audio_file': SimpleUploadedFile(nom, contenu, content_type=mime),
            }, format='multipart')
            self.assertEqual(r.status_code, 400, (nom, r.data))
            self.assertEqual(r.data.get('code'), 'video_not_allowed')
        self.assertEqual(Session.objects.count(), 0)
