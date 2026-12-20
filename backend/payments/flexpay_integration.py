import random
import string
import json
import requests
from django.conf import settings
from django.db import transaction
from django.db.models import Q
from django.http import JsonResponse
from django.views.decorators.csrf import csrf_exempt
from django.views.decorators.http import require_POST
from django.utils import timezone
from datetime import timedelta
from rest_framework import generics, permissions, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from .models import Service, Abonnement, Purchase
from .serializers import AbonnementSerializer
from .beneficiary import (
    BeneficiaryError,
    normaliser_numero_flexpay,
    normaliser_numero_paiement,
    resoudre_beneficiaire,
)
from courses.models import Summary


def get_random_string(length):
    """Génère une chaîne aléatoire de lettres minuscules"""
    letters = string.ascii_lowercase
    return ''.join(random.choice(letters) for i in range(length))


def _flexpay_configuration():
    """Retourne (url, token) depuis la configuration, jamais depuis le code.

    Le jeton FlexPay est un secret d'API : il doit être fourni par
    `FLEXPAY_API_TOKEN` (variable d'environnement / backend/.env).
    """
    url = getattr(
        settings,
        'FLEXPAY_API_URL',
        'https://corporateapi.flexpay.cd/api/rest/v1/paymentService',
    )
    token = (getattr(settings, 'FLEXPAY_API_TOKEN', '') or '').strip()
    return url, token


def _erreur_flexpay_non_configure():
    return Response(
        {'error': 'Le service de paiement n\'est pas configuré.'},
        status=status.HTTP_500_INTERNAL_SERVER_ERROR,
    )


def _check_duplicate_summary_purchase(user, summary):
    """
    Garde anti-doublon à l'initiation d'un achat de résumé.

    Règle métier : un résumé est « acheté » uniquement si une transaction
    validée existe. Une tentative échouée ne compte pas. Deux confirmations de
    succès sur deux lignes distinctes du même résumé ne doivent pas créer deux
    droits d'accès ni deux lignes « Résumés achetés ».

    Une tentative 'pending' n'est JAMAIS soldée en 'failed' ici : elle peut
    correspondre à un paiement réellement débité dont le callback manque. La
    réconciliation FlexPay (interrogation directe du statut) tranche, et
    l'utilisateur est invité à patienter plutôt qu'à payer une seconde fois.

    Retourne une chaîne d'erreur à renvoyer, ou None si l'initiation peut
    continuer.
    """
    if Purchase.objects.filter(
        user=user, summary=summary, status='completed'
    ).exists():
        return 'Vous avez déjà acheté ce résumé'

    if Purchase.objects.filter(
        user=user, summary=summary, status='pending'
    ).exists():
        return 'Un paiement pour ce résumé est déjà en cours de validation. Veuillez patienter.'

    return None


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def initiate_subscription_payment(request):
    """
    Initier le paiement d'un abonnement via FlexPay
    En mode DEBUG, simule le paiement directement
    """
    return _process_subscription_payment(request.user, request.data)


