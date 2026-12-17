from django.db import migrations

FORFAITS = [
    ('Forfait 1 heure', 60),
    ('Forfait 2 heures', 120),
    ('Forfait 3 heures', 180),
    ('Forfait 4 heures', 240),
    ('Forfait 5 heures', 300),
    ('Forfait 10 heures', 600),
]


def creer_forfaits(apps, schema_editor):
    """Crée les forfaits de test sans prix fictif : inactifs jusqu'à ce que
    l'administrateur renseigne un prix réel puis les active. Idempotent par nom
    (clé métier stable) et ne touche pas aux autres forfaits."""
    HourPack = apps.get_model('payments', 'HourPack')
    for ordre, (nom, minutes) in enumerate(FORFAITS, start=1):
        HourPack.objects.get_or_create(
            nom=nom,
            defaults={
                'description': 'Forfait de test — renseignez le prix dans '
                               "l'administration puis activez-le.",
                'minutes': minutes,
                'price': 0,
                'currency': 'CDF',
                'is_active': False,
                'is_promo': False,
                'display_order': ordre,
            },
        )


def supprimer_forfaits(apps, schema_editor):
    HourPack = apps.get_model('payments', 'HourPack')
    HourPack.objects.filter(nom__in=[n for n, _ in FORFAITS]).delete()


class Migration(migrations.Migration):
    dependencies = [
        ('payments', '0019_hour_credits_wallet'),
    ]
    operations = [
        migrations.RunPython(creer_forfaits, supprimer_forfaits),
    ]
