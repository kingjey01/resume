"""Primitives E2EE Muhtasari+ — étape 1 (format et vecteurs).

Module autonome : aucune dépendance à Django, aucun modèle, aucune migration.
Il sert de référence Python pour les vecteurs communs et de base au futur
service de chiffrement.
"""
import base64
import json
import secrets
from uuid import uuid4

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import (
    X25519PrivateKey, X25519PublicKey,
)
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.argon2 import Argon2id
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

FORMAT_KEY = 'muhtasari-e2ee-key-v1'
FORMAT_CONTENT = 'muhtasari-e2ee-content-v1'
FORMAT_WRAP = 'muhtasari-e2ee-wrap-v1'

ALPHABET_BASE32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
KDF_DEFAUT = {
    'name': 'argon2id',
    'memory_kib': 65536,
    'iterations': 3,
    'parallelism': 1,
}


class E2EEError(Exception):
    pass


def generer_secret_recovery():
    """20 octets aléatoires → 32 caractères Base32 (160 bits), 8 groupes de 4."""
    brut = secrets.token_bytes(20)
    encode = base64.b32encode(brut).decode('ascii').rstrip('=')
    return '-'.join(encode[i:i + 4] for i in range(0, 32, 4))


def normaliser_secret(secret):
    valeur = ''.join(c for c in (secret or '').upper()
                     if c.isalnum())
    if len(valeur) != 32 or any(c not in ALPHABET_BASE32 for c in valeur):
        raise E2EEError('Secret de récupération invalide')
    return valeur


def formater_secret(secret):
    valeur = normaliser_secret(secret)
    return '-'.join(valeur[i:i + 4] for i in range(0, 32, 4))


def deriver_kek(secret, salt, memory_kib=65536, iterations=3, parallelism=1):
    if len(salt) < 16:
        raise E2EEError('Sel Argon2id trop court')
    kdf = Argon2id(
        salt=salt,
        length=32,
        iterations=iterations,
        lanes=parallelism,
        memory_cost=memory_kib,
    )
    return kdf.derive(normaliser_secret(secret).encode('ascii'))


def _aad_key(owner_public_id, key_version):
    return f'{FORMAT_KEY}|{owner_public_id}|{key_version}'.encode('utf-8')


def _aad_content(content_id, kind, key_version):
    return (f'{FORMAT_CONTENT}|{content_id}|{kind}|{key_version}'
            .encode('utf-8'))


def _aad_wrap(content_id, kind, key_version):
    return (f'{FORMAT_WRAP}|{content_id}|{kind}|{key_version}'
            .encode('utf-8'))


def aad_emballage(content_id, kind, key_version):
    return _aad_wrap(content_id, kind, key_version)


def chiffrer(plaintext, cle, aad, nonce=None):
    nonce = nonce or secrets.token_bytes(12)
    return nonce, AESGCM(cle).encrypt(nonce, plaintext, aad)


def dechiffrer(ciphertext, cle, aad, nonce):
    try:
        return AESGCM(cle).decrypt(nonce, ciphertext, aad)
    except InvalidTag as exc:
        raise E2EEError('Contenu altéré ou clé invalide') from exc


def emballer_cle(cle, kek, aad, nonce=None):
    nonce = nonce or secrets.token_bytes(12)
    return nonce, AESGCM(kek).encrypt(nonce, cle, aad)


def creer_enveloppe_cle(secret, umk, owner_public_id, key_version=1,
                        salt=None, wrap_nonce=None, kdf=None):
    kdf = dict(kdf or KDF_DEFAUT)
    salt = salt or secrets.token_bytes(16)
    kek = deriver_kek(secret, salt, kdf['memory_kib'],
                      kdf['iterations'], kdf['parallelism'])
    nonce, emballe = emballer_cle(
        umk, kek, _aad_key(owner_public_id, key_version), wrap_nonce,
    )
    return {
        'format': FORMAT_KEY,
        'owner_public_id': owner_public_id,
        'key_version': key_version,
        'kdf': {
            **kdf,
            'salt': base64.b64encode(salt).decode('ascii'),
        },
        'wrapped_umk': base64.b64encode(emballe).decode('ascii'),
        'wrap_nonce': base64.b64encode(nonce).decode('ascii'),
    }


