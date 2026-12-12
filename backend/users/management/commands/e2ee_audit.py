"""Commande d'audit E2EE (lecture seule)."""
import json

from django.core.management.base import BaseCommand

from users.e2ee_audit import inventaire, rechercher_valeur


class Command(BaseCommand):
    help = "Inventaire E2EE et recherche de texte en clair (lecture seule)."

    def add_arguments(self, parser):
        parser.add_argument('--valeur', help="Texte à rechercher (non journalisé)")
        parser.add_argument('--user-id', type=int, help="Limiter à un utilisateur")

    def handle(self, *args, **options):
        user = None
        if options.get('user_id'):
            from django.contrib.auth.models import User
            user = User.objects.filter(id=options['user_id']).first()

        rapport = inventaire(user)
        if options.get('valeur'):
            rapport['occurrences'] = rechercher_valeur(
                options['valeur'], user)
        self.stdout.write(json.dumps(rapport, ensure_ascii=False, indent=2))
