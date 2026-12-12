"""Attribue un identifiant public permanent aux profils existants."""
import secrets
import string

from django.db import migrations

ALPHABET = string.ascii_uppercase + string.digits


def generer(existants):
    while True:
        code = 'XS' + ''.join(secrets.choice(ALPHABET) for _ in range(4))
        if code not in existants:
            existants.add(code)
            return code


def backfill(apps, schema_editor):
    UserProfile = apps.get_model('users', 'UserProfile')
    profils = list(UserProfile.objects.filter(public_id__isnull=True))
    existants = set(
        UserProfile.objects.exclude(public_id__isnull=True)
        .values_list('public_id', flat=True)
    )
    for profil in profils:
        profil.public_id = generer(existants)
    if profils:
        UserProfile.objects.bulk_update(profils, ['public_id'], batch_size=500)


def reverse(apps, schema_editor):
    # Réversible sans danger : on retire seulement la valeur générée.
    apps.get_model('users', 'UserProfile').objects.update(public_id=None)


class Migration(migrations.Migration):

    dependencies = [
        ('users', '0015_userprofile_preferred_language_userprofile_public_id'),
    ]

    operations = [
        migrations.RunPython(backfill, reverse),
    ]
