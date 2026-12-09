# Le prix minimum des résumés passe de 300 à 500 CDF.
from decimal import Decimal

from django.db import migrations, models


def prix_minimum_500(apps, schema_editor):
    ResumePricingConfig = apps.get_model('security', 'ResumePricingConfig')
    ResumePricingConfig.objects.update(
        minimum_resume_price=Decimal('500.00')
    )


def prix_minimum_300(apps, schema_editor):
    ResumePricingConfig = apps.get_model('security', 'ResumePricingConfig')
    ResumePricingConfig.objects.update(
        minimum_resume_price=Decimal('300.00')
    )


class Migration(migrations.Migration):

    dependencies = [
        ('security', '0005_minimum_resume_price_300'),
    ]

    operations = [
        migrations.RunPython(prix_minimum_500, prix_minimum_300),
        migrations.AlterField(
            model_name='resumepricingconfig',
            name='minimum_resume_price',
            field=models.DecimalField(
                decimal_places=2,
                default=500.0,
                help_text='Seuil en Francs Congolais. En dessous, la création du résumé est refusée.',
                max_digits=10,
                verbose_name='Prix minimum (CDF)',
            ),
        ),
    ]
