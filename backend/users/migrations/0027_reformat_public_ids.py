import secrets

from django.db import migrations


def reformater(apps, schema_editor):
    UserProfile = apps.get_model('users', 'UserProfile')
    alphabet = '0123456789ABCDEFGHJKLMNPQRSTUVWXYZ'
    existants = set(
        UserProfile.objects.exclude(public_id__isnull=True)
        .values_list('public_id', flat=True)
    )
    for profile in UserProfile.objects.all().order_by('id'):
        code = profile.public_id or ''
        # Les anciens identifiants XSxxxx (ou vides) sont remplacés par le
        # nouveau format court ; les identifiants déjà au nouveau format
        # sont conservés.
        if code and not code.startswith('XS') and len(code) == 5:
            continue
        for _ in range(500):
            nouveau = ''.join(secrets.choice(alphabet) for _ in range(5))
            if nouveau not in existants:
                break
        existants.discard(code)
        existants.add(nouveau)
        profile.public_id = nouveau
        profile.save(update_fields=['public_id'])


class Migration(migrations.Migration):
    dependencies = [('users', '0026_userprofile_referral_locked_and_more')]
    operations = [migrations.RunPython(reformater, migrations.RunPython.noop)]
