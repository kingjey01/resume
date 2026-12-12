"""Purge conditionnelle des originaux migrés (dry-run par défaut)."""
import json

from django.core.management.base import BaseCommand, CommandError

from users.e2ee_purge import PurgeRefusee, purger_migres


class Command(BaseCommand):
    help = "Purge les textes en clair des migrations vérifiées (dry-run par défaut)."

    def add_arguments(self, parser):
        parser.add_argument('--confirmation', action='store_true',
                            help="Exécuter réellement la purge")
        parser.add_argument('--user-id', type=int, help="Limiter à un utilisateur")
        parser.add_argument('--execute', action='store_true',
                            help="Alias de --confirmation")

    def handle(self, *args, **options):
        confirmation = options['confirmation'] or options['execute']
        user = None
        if options.get('user_id'):
            from django.contrib.auth.models import User
            user = User.objects.filter(id=options['user_id']).first()
        try:
            rapport = purger_migres(
                user=user, confirmation=confirmation,
                dry_run=not confirmation,
            )
        except PurgeRefusee as exc:
            raise CommandError(str(exc))
        self.stdout.write(json.dumps(rapport, ensure_ascii=False, indent=2))
