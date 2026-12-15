from django.db import migrations


def seed(apps, schema_editor):
    ReferralConfig = apps.get_model('payments', 'ReferralConfig')
    ReferralConfig.objects.get_or_create(defaults={'enabled': True})


class Migration(migrations.Migration):
    dependencies = [
        ('payments', '0017_referralconfig_service_referral_bonus_generations_and_more')
    ]
    operations = [migrations.RunPython(seed, migrations.RunPython.noop)]
