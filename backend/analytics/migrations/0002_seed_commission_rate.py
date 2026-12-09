from decimal import Decimal

from django.db import migrations
from datetime import datetime

from django.utils import timezone


def seed(apps, schema_editor):
    CommissionRate = apps.get_model('analytics', 'CommissionRate')
    if not CommissionRate.objects.exists():
        CommissionRate.objects.create(
            effective_from=timezone.make_aware(
                datetime(2026, 1, 1),
                timezone.get_default_timezone(),
            ),
            cp_rate=Decimal('30.00'),
            president_rate=Decimal('10.00'),
            platform_rate=Decimal('60.00'),
        )


class Migration(migrations.Migration):
    dependencies = [
        ('analytics', '0001_initial'),
    ]

    operations = [
        migrations.RunPython(seed, migrations.RunPython.noop),
    ]