def _process_subscription_payment(user, data):
    """
    Logique principale de paiement d'abonnement — appelable depuis n'importe quelle vue.
    Prend l'objet User et un dict de données (service_id, phone_number, ...).
    Retourne une DRF Response.
    """
    try:
        print(f"🚀 Début _process_subscription_payment")
        print(f"📦 Données reçues: {data}")
        print(f"👤 Utilisateur: {user.username} (ID: {user.id})")

        service_id = data.get('service_id')
        phone_number_raw = data.get('phone_number')
        payment_method = str(data.get('payment_method') or 'mobile_money').lower()
        if payment_method not in ('mobile_money', 'card'):
            payment_method = 'mobile_money'
        is_card = payment_method == 'card'

        print(f"🔍 service_id: {service_id}")
        print(f"📱 phone_number présent: {bool(phone_number_raw)}")

        if not service_id:
            print("❌ ID du service manquant")
            return Response({'error': 'ID du service requis'}, status=status.HTTP_400_BAD_REQUEST)

        payer_phone = ''
        phone_number = ''
        if not is_card:
            if not phone_number_raw:
                print("❌ Numéro de téléphone manquant")
                return Response({'error': 'Numéro de téléphone requis'}, status=status.HTTP_400_BAD_REQUEST)
            phone_number = normaliser_numero_flexpay(phone_number_raw) or ''
            if not phone_number:
                return Response(
                    {'error': 'Numéro du payeur invalide. Formats acceptés : '
                              '0996816806, 996816806, 243996816806, +243996816806.'},
                    status=status.HTTP_400_BAD_REQUEST
                )
            payer_phone = '0' + phone_number[3:]

        try:
            service = Service.objects.get(id=service_id, is_active=True)
            print(f"✅ Service trouvé: {service.nom} - Prix: {service.price} - Devise: {service.currency}")
        except Service.DoesNotExist:
            print(f"❌ Service non trouvé pour ID: {service_id}")
            return Response({'error': 'Service non trouvé'}, status=status.HTTP_404_NOT_FOUND)

        # Bénéficiaire : le payeur lui-même, ou un autre étudiant actif résolu
        # en base (tâche 70). Le numéro envoyé n'identifie jamais directement
        # le compte.
        try:
            beneficiaire, profil_beneficiaire = resoudre_beneficiaire(
                user, data.get('beneficiary_phone')
            )
        except BeneficiaryError as exc:
            return Response(
                {'error': exc.message}, status=exc.status_code
            )

        beneficiary_phone = (
            profil_beneficiaire.phone
            if profil_beneficiaire and profil_beneficiaire.phone
            else payer_phone
        )

        if beneficiaire.id != user.id:
            # Payer un abonnement à quelqu'un qui l'a déjà actif n'a pas de
            # sens : on refuse AVANT d'envoyer la demande Mobile Money.
            if Abonnement.objects.filter(
                user=beneficiaire,
                service=service,
                status='active',
                date_fin__gt=timezone.now(),
            ).exists():
                return Response(
                    {'error': 'Le bénéficiaire a déjà un abonnement actif pour ce service.'},
                    status=status.HTTP_400_BAD_REQUEST
                )

            # Éviter deux paiements simultanés au même bénéficiaire. Une ligne
            # 'pending' n'est jamais soldée ici : elle peut correspondre à un
            # débit réel sans callback. La réconciliation FlexPay tranche.
            if Purchase.objects.filter(
                user=beneficiaire,
                service=service,
                status='pending',
            ).exists():
                return Response(
                    {'error': 'Un paiement pour ce bénéficiaire est déjà en cours de validation.'},
                    status=status.HTTP_400_BAD_REQUEST
                )

        # Format attendu par FlexPay (243XXXXXXXXX).
        print(f"📱 Numéro payeur normalisé FlexPay: {phone_number}")

        # Générer une référence unique
        reference = (f"{get_random_string(12)}" if is_card
                     else f"{get_random_string(8)}{phone_number}")
        print(f"🔗 Référence générée: {reference}")

        # Devise de paiement et conversion administrable (FC/USD).
        from .exchange import TauxIndisponible, convertir
        payment_currency = (
            data.get('payment_currency') or service.currency
        ).upper()
        try:
            montant_paye, taux = convertir(
                service.price, service.currency, payment_currency)
        except TauxIndisponible as exc:
            return Response({'error': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        exchange_rate = (
            taux if payment_currency != service.currency else None)

        # ===== MODE SIMULATION (DEBUG) =====
        if settings.DEBUG and not is_card:
            print(f"🧪 Mode simulation activé pour {service.nom}")
            paiement = Purchase.objects.create(
                user=beneficiaire,
                payer=user,
                payer_phone=payer_phone,
                beneficiary_phone=beneficiary_phone,
                summary=None,
                service=service,
                amount=montant_paye,
                service_amount=service.price,
                payment_currency=payment_currency,
                exchange_rate=exchange_rate,
                payment_method='mobile_money',
                status='completed',
                transaction_id=reference,
                completed_at=timezone.now(),
            )
            print(f"💳 Paiement simulé créé: ID {paiement.id}")

            date_debut = timezone.now()
            date_fin = service.get_date_fin(date_debut)
            print(f"📅 Abonnement: {date_debut.date()} → {date_fin.date()} ({service.duree_mois} mois)")

            existing_active = Abonnement.objects.filter(
                user=beneficiaire,
                service=service,
                status='active'
            ).exists()

            if not existing_active:
                abonnement = Abonnement.objects.create(
                    user=beneficiaire,
                    payer=user,
                    service=service,
                    date_debut=date_debut,
                    date_fin=date_fin,
                    status='active',
                    auto_renew=False,
                    progress=0
                )
                print(f"✅ Abonnement créé: ID {abonnement.id}")
            else:
                print("⚠️ Abonnement actif existant, non recréé")

            return Response({
                'success': True,
                'message': 'Paiement simulé avec succès (mode développement)',
                'reference': reference,
                'order_number': f'SIM-{reference[:8]}',
                'amount': str(montant_paye),
                'currency': payment_currency,
                'service_amount': str(service.price),
                'service_currency': service.currency,
                'exchange_rate': str(taux) if exchange_rate else None,
                'service': service.nom,
                'simulated': True,
                'debug': {
                    'mode': 'simulation',
                    'service_id': service_id,
                    'service_name': service.nom,
                    'payment_id': paiement.id,
                    'subscription_period': f"{date_debut} to {date_fin}"
                }
            })

        # ===== MODE PRODUCTION (FlexPay) =====
        print("🌐 Mode production - Appel à FlexPay")

        date_debut = timezone.now()
        date_fin = service.get_date_fin(date_debut)
        print(f"📅 Abonnement: {date_debut.date()} → {date_fin.date()} ({service.duree_mois} mois)")

        try:
            callback_urls = getattr(settings, 'URL_CALLBACK', ['https://resumecours.gestionhospitaliare.site'])
            cb_host = ('https://resumecours.gestionhospitaliare.site'
                       if 'https://resumecours.gestionhospitaliare.site' in callback_urls
                       else callback_urls[0])
            callback_url = f"{cb_host}/api/flexpay-callback/"
            print(f"🔗 URL de callback: {callback_url}")
        except Exception as e:
            print(f"⚠️ Erreur configuration URL_CALLBACK: {e}")
            callback_url = "https://resumecours.gestionhospitaliare.site/api/flexpay-callback/"

        flexpay_data = {
            "merchant": getattr(settings, 'FLEXPAY_MERCHANT', 'DJANGO'),
            "type": "2" if is_card else "1",
            "reference": reference,
            "amount": str(service.price),
            "currency": service.currency,
            "callback_url": callback_url,
        }
        if is_card:
            retour = getattr(settings, 'FLEXPAY_CARD_RETURN_URL',
                             'https://app.muhtasari.com/#/paiement')
            flexpay_data.update({
                'approve_url': f'{retour}/approuve',
                'cancel_url': f'{retour}/annule',
                'decline_url': f'{retour}/refuse',
            })
        else:
            flexpay_data['phone'] = phone_number

        print(f"📤 Données FlexPay: {flexpay_data}")

        url, flexpay_token = _flexpay_configuration()
        print(f'[FlexPay][init] ref={reference} endpoint={url} '
              f'type={flexpay_data.get("type")} method={payment_method} '
              f'amount={service.price} currency={service.currency} '
              f'token_present={bool(flexpay_token)} '
              f'keys={sorted(flexpay_data.keys())} '
              f'callback_url={callback_url}', flush=True)
        if not flexpay_token:
            print(f'[FlexPay][init] ref={reference} token_absent endpoint={url}',
                  flush=True)
            return _erreur_flexpay_non_configure()
        headers = {
            'Content-Type': 'application/json',
            'Authorization': f'Bearer {flexpay_token}',
        }

        try:
            print("🌐 Envoi requête à FlexPay...")
            response = requests.post(url, headers=headers, data=json.dumps(flexpay_data), timeout=30)
            response.raise_for_status()

            print(f"✅ Réponse FlexPay status: {response.status_code}")
            jsonRes = response.json()
            print(f"📄 Réponse FlexPay: {jsonRes}")
            print(f'[FlexPay][init] ref={reference} http={response.status_code} '
                  f'code={jsonRes.get("code")} '
                  f'message={str(jsonRes.get("message"))[:200]} '
                  f'orderNumber={jsonRes.get("orderNumber")} '
                  f'url_present={bool(jsonRes.get("url") or jsonRes.get("paymentUrl"))}',
                  flush=True)
            logger_fp = __import__('logging').getLogger(__name__)
            logger_fp.info(
                '[FlexPay][init] ref=%s type=1 amount=%s currency=%s '
                'endpoint=%s code=%s message=%s orderNumber=%s',
                reference, montant_paye, payment_currency, url,
                jsonRes.get('code'), jsonRes.get('message'),
                jsonRes.get('orderNumber'))

            if str(jsonRes.get("code")) == "0":
                paiement = Purchase.objects.create(
                    user=beneficiaire,
                    payer=user,
                    payer_phone=payer_phone,
                    beneficiary_phone=beneficiary_phone,
                    summary=None,
                    service=service,
                    amount=montant_paye,
                    service_amount=service.price,
                    payment_currency=payment_currency,
                    exchange_rate=exchange_rate,
                    payment_method=payment_method,
                    status='pending',
                    transaction_id=reference,
                    provider_order_number=(
                        jsonRes.get('orderNumber') or
                        jsonRes.get('order_number') or None
                    ),
                    provider_last_response=jsonRes,
                )
                print(f"💳 Paiement créé: ID {paiement.id}")

                reponse_sub = {
                    'success': True,
                    'message': jsonRes.get("message", "Paiement initié"),
                    'reference': reference,
                    'order_number': jsonRes.get('orderNumber'),
                    'amount': str(montant_paye),
                    'currency': payment_currency,
                    'service_amount': str(service.price),
                    'service_currency': service.currency,
                    'exchange_rate': str(taux) if exchange_rate else None,
                    'service': service.nom,
                    'payment_method': payment_method,
                }
                url_carte = jsonRes.get('url') or jsonRes.get('paymentUrl')
                if is_card and url_carte:
                    reponse_sub['payment_url'] = url_carte
                return Response({**reponse_sub, 'debug': {
                        'mode': 'production',
                        'service_id': service_id,
                        'service_name': service.nom,
                        'payment_id': paiement.id,
                        'flexpay_response': jsonRes
                    }
                })
            else:
                print(f"❌ Erreur FlexPay: {jsonRes}")
                return Response({
                    'success': False,
                    'error': jsonRes.get("message", "Erreur lors de l'initiation du paiement"),
                    'debug': {
                        'flexpay_code': jsonRes.get("code"),
                        'flexpay_message': jsonRes.get("message"),
                        'sent_data': flexpay_data
                    }
                }, status=status.HTTP_400_BAD_REQUEST)

        except requests.RequestException as e:
            print(f"❌ Erreur connexion FlexPay: {e}")
            import traceback
            print(f"📚 Traceback connexion: {traceback.format_exc()}")
            return Response({
                'success': False,
                'error': f'Erreur de connexion à FlexPay: {str(e)}',
                'debug': {
                    'exception_type': type(e).__name__,
                    'exception_message': str(e),
                    'url': url,
                    'timeout': 30
                }
            }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)

    except Exception as e:
        print(f"💥 Erreur générale dans _process_subscription_payment: {e}")
        import traceback
        print(f"📚 Traceback complet: {traceback.format_exc()}")
        return Response({
            'success': False,
            'error': f'Erreur serveur: {str(e)}',
            'debug': {
                'exception_type': type(e).__name__,
                'exception_message': str(e),
                'user_id': user.id if user else None,
                'traceback': traceback.format_exc()
            }
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


def _process_summary_purchase(user, data, summary):
    """
    Logique principale de paiement de résumé — appelable depuis n'importe quelle vue.
    Prend l'objet User, un dict de données et l'objet Summary déjà validé.
    Retourne une DRF Response.
    """
    import traceback
    try:
        phone_number_raw = data.get('phone_number')

        print(f"🚀 Début _process_summary_purchase — user={user.username}, summary={summary.titre}, prix={summary.prix}")

        if not phone_number_raw:
            return Response({'error': 'Numéro de téléphone requis'}, status=status.HTTP_400_BAD_REQUEST)

        # VALIDATION CÔTÉ SERVEUR : numéro du payeur.
        payer_phone = normaliser_numero_paiement(phone_number_raw)
        if not payer_phone:
            return Response(
                {'error': 'Numéro du payeur invalide.'},
                status=status.HTTP_400_BAD_REQUEST
            )

        # Bénéficiaire : payeur lui-même ou autre étudiant actif (tâche 70).
        try:
            beneficiaire, profil_beneficiaire = resoudre_beneficiaire(
                user, data.get('beneficiary_phone')
            )
        except BeneficiaryError as exc:
            return Response({'error': exc.message}, status=exc.status_code)

        beneficiary_phone = (
            profil_beneficiaire.phone
            if profil_beneficiaire and profil_beneficiaire.phone
            else payer_phone
        )

        # Garde anti-doublon : porte sur le BÉNÉFICIAIRE, jamais sur le payeur.
        duplicate_error = _check_duplicate_summary_purchase(beneficiaire, summary)
        if duplicate_error:
            message = duplicate_error
            if beneficiaire.id != user.id:
                message = 'Le bénéficiaire a déjà acheté ce résumé.'
            return Response({'error': message}, status=status.HTTP_400_BAD_REQUEST)

        # Format attendu par FlexPay (243XXXXXXXXX).
        phone_number = f"243{payer_phone[1:]}"
        print(f"📱 Numéro payeur normalisé: {payer_phone} → {phone_number}")

        reference = f"{get_random_string(8)}{phone_number}"
        print(f"🔗 Référence: {reference}")

        # ===== MODE SIMULATION (DEBUG) =====
        if settings.DEBUG:
            print(f"🧪 Mode simulation activé pour résumé {summary.titre}")
            paiement = Purchase.objects.create(
                user=beneficiaire,
                payer=user,
                payer_phone=payer_phone,
                beneficiary_phone=beneficiary_phone,
                summary=summary,
                amount=summary.prix,
                payment_method='mobile_money',
                status='completed',
                transaction_id=reference,
                completed_at=timezone.now(),
            )
            print(f"💳 Achat simulé créé: ID {paiement.id}")
            return Response({
                'success': True,
                'message': 'Paiement simulé avec succès (mode développement)',
                'reference': reference,
                'order_number': f'SIM-{reference[:8]}',
                'amount': str(summary.prix),
                'currency': 'CDF',
                'summary_title': summary.titre,
                'simulated': True,
            })

        # ===== MODE PRODUCTION (FlexPay) =====
        try:
            callback_urls = getattr(settings, 'URL_CALLBACK', ['https://resumecours.gestionhospitaliare.site'])
            callback_url = f"{callback_urls[0]}/api/flexpay-callback/"
        except Exception:
            callback_url = 'https://resumecours.gestionhospitaliare.site/api/flexpay-callback/'

        flexpay_data = {
            'merchant': 'DJANGO',
            'type': '1',
            'phone': phone_number,
            'reference': reference,
            'amount': str(summary.prix),
            'currency': 'CDF',
            'callbackUrl': callback_url,
        }

        print(f"📤 Données FlexPay: {flexpay_data}")

        url, flexpay_token = _flexpay_configuration()
        if not flexpay_token:
            return _erreur_flexpay_non_configure()
        headers = {
            'Content-Type': 'application/json',
            'Authorization': f'Bearer {flexpay_token}',
        }

        try:
            print("🌐 Envoi requête à FlexPay...")
            response = requests.post(url, headers=headers, data=json.dumps(flexpay_data), timeout=30)
            response.raise_for_status()

            jsonRes = response.json()
            print(f"📄 Réponse FlexPay: {jsonRes}")
            logger_fp = __import__('logging').getLogger(__name__)
            logger_fp.info(
                '[FlexPay][init] ref=%s type=1 amount=%s currency=%s '
                'endpoint=%s code=%s message=%s orderNumber=%s',
                reference, montant_paye, payment_currency, url,
                jsonRes.get('code'), jsonRes.get('message'),
                jsonRes.get('orderNumber'))

            if jsonRes.get('code') == '0':
                paiement = Purchase.objects.create(
                    user=beneficiaire,
                    payer=user,
                    payer_phone=payer_phone,
                    beneficiary_phone=beneficiary_phone,
                    summary=summary,
                    amount=summary.prix,
                    payment_method='mobile_money',
                    status='pending',
                    transaction_id=reference,
                    provider_order_number=(
                        jsonRes.get('orderNumber') or None
                    ),
                    provider_last_response=jsonRes,
                )
                print(f"💳 Achat créé en attente: ID {paiement.id}")
                return Response({
                    'success': True,
                    'message': jsonRes.get('message', 'Paiement initié'),
                    'reference': reference,
                    'order_number': jsonRes.get('orderNumber'),
                    'amount': str(summary.prix),
                    'currency': 'CDF',
                    'summary_title': summary.titre,
                })
            else:
                print(f"❌ Rejet FlexPay: {jsonRes}")
                return Response({
                    'success': False,
                    'error': jsonRes.get('message', 'Erreur lors de l\'initiation du paiement'),
                }, status=status.HTTP_400_BAD_REQUEST)

        except requests.RequestException as e:
            print(f"❌ Erreur connexion FlexPay: {e}")
            print(traceback.format_exc())
            return Response({
                'success': False,
                'error': f'Erreur de connexion au service de paiement: {str(e)}',
            }, status=status.HTTP_502_BAD_GATEWAY)

    except Exception as e:
        print(f"💥 Erreur générale dans _process_summary_purchase: {e}")
        print(traceback.format_exc())
        return Response({
            'success': False,
            'error': f'Erreur serveur: {str(e)}',
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def initiate_summary_purchase(request):
    """
    Initier l'achat d'un résumé via FlexPay (endpoint direct utilisé par le client Flutter)
    """
    import traceback
    try:
        summary_id = request.data.get('summary_id')
        phone_number = request.data.get('phone_number')

        print(f"🚀 initiate_summary_purchase — user={request.user.username}, summary_id={summary_id}")

        if not summary_id:
            return Response({'error': 'ID du résumé requis'}, status=status.HTTP_400_BAD_REQUEST)

        if not phone_number:
            return Response({'error': 'Numéro de téléphone requis'}, status=status.HTTP_400_BAD_REQUEST)

        try:
            summary = Summary.objects.get(id=summary_id)
            print(f"✅ Résumé trouvé: {summary.titre} — prix={summary.prix}, is_free={summary.is_free}")
        except Summary.DoesNotExist:
            return Response({'error': 'Résumé non trouvé'}, status=status.HTTP_404_NOT_FOUND)

        if summary.is_free or summary.prix <= 0:
            return Response({
                'error': 'Ce résumé est gratuit ou son prix n\'est pas configuré. Aucun paiement requis.'
            }, status=status.HTTP_400_BAD_REQUEST)

        # La garde anti-doublon est déléguée à `_process_summary_purchase`, qui
        # la vérifie sur le BÉNÉFICIAIRE (soi-même ou un autre étudiant).
        return _process_summary_purchase(request.user, request.data, summary)

    except Exception as e:
        print(f"💥 Erreur générale dans initiate_summary_purchase: {e}")
        print(traceback.format_exc())
        return Response({
            'success': False,
            'error': f'Erreur serveur: {str(e)}'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


def _activer_abonnement_apres_paiement(purchase):
    """Crée l'abonnement du BÉNÉFICIAIRE après un paiement confirmé.

    À appeler dans une transaction et après verrouillage de la ligne Purchase :
    deux callbacks simultanés sur la même référence ne peuvent pas créer deux
    abonnements.
    """
    if not (purchase.service_id and not purchase.summary_id):
        return None

    existing_active = Abonnement.objects.select_for_update().filter(
        user_id=purchase.user_id,
        service_id=purchase.service_id,
        status='active',
        date_fin__gt=timezone.now(),
    ).exists()
    if existing_active:
        return None

    date_debut = timezone.now()
    return Abonnement.objects.create(
        user_id=purchase.user_id,
        payer_id=purchase.payer_id or purchase.user_id,
        service_id=purchase.service_id,
        date_debut=date_debut,
        date_fin=purchase.service.get_date_fin(date_debut),
        status='active',
        auto_renew=False,
        progress=0,
    )


@csrf_exempt
@require_POST
def flexpay_callback(request):
    """
    Callback FlexPay pour confirmer les paiements
    """
    try:
        print(f"🔔 Callback FlexPay reçu - Méthode: {request.method}")
        print(f"📦 Headers: {dict(request.headers)}")
        
        raw_body = request.body.decode('utf-8')
        print(f"� Body brut reçu: {raw_body}")
        
        # Nettoyer le body si nécessaire
        cleaned_body = raw_body.strip()
        if cleaned_body.startswith('{\\'):
            cleaned_body = cleaned_body.replace('{\\', '{').replace('\\}', '}')
        
        print(f"📄 Body nettoyé: {cleaned_body}")
        
        try:
            data = json.loads(cleaned_body)
        except json.JSONDecodeError as e:
            print(f"❌ Erreur JSON même après nettoyage: {e}")
            # Essayer de parser manuellement si c'est un format spécial
            if 'code' in raw_body and 'reference' in raw_body:
                # Extraction manuelle simple
                import re
                code_match = re.search(r'"code"\s*:\s*"([^"]+)"', raw_body)
                ref_match = re.search(r'"reference"\s*:\s*"([^"]+)"', raw_body)
                
                data = {}
                if code_match:
                    data['code'] = code_match.group(1)
                if ref_match:
                    data['reference'] = ref_match.group(1)
                print(f"� Données extraites manuellement: {data}")
            else:
                raise e
        
        print(f"�📋 Données parsées: {data}")

        code = data.get('code')
        reference = data.get('reference')
        
        print(f"🔍 Code de réponse: {code}")
        print(f"🔍 Référence transaction: {reference}")

        if code == "0":
            print("✅ Callback FlexPay reçu - vérification obligatoire...")
            from .flexpay_reconciliation import verifier_purchase_flexpay
            import logging as _logging
            _log = _logging.getLogger(__name__)
            _log.info('FLEXPAY_CALLBACK_RECEIVED reference=%s orderNumber=%s code=%s amount=%s currency=%s channel=%s provider_reference=%s',
                      reference, data.get('orderNumber'), code, data.get('amount'),
                      data.get('currency'), data.get('channel'),
                      data.get('provider_reference'))
            try:
                order_cb = (data.get('orderNumber') or data.get('order_number')
                            or data.get('provider_reference'))
                purchase = Purchase.objects.filter(
                    Q(transaction_id=reference) |
                    Q(provider_order_number=reference) |
                    (Q(provider_order_number=order_cb) if order_cb else Q(pk=None))
                ).first()
                if purchase is None:
                    print(f'[FlexPay][callback] paiement introuvable ref={reference} order={order_cb}', flush=True)
                    _log.warning('FLEXPAY_CALLBACK_NOT_FOUND reference=%s orderNumber=%s', reference, order_cb)
                    return JsonResponse({'msg': 'Paiement non trouvé', 'id': '0'})
                print(f'[FlexPay][callback] trouvé purchase={purchase.id} '
                      f'merchant_ref={purchase.transaction_id} '
                      f'order={purchase.provider_order_number} '
                      f'callback_ref={reference}', flush=True)
                _log.info('FLEXPAY_CALLBACK_MATCHED purchase=%s user=%s merchant_ref=%s order=%s callback_ref=%s',
                          purchase.id, purchase.user_id, purchase.transaction_id,
                          purchase.provider_order_number, reference)
                if order_cb and not purchase.provider_order_number:
                    purchase.provider_order_number = str(order_cb)
                    purchase.save(update_fields=['provider_order_number'])
                infos_cb = {
                    k: data.get(k) for k in (
                        'code', 'reference', 'provider_reference',
                        'orderNumber', 'amount', 'amountCustomer', 'phone',
                        'currency', 'createdAt', 'channel')
                    if k in data
                }
                achat_existant = (purchase.provider_last_response or {})
                if not isinstance(achat_existant, dict):
                    achat_existant = {}
                achat_existant['callback'] = infos_cb
                purchase.provider_last_response = achat_existant
                purchase.save(update_fields=['provider_last_response'])
                _log.info(
                    '[FlexPay][callback] ref=%s order=%s code=%s amount=%s '
                    'currency=%s purchase=%s',
                    reference, purchase.provider_order_number, code,
                    data.get('amount'), data.get('currency'), purchase.id)

                if purchase.status == 'completed':
                    return JsonResponse({'msg': 'Paiement déjà confirmé', 'id': '1'})
                if purchase.status in ('failed', 'refunded'):
                    return JsonResponse({'msg': 'Transaction déjà terminée', 'id': '1'})
                resultat = verifier_purchase_flexpay(purchase.id)
                _log.info(
                    '[FlexPay][callback] verification purchase=%s result=%s',
                    purchase.id, resultat)
                _log.info('FLEXPAY_CALLBACK_VERIFY_RESULT purchase=%s order=%s result=%s',
                          purchase.id, purchase.provider_order_number, resultat)
                print(f'[FlexPay][callback] verification purchase={purchase.id} result={resultat}', flush=True)
                if resultat == 'completed':
                    return JsonResponse({'msg': 'Paiement confirmé avec succès', 'id': '1'})
                # Statut encore en attente / API momentanément indisponible :
                # programmer un suivi rapproché par Celery (ne dépend pas de
                # Beat, qui peut être en retard) pour confirmer dès que
                # FlexPay passe à status 0.
                if resultat not in ('failed',):
                    try:
                        from .tasks import suivi_paiement_flexpay_task
                        suivi_paiement_flexpay_task.apply_async(
                            args=[purchase.id], kwargs={'tentative': 1},
                            countdown=20)
                        print(f'[FlexPay][callback] suivi programmé purchase={purchase.id}',
                              flush=True)
                    except Exception as exc:
                        _log.warning('[FlexPay][callback] planification suivi impossible: %s',
                                     type(exc).__name__)
                return JsonResponse({
                    'msg': 'Notification reçue, vérification en cours',
                    'id': '1' if resultat != 'failed' else '0'})
            except Exception as e:
                _log.exception('[FlexPay][callback] erreur ref=%s type=%s',
                               reference, type(e).__name__)
                _log.error('FLEXPAY_CALLBACK_ERROR reference=%s type=%s', reference, type(e).__name__)
                return JsonResponse({'msg': 'Notification reçue', 'id': '1'})

        else:
            print(f"❌ Paiement échoué - Code: {code}")
            # Paiement échoué : aucune attribution.
            try:
                with transaction.atomic():
                    purchase = (
                        Purchase.objects.select_for_update()
                        .filter(Q(transaction_id=reference) |
                                Q(provider_order_number=reference) |
                                (Q(provider_order_number=data.get('orderNumber'))
                                 if data.get('orderNumber') else Q(pk=None)),
                                status='pending').first()
                    )
                    if purchase is None:
                        raise Purchase.DoesNotExist()
                    purchase.status = 'failed'
                    purchase.last_checked_at = timezone.now()
                    purchase.next_check_at = None
                    purchase.needs_review = False
                    purchase.reconciliation_note = (
                        f'Échec signalé par callback FlexPay (code {code}).'
                    )
                    purchase.save(update_fields=[
                        'status', 'last_checked_at', 'next_check_at',
                        'needs_review', 'reconciliation_note',
                    ])
                    print(f"💥 Achat {purchase.id} marqué comme échoué")
            except Purchase.DoesNotExist:
                print(f"⚠️ Achat non trouvé (ou déjà traité) pour la référence: {reference}")

            response_data = {'msg': f'Paiement échoué - Code: {code}', 'id': '0'}
            print(f"📤 Réponse échec envoyée: {response_data}")
            return JsonResponse(response_data)

    except Exception as e:
        print(f"❌ Erreur générale lors du traitement du callback: {e}")
        print(f"📄 Body reçu: {request.body}")
        return JsonResponse({'msg': f'Erreur lors du traitement: {str(e)}', 'id': '0'})


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def create_subscription_after_payment(request):
    """
    Créer un abonnement après confirmation de paiement (appelée après callback réussi)
    """
    transaction_id = request.data.get('transaction_id')
    service_id = request.data.get('service_id')

    if not transaction_id or not service_id:
        return Response({'error': 'Transaction ID et Service ID requis'},
                       status=status.HTTP_400_BAD_REQUEST)

    try:
        with transaction.atomic():
            # `user=request.user` : seul le BÉNÉFICIAIRE peut se voir créer
            # l'abonnement. Pour un cadeau, le payeur n'a pas cette ligne à
            # son nom et le callback a déjà créé l'abonnement.
            purchase = (
                Purchase.objects.select_for_update()
                .get(
                    transaction_id=transaction_id,
                    user=request.user,
                    status='completed'
                )
            )
            service = Service.objects.get(id=service_id)

            # Vérifier si l'utilisateur a déjà un abonnement actif
            existing_active = Abonnement.objects.select_for_update().filter(
                user=request.user,
                service=service,
                status='active'
            ).exists()

            if existing_active:
                return Response({'error': 'Vous avez déjà un abonnement actif pour ce service'},
                               status=status.HTTP_400_BAD_REQUEST)

            # Calculer les dates via le modèle (centralisé)
            date_debut = timezone.now()
            date_fin = service.get_date_fin(date_debut)

            # Créer l'abonnement au nom du bénéficiaire, en conservant le payeur.
            abonnement = Abonnement.objects.create(
                user=request.user,
                payer=purchase.payer or purchase.user,
                service=service,
                date_debut=date_debut,
                date_fin=date_fin,
                status='active',
                auto_renew=False,
                progress=0
            )

        serializer = AbonnementSerializer(abonnement)
        return Response(serializer.data, status=status.HTTP_201_CREATED)

    except Purchase.DoesNotExist:
        return Response({'error': 'Paiement non trouvé ou non confirmé'},
                       status=status.HTTP_404_NOT_FOUND)
    except Service.DoesNotExist:
        return Response({'error': 'Service non trouvé'},
                       status=status.HTTP_404_NOT_FOUND)
