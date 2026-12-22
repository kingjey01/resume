"""Validation des fichiers importés : seuls les fichiers audio sont acceptés.

Refuse toute vidéo, y compris un fichier vidéo renommé avec une extension
audio (détection du contenu : conteneurs ISO BMFF/MP4/MOV, AVI, EBML/WebM,
piste vidéo via ffprobe lorsqu'il est disponible).
"""
import logging
import os
import subprocess
import tempfile

logger = logging.getLogger(__name__)

AUDIO_EXTENSIONS = {'.mp3', '.wav', '.m4a', '.ogg', '.webm', '.aac', '.flac',
                    '.opus', '.amr', '.caf'}
VIDEO_EXTENSIONS = {'.mp4', '.mov', '.avi', '.mkv', '.flv', '.wmv', '.m4v',
                    '.3gp', '.ts', '.ogv', '.mpg', '.mpeg'}
MESSAGE_VIDEO = ("Ce fichier vidéo n'est pas accepté. Veuillez sélectionner "
                 "un fichier audio.")
MESSAGE_UNSUPPORTED = ("Format audio non pris en charge. Sélectionnez un "
                       "fichier audio (MP3, WAV, M4A, OGG, WebM).")


def _lire_echantillon(fichier, taille=2 * 1024 * 1024):
    """Lit le début et la fin du fichier (sans charger une très grande
    vidéo entière en mémoire), puis restaure la position initiale."""
    try:
        pos = fichier.tell()
    except Exception:
        pos = 0
    try:
        fichier.seek(0)
        debut = fichier.read(taille) or b''
        try:
            taille_totale = fichier.size
        except Exception:
            taille_totale = len(debut)
        fin = b''
        if taille_totale and taille_totale > taille:
            try:
                fichier.seek(max(0, taille_totale - taille))
                fin = fichier.read(taille) or b''
            except Exception:
                fin = b''
        return debut, fin
    finally:
        try:
            fichier.seek(pos)
        except Exception:
            pass


def _iso_contient_video(debut, fin):
    """Cherche un handler `vide` dans les boîtes hdlr ISO BMFF (MP4/MOV)."""
    for bloc in (debut, fin):
        marque = b'hdlr'
        idx = 0
        while True:
            i = bloc.find(marque, idx)
            if i < 0:
                break
            h = i + 12
            if h + 4 <= len(bloc) and bloc[h:h + 4] == b'vide':
                return True
            idx = i + 4
    return False


def _ffprobe_a_video(chemin):
    try:
        res = subprocess.run(
            ['ffprobe', '-v', 'error', '-select_streams', 'v:0',
             '-show_entries', 'stream=codec_type', '-of', 'csv=p=0', chemin],
            capture_output=True, text=True, timeout=20)
        if res.returncode == 0 and 'video' in (res.stdout or ''):
            return True
    except Exception:
        pass
    return False


def valider_upload_audio(fichier):
    """Retourne (ok, raison, message). Ne modifie pas le fichier."""
    if fichier is None:
        return False, 'absent', 'Fichier audio requis.'

    nom = (getattr(fichier, 'name', '') or '')
    ext = os.path.splitext(nom)[1].lower()
    content_type = (getattr(fichier, 'content_type', '') or '').lower()

    if content_type.startswith('video/'):
        return False, 'video', MESSAGE_VIDEO
    if ext in VIDEO_EXTENSIONS:
        return False, 'video', MESSAGE_VIDEO

    debut, fin = _lire_echantillon(fichier)
    donnees = debut + fin

    # AVI (RIFF....AVI )
    if (len(debut) >= 12 and debut[:4] == b'RIFF'
            and debut[8:12] == b'AVI '):
        return False, 'video', MESSAGE_VIDEO

    # ISO BMFF (MP4/MOV/M4A) : piste vidéo ?
    if len(debut) >= 12 and debut[4:8] == b'ftyp':
        if _iso_contient_video(debut, fin):
            return False, 'video', MESSAGE_VIDEO

    # Matroska / WebM : codec vidéo V_* ?
    if debut[:4] == b'\x1a\x45\xdf\xa3':
        for marque in (b'V_VP', b'V_AV', b'V_MPEG', b'V_JPEG', b'V_THEORA',
                       b'V_MS/'):
            if marque in donnees:
                return False, 'video', MESSAGE_VIDEO

    # Vérification ffprobe si le fichier est sur disque
    chemin = None
    temp_cree = None
    try:
        if hasattr(fichier, 'temporary_file_path'):
            try:
                chemin = fichier.temporary_file_path()
            except Exception:
                chemin = None
        if chemin is None and getattr(fichier, 'size', 0) and fichier.size < 30 * 1024 * 1024:
            try:
                fichier.seek(0)
                with tempfile.NamedTemporaryFile(suffix=ext or '.bin',
                                                 delete=False) as tmp:
                    for chunk in fichier.chunks():
                        tmp.write(chunk)
                    temp_cree = tmp.name
                chemin = temp_cree
            except Exception:
                chemin = None
        if chemin and _ffprobe_a_video(chemin):
            return False, 'video', MESSAGE_VIDEO
    finally:
        if temp_cree:
            try:
                os.unlink(temp_cree)
            except Exception:
                pass
        try:
            fichier.seek(0)
        except Exception:
            pass

    if ext and ext not in AUDIO_EXTENSIONS and not content_type.startswith('audio/'):
        return False, 'unsupported', MESSAGE_UNSUPPORTED
    return True, None, None
