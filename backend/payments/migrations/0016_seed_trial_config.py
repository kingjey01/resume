from django.db import migrations


def seed(apps, schema_editor):
    TrialConfig = apps.get_model('payments', 'TrialConfig')
    TrialConfig.objects.get_or_create(
        defaults={'enabled': True, 'duration_days': 3,
                  'daily_limit': 2, 'total_limit': 6},
    )


class Migration(migrations.Migration):
    dependencies = [('payments', '0015_trialconfig_usertrial')]
    operations = [migrations.RunPython(seed, migrations.RunPython.noop)]
