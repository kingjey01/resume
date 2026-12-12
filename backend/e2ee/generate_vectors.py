"""Génère les vecteurs communs Dart/Python (valeurs fixes, non secrètes)."""
import base64
import hashlib
import json
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from e2ee.core import (
    FORMAT_CONTENT, FORMAT_KEY, FORMAT_WRAP,
    chiffrer_pour_client, creer_blob, creer_enveloppe_cle, deriver_kek,
    deriver_rotation_auth,
    formater_secret, normaliser_secret, ouvrir_blob, ouvrir_enveloppe_cle,
)

SECRET = 'ABCD-EFGH-JKLM-NPQR-STUV-WXYZ-2345-67AB'
SALT = bytes(range(16))
UMK = bytes(range(32))
CEK = bytes(range(32, 64))
KEY_WRAP_NONCE = bytes(range(12))
CONTENT_NONCE = bytes(range(0xA0, 0xAC))
CONTENT_WRAP_NONCE = bytes(range(0xB0, 0xBC))
OWNER = 'XS4F2K'
CONTENT_ID = '11111111-2222-3333-4444-555555555555'
KIND = 'summary'
PLAINTEXT = 'Résumé personnel — test E2EE'

kek = deriver_kek(SECRET, SALT)
enveloppe = creer_enveloppe_cle(
    SECRET, UMK, OWNER, 1, salt=SALT, wrap_nonce=KEY_WRAP_NONCE,
)
blob = creer_blob(
    PLAINTEXT.encode('utf-8'), UMK, OWNER, KIND,
    content_id=CONTENT_ID, key_version=1, cek=CEK,
    nonce=CONTENT_NONCE, wrap_nonce=CONTENT_WRAP_NONCE,
)

job_client_priv = X25519PrivateKey.from_private_bytes(bytes(range(0x10, 0x30)))
job_client_pub = job_client_priv.public_key().public_bytes_raw()
job_server_priv = X25519PrivateKey.from_private_bytes(bytes(range(0x40, 0x60)))
JOB_ID = '22222222-3333-4444-5555-666666666666'
JOB_NONCE = bytes(range(0xC0, 0xCC))
JOB_PLAINTEXT = 'Résultat IA confidentiel — job E2EE'
job_chiffre = chiffrer_pour_client(
    JOB_PLAINTEXT.encode('utf-8'), job_client_pub, JOB_ID,
    nonce=JOB_NONCE, server_private_key=job_server_priv,
)

assert ouvrir_enveloppe_cle(SECRET, enveloppe) == UMK
assert ouvrir_blob(blob, UMK).decode('utf-8') == PLAINTEXT

vectors = {
    'format': 'muhtasari-e2ee-vectors-v1',
    'note': 'Valeurs de test publiques — ne jamais utiliser en production.',
    'recovery_secret': SECRET,
    'recovery_secret_normalized': normaliser_secret(SECRET),
    'recovery_secret_formatted': formater_secret(SECRET),
    'kdf': {
        'name': 'argon2id', 'memory_kib': 65536, 'iterations': 3,
        'parallelism': 1, 'salt_b64': base64.b64encode(SALT).decode(),
    },
    'kek_hex': kek.hex(),
    'owner_public_id': OWNER,
    'key_version': 1,
    'umk_hex': UMK.hex(),
    'verifier_hash': hashlib.sha256(
        b'muhtasari-e2ee-verifier-v1|' + UMK).hexdigest(),
    'rotation_auth_b64': base64.b64encode(
        deriver_rotation_auth(UMK)).decode(),
    'rotation_verifier_hash': hashlib.sha256(
        deriver_rotation_auth(UMK)).hexdigest(),
    'key_envelope': enveloppe,
    'key_envelope_aad': f'{FORMAT_KEY}|{OWNER}|1',
    'job': {
        'job_id': JOB_ID,
        'client_private_key_hex': bytes(range(0x10, 0x30)).hex(),
        'client_public_key_b64': base64.b64encode(job_client_pub).decode(),
        'server_public_key_b64': job_chiffre['server_public_key'],
        'nonce_b64': job_chiffre['nonce'],
        'plaintext_utf8': JOB_PLAINTEXT,
        'ciphertext_b64': job_chiffre['ciphertext'],
    },
    'content': {
        'content_id': CONTENT_ID,
        'kind': KIND,
        'plaintext_utf8': PLAINTEXT,
        'cek_hex': CEK.hex(),
        'nonce_b64': base64.b64encode(CONTENT_NONCE).decode(),
        'wrap_nonce_b64': base64.b64encode(CONTENT_WRAP_NONCE).decode(),
        'aad': f'{FORMAT_CONTENT}|{CONTENT_ID}|{KIND}|1',
        'wrap_aad': f'{FORMAT_WRAP}|{CONTENT_ID}|{KIND}|1',
        'blob': blob,
    },
}

sortie = Path(__file__).resolve().parents[2] / 'test' / 'fixtures' / 'e2ee_vectors.json'
sortie.parent.mkdir(parents=True, exist_ok=True)
sortie.write_text(json.dumps(vectors, ensure_ascii=False, indent=2) + '\n',
                  encoding='utf-8')
print('Vecteurs écrits:', sortie)