def ouvrir_enveloppe_cle(secret, enveloppe):
    if enveloppe.get('format') != FORMAT_KEY:
        raise E2EEError('Format d’enveloppe inconnu')
    kdf = enveloppe['kdf']
    salt = base64.b64decode(kdf['salt'])
    kek = deriver_kek(secret, salt, kdf['memory_kib'],
                      kdf['iterations'], kdf['parallelism'])
    aad = _aad_key(enveloppe['owner_public_id'], enveloppe['key_version'])
    return dechiffrer(
        base64.b64decode(enveloppe['wrapped_umk']), kek, aad,
        base64.b64decode(enveloppe['wrap_nonce']),
    )


def creer_blob(plaintext, umk, owner_public_id, kind, content_id=None,
               key_version=1, cek=None, nonce=None, wrap_nonce=None):
    if kind not in ('summary', 'transcription', 'exercise', 'attempt'):
        raise E2EEError('Type de contenu inconnu')
    content_id = content_id or str(uuid4())
    cek = cek or secrets.token_bytes(32)
    aad = _aad_content(content_id, kind, key_version)
    nonce, chiffre = chiffrer(plaintext, cek, aad, nonce)
    wrap_aad = _aad_wrap(content_id, kind, key_version)
    wrap_nonce, cek_emballee = emballer_cle(cek, umk, wrap_aad, wrap_nonce)
    return {
        'format': FORMAT_CONTENT,
        'content_id': content_id,
        'kind': kind,
        'owner_public_id': owner_public_id,
        'key_version': key_version,
        'nonce': base64.b64encode(nonce).decode('ascii'),
        'ciphertext': base64.b64encode(chiffre).decode('ascii'),
        'wrapped_cek': base64.b64encode(cek_emballee).decode('ascii'),
        'wrap_nonce': base64.b64encode(wrap_nonce).decode('ascii'),
    }


def ouvrir_blob(blob, umk):
    if blob.get('format') != FORMAT_CONTENT:
        raise E2EEError('Format de contenu inconnu')
    content_id = blob['content_id']
    kind = blob['kind']
    version = blob['key_version']
    cek = dechiffrer(
        base64.b64decode(blob['wrapped_cek']), umk,
        _aad_wrap(content_id, kind, version),
        base64.b64decode(blob['wrap_nonce']),
    )
    return dechiffrer(
        base64.b64decode(blob['ciphertext']), cek,
        _aad_content(content_id, kind, version),
        base64.b64decode(blob['nonce']),
    )


FORMAT_JOB = 'muhtasari-e2ee-job-v1'


def _aad_job(job_id):
    return f'{FORMAT_JOB}|{job_id}'.encode('utf-8')


def deriver_cle_job(shared_secret):
    return HKDF(
        algorithm=hashes.SHA256(), length=32, salt=None,
        info=b'muhtasari-e2ee-job-hkdf',
    ).derive(shared_secret)


def chiffrer_pour_client(plaintext, client_public_key, job_id, nonce=None,
                         server_private_key=None):
    """ECIES : X25519 + HKDF-SHA256 + AES-256-GCM pour une clé éphémère."""
    client_pub = X25519PublicKey.from_public_bytes(client_public_key)
    serveur = server_private_key or X25519PrivateKey.generate()
    partage = serveur.exchange(client_pub)
    cle = deriver_cle_job(partage)
    nonce = nonce or secrets.token_bytes(12)
    chiffre = AESGCM(cle).encrypt(nonce, plaintext, _aad_job(job_id))
    pub = serveur.public_key().public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    )
    return {
        'format': FORMAT_JOB,
        'server_public_key': base64.b64encode(pub).decode('ascii'),
        'nonce': base64.b64encode(nonce).decode('ascii'),
        'ciphertext': base64.b64encode(chiffre).decode('ascii'),
    }


def dechiffrer_job(resultat, client_private_key, job_id):
    """Déchiffrement côté client (référence Python pour les vecteurs/tests)."""
    serveur_pub = X25519PublicKey.from_public_bytes(
        base64.b64decode(resultat['server_public_key']))
    partage = client_private_key.exchange(serveur_pub)
    cle = deriver_cle_job(partage)
    return AESGCM(cle).decrypt(
        base64.b64decode(resultat['nonce']),
        base64.b64decode(resultat['ciphertext']),
        _aad_job(job_id),
    )


def generer_paire_x25519():
    privee = X25519PrivateKey.generate()
    publique = privee.public_key().public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    )
    return privee, publique


def deriver_rotation_auth(umk):
    """Jeton de preuve pour la rotation d'UMK (jamais l'UMK elle-même)."""
    return HKDF(
        algorithm=hashes.SHA256(), length=32, salt=None,
        info=b'muhtasari-e2ee-rotation-auth',
    ).derive(umk)
