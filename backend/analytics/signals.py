"""Invalidation du cache financier CP après une vente ou un remboursement."""
from django.db.models.signals import post_save
from django.dispatch import receiver

from payments.models import Purchase

from .cp_financial import invalidate_cp_finance_cache


@receiver(post_save, sender=Purchase)
def invalidate_cp_finance_on_purchase(sender, instance, **kwargs):
    if not instance.summary_id:
        return
    if instance.status not in ('completed', 'refunded'):
        return
    try:
        summary = instance.summary
        cp_id = summary.author_user_id if summary else None
    except Exception:
        cp_id = None
    if cp_id:
        invalidate_cp_finance_cache(cp_id)
