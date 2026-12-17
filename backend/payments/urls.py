from django.urls import path
from . import apple_views, views
from .flexpay_integration import (
    initiate_subscription_payment,
    initiate_summary_purchase,
    flexpay_callback,
    create_subscription_after_payment
)

from . import hours_views

urlpatterns = [
    path('hour-packs/', hours_views.hour_packs_view, name='hour-packs'),
    path('hour-packs/<int:pack_id>/purchase/', hours_views.purchase_hour_pack_view, name='hour-pack-purchase'),
    path('hour-wallet/', hours_views.hour_wallet_view, name='hour-wallet'),
    path('hour-wallet/history/', hours_views.hour_history_view, name='hour-wallet-history'),
    # Tâche 70 — vérification du bénéficiaire « Payer pour un autre ».
    path('beneficiary/verify/', views.verify_beneficiary, name='verify-beneficiary'),

    # Tâche 71 — Apple In-App Purchase.
    path('apple/products/', apple_views.apple_products_view, name='apple-products'),
    path('apple/verify/', apple_views.apple_verify_view, name='apple-verify'),
    path('apple/notifications/', apple_views.apple_notifications_view, name='apple-notifications'),

    path('summary-quota/', views.summary_quota_view, name='summary-quota'),
    path('purchases/', views.PurchaseListCreateView.as_view(), name='purchase-list-create'),
    path('purchases/<int:pk>/', views.PurchaseDetailView.as_view(), name='purchase-detail'),
    path('purchases/<int:purchase_id>/complete/', views.complete_purchase, name='complete-purchase'),
    path('purchases/initiate/', views.initiate_purchase, name='initiate-purchase'),
    path('purchases/check-status/<str:transaction_ref>/', views.check_purchase_status, name='check-purchase-status'),
    path('simulate-payment/', views.simulate_payment, name='simulate-payment'),

    # Services endpoints
    path('services/', views.ServiceListCreateView.as_view(), name='service-list-create'),
    path('services/<int:pk>/', views.ServiceDetailView.as_view(), name='service-detail'),

    # Abonnements endpoints
    path('abonnements/', views.AbonnementListCreateView.as_view(), name='abonnement-list-create'),
    path('abonnements/<int:pk>/', views.AbonnementDetailView.as_view(), name='abonnement-detail'),
    path('abonnements/check-status/', views.check_subscription_status, name='check-subscription-status'),
    path('abonnements/initiate-payment/', views.initiate_subscription_payment_view, name='initiate-subscription-payment-view'),

    # FlexPay Integration
    path('initiate-subscription-payment/', initiate_subscription_payment, name='initiate-subscription-payment'),
    path('initiate-summary-purchase/', initiate_summary_purchase, name='initiate-summary-purchase'),
    path('create-subscription-after-payment/', create_subscription_after_payment, name='create-subscription-after-payment'),
    path('flexpay-callback/', flexpay_callback, name='flexpay-callback'),
]
