from django.urls import path
from . import views
from . import recovery_views
from . import e2ee_views

urlpatterns = [
    path('register/', views.register_view, name='register'),
    path('login/', views.login_view, name='login'),
    path('logout/', views.logout_view, name='logout'),
    path('token/refresh/', views.refresh_token_view, name='token_refresh'),
    path('profile/', views.profile_view, name='profile'),
    path('profile/update/', views.update_profile_view, name='update_profile'),
    path('profile-picture/<int:user_id>/', views.profile_picture_view, name='profile-picture'),
    path('user/', views.user_info_view, name='user_info'),
    
    # Récupération de mot de passe (Forgot Password)
    path('forgot-password/', views.forgot_password_view, name='forgot_password'),
    path('verify-reset-code/', views.verify_reset_code_view, name='verify_reset_code'),
    path('reset-password/', views.reset_password_view, name='reset_password'),
    
    # Modification de mot de passe (Settings)
    path('change-password/', views.change_password_view, name='change_password'),
    
    # Authentification OTP
    path('otp/request/', views.request_otp_view, name='request-otp'),
    path('otp/verify/', views.verify_otp_view, name='verify-otp'),
    path('profile/complete/', views.complete_profile_view, name='complete-profile'),

    # Suppression de compte
    path('delete-account/request-otp/', views.request_delete_otp_view, name='request-delete-otp'),
    path('delete-account/', views.delete_account_view, name='delete-account'),

    # Récupération de compte sur un nouveau téléphone
    path('recovery-code/', recovery_views.generate_recovery_code, name='recovery-code'),
    path('recovery-code/status/', recovery_views.recovery_code_status,
         name='recovery-code-status'),
    path('recovery/verify/', recovery_views.verify_recovery, name='recovery-verify'),
    path('recovery/request-otp/', recovery_views.recovery_request_otp,
         name='recovery-request-otp'),
    path('recovery/relink/', recovery_views.recovery_relink, name='recovery-relink'),

    # Enveloppe de clé E2EE (UMK emballée)
    path('e2ee/key/', e2ee_views.key_envelope, name='e2ee-key-envelope'),
    path('e2ee/key/rotate/', e2ee_views.rotate_key, name='e2ee-key-rotate'),

    # Blobs de contenus chiffrés E2EE
    path('e2ee/content/push/', e2ee_views.content_push,
         name='e2ee-content-push'),
    path('e2ee/content/pull/', e2ee_views.content_pull,
         name='e2ee-content-pull'),
    path('e2ee/content/<str:content_id>/', e2ee_views.content_detail,
         name='e2ee-content-detail'),
    path('e2ee/jobs/<str:job_id>/', e2ee_views.job_detail,
         name='e2ee-job-detail'),

    # Migration assistée des contenus personnels existants
    path('e2ee/migration/', e2ee_views.migration_report,
         name='e2ee-migration-report'),
    path('e2ee/migration/export/', e2ee_views.migration_export,
         name='e2ee-migration-export'),
    path('e2ee/migration/confirm/', e2ee_views.migration_confirm,
         name='e2ee-migration-confirm'),
    path('e2ee/migration/cancel/', e2ee_views.migration_cancel,
         name='e2ee-migration-cancel'),

    # Sauvegarde chiffrée (blob opaque)
    path('backup/', recovery_views.encrypted_backup, name='encrypted-backup'),

    # Demande pour devenir CP
    path('cp-request/', views.create_cp_request_view, name='cp-request-create'),
    path('cp-request/status/', views.get_cp_request_view, name='cp-request-status'),
]
