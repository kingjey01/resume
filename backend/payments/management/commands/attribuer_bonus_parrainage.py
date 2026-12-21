"""Rattrape les bonus de parrainage dus aux filleuls déjà éligibles."""
from django.core.management.base import BaseCommand

from payments.hours import verifier_bonus_parrainage_heures
from payments.models import ReferralPurchaseBonus
from users.models import UserProfile


class Command(BaseCommand):
    help = ("Vérifie tous les filleuls ayant un parrain et attribue le bonus "
            "d'heures si leurs achats confirmés atteignent le seuil.")

    def handle(self, *args, **options):
        attribues, deja, non_eligibles = 0, 0, 0
        for profil in UserProfile.objects.exclude(
                referred_by__isnull=True).select_related('user'):
            if ReferralPurchaseBonus.objects.filter(
                    filleul=profil.user).exists():
                deja += 1
                continue
            avant = ReferralPurchaseBonus.objects.count()
            verifier_bonus_parrainage_heures(profil.user)
            if ReferralPurchaseBonus.objects.count() > avant:
                attribues += 1
                self.stdout.write(self.style.SUCCESS(
                    f"Bonus attribué au parrain user {profil.referred_by.user_id} "
                    f"pour filleul user {profil.user_id}"))
            else:
                non_eligibles += 1
        self.stdout.write(
            f"Terminé : {attribues} attribué(s), {deja} déjà attribué(s), "
            f"{non_eligibles} non éligible(s).")
