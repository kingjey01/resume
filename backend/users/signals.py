"""Invalidation ciblée du cache profil à chaque modification."""
from django.contrib.auth.models import User
from django.db.models.signals import post_delete, post_save
from django.dispatch import receiver

from .models import UserProfile
from .profile_cache import invalider_profil_cache


@receiver(post_save, sender=UserProfile)
def _invalider_profil_save(sender, instance, **kwargs):
    invalider_profil_cache(instance.user_id)


@receiver(post_delete, sender=UserProfile)
def _invalider_profil_delete(sender, instance, **kwargs):
    invalider_profil_cache(instance.user_id)


@receiver(post_save, sender=User)
def _invalider_user_save(sender, instance, **kwargs):
    invalider_profil_cache(instance.id)
