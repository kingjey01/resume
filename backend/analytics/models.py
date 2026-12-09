"""Configuration des commissions, mandats de présidents et paiements."""
from datetime import date
from decimal import Decimal

from django.contrib.auth.models import User
from django.core.exceptions import ValidationError
from django.db import models
from django.utils import timezone

from courses.models import Universite


class CommissionRate(models.Model):
    """Barème historisé. Une nouvelle ligne remplace les ventes futures.

    Les lignes existantes ne doivent pas être modifiées : l'administration
    ajoute un nouveau barème avec une date d'effet. Chaque vente utilise le
    barème actif à sa date de confirmation.
    """

    effective_from = models.DateTimeField(
        default=timezone.now,
        verbose_name="Date d'effet",
    )
    cp_rate = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('30.00'),
        verbose_name='Part CP (%)',
    )
    president_rate = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('10.00'),
        verbose_name='Part président CP (%)',
    )
    platform_rate = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('60.00'),
        verbose_name='Part plateforme (%)',
    )
    created_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='commission_rates_created',
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = 'Barème de commission'
        verbose_name_plural = 'Barèmes de commission'
        ordering = ['-effective_from', '-id']

    def clean(self):
        total = (self.cp_rate or 0) + (self.president_rate or 0) + (self.platform_rate or 0)
        if total != Decimal('100.00'):
            raise ValidationError(
                'La somme des trois taux doit être exactement égale à 100 %.'
            )
        if min(self.cp_rate or 0, self.president_rate or 0,
               self.platform_rate or 0) < 0:
            raise ValidationError('Les taux ne peuvent pas être négatifs.')

    def __str__(self):
        return (
            f"{self.effective_from:%d/%m/%Y} — CP {self.cp_rate} %, "
            f"président {self.president_rate} %, plateforme {self.platform_rate} %"
        )


class PresidentMandate(models.Model):
    """Mandat d'un président des CP pour une université et une année académique."""

    president = models.ForeignKey(
        User, on_delete=models.PROTECT, related_name='president_mandates',
    )
    universite = models.ForeignKey(
        Universite, on_delete=models.PROTECT, related_name='president_mandates',
    )
    academic_year = models.CharField(max_length=20, verbose_name='Année académique')
    start_date = models.DateField(verbose_name='Début du mandat')
    end_date = models.DateField(null=True, blank=True, verbose_name='Fin du mandat')
    created_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='president_mandates_created',
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = 'Mandat de président'
        verbose_name_plural = 'Mandats de présidents'
        ordering = ['-start_date', '-id']
        indexes = [
            models.Index(fields=['universite', 'start_date', 'end_date'],
                         name='president_mandate_period_idx'),
            models.Index(fields=['president', 'start_date'],
                         name='president_user_period_idx'),
        ]

    def clean(self):
        if self.end_date and self.end_date < self.start_date:
            raise ValidationError('La fin du mandat doit suivre son début.')
        if self.universite_id and self.start_date:
            overlapping = PresidentMandate.objects.filter(
                universite_id=self.universite_id,
                start_date__lte=self.end_date or date.max,
            ).exclude(pk=self.pk)
            overlapping = overlapping.filter(
                models.Q(end_date__isnull=True) |
                models.Q(end_date__gte=self.start_date)
            )
            if overlapping.exists():
                raise ValidationError(
                    'Un mandat chevauche déjà une période pour cette université.'
                )

    def __str__(self):
        return f"{self.president} — {self.universite} — {self.academic_year}"


class CommissionPayment(models.Model):
    """Paiement de commission enregistré par l'administration.

    Un paiement non confirmé n'est jamais compté dans les montants payés.
    """

    BENEFICIARY_CP = 'cp'
    BENEFICIARY_PRESIDENT = 'president'
    TYPE_CHOICES = [
        (BENEFICIARY_CP, 'Chef de Promotion'),
        (BENEFICIARY_PRESIDENT, 'Président des CP'),
    ]

    beneficiary_type = models.CharField(
        max_length=20, choices=TYPE_CHOICES,
        verbose_name='Type de bénéficiaire',
    )
    user = models.ForeignKey(
        User, on_delete=models.PROTECT, related_name='commission_payments',
        verbose_name='Bénéficiaire',
    )
    universite = models.ForeignKey(
        Universite, on_delete=models.PROTECT, null=True, blank=True,
        related_name='commission_payments',
        verbose_name='Université (président)',
    )
    period_start = models.DateField(verbose_name='Début de période')
    period_end = models.DateField(verbose_name='Fin de période')
    amount = models.DecimalField(
        max_digits=12, decimal_places=2, verbose_name='Montant payé (CDF)',
    )
    reference = models.CharField(
        max_length=120, unique=True, null=True, blank=True,
        verbose_name='Référence de paiement',
    )
    notes = models.TextField(blank=True, default='', verbose_name='Note')
    confirmed_at = models.DateTimeField(
        null=True, blank=True, verbose_name='Confirmé le',
        help_text="Un paiement non confirmé n'est pas compté.",
    )
    created_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='commission_payments_created',
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = 'Paiement de commission'
        verbose_name_plural = 'Paiements de commission'
        ordering = ['-confirmed_at', '-created_at']
        indexes = [
            models.Index(fields=['user', 'confirmed_at'],
                         name='commission_pay_user_idx'),
            models.Index(fields=['beneficiary_type', 'universite', 'confirmed_at'],
                         name='commission_pay_type_idx'),
        ]

    def clean(self):
        if self.amount is None or self.amount <= 0:
            raise ValidationError('Le montant doit être strictement positif.')
        if self.period_end < self.period_start:
            raise ValidationError('La fin de période doit suivre le début.')
        if self.beneficiary_type == self.BENEFICIARY_PRESIDENT and not self.universite_id:
            raise ValidationError("L'université du président est requise.")

    def __str__(self):
        return f"{self.get_beneficiary_type_display()} — {self.user} — {self.amount} CDF"


class Expense(models.Model):
    """Charge enregistrée par l'administration, avec date et catégorie."""
    CATEGORY_CHOICES = [
        ('salaries', 'Salaires et commissions'),
        ('infrastructure', 'Infrastructure et hébergement'),
        ('marketing', 'Marketing et communication'),
        ('payment_fees', 'Frais de paiement'),
        ('tools', 'Outils et logiciels'),
        ('other', 'Autre'),
    ]

    category = models.CharField(
        max_length=30, choices=CATEGORY_CHOICES,
        verbose_name='Catégorie',
    )
    label = models.CharField(max_length=200, verbose_name='Libellé')
    amount = models.DecimalField(
        max_digits=12, decimal_places=2, verbose_name='Montant (CDF)',
    )
    spent_on = models.DateField(verbose_name='Date de la charge')
    note = models.TextField(blank=True, default='', verbose_name='Note')
    created_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='expenses_created',
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = 'Charge'
        verbose_name_plural = 'Charges'
        ordering = ['-spent_on', '-id']
        indexes = [
            models.Index(fields=['spent_on'], name='expense_spent_on_idx'),
            models.Index(fields=['category', 'spent_on'],
                         name='expense_category_date_idx'),
        ]

    def clean(self):
        if self.amount is None or self.amount <= 0:
            raise ValidationError('Le montant doit être strictement positif.')

    def __str__(self):
        return f"{self.get_category_display()} — {self.label} — {self.amount} CDF"
