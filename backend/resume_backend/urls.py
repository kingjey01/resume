"""
URL configuration for resume_backend project.
"""
from django.contrib import admin
from django.contrib.auth import views as auth_views
from django.urls import path, include
from django.conf import settings
from django.conf.urls.static import static
from rest_framework import permissions
from drf_yasg.views import get_schema_view
from drf_yasg import openapi
from health_check import health_check
from security.views import app_version_view, resume_pricing_config_view
from analytics.views import AdminDashboardView, PresidentDashboardView

schema_view = get_schema_view(
   openapi.Info(
      title="Résumé+ API",
      default_version='v1',
      description="API pour l'application Résumé+",
      terms_of_service="https://www.google.com/policies/terms/",
      contact=openapi.Contact(email="contact@resumeplus.com"),
      license=openapi.License(name="BSD License"),
   ),
   public=True,
   permission_classes=(permissions.AllowAny,),
)

urlpatterns = [
    path('admin/', admin.site.urls),
    path('api/auth/', include('users.urls')),
    path('api/courses/', include('courses.urls')),
    path('api/', include('courses.urls')),  # Pour exposer summaries directement
    path('api/', include('payments.urls')),  # Services et abonnements directement sous /api/
    path('api/security/', include('security.urls')),
    path('api/notifications/', include('notifications.urls')),
    path('api/', include('analytics.urls')),  # Statistiques administrateur /api/admin/statistics/

    # Page web du dashboard administrateur (Statistiques).
    path('admin-dashboard/', AdminDashboardView.as_view(), name='admin-dashboard'),

    # Espace web autonome des présidents de CP (session Django).
    path(
        'president-login/',
        auth_views.LoginView.as_view(template_name='president_login.html'),
        name='president-login',
    ),
    path(
        'president-logout/',
        auth_views.LogoutView.as_view(next_page='president-login'),
        name='president-logout',
    ),
    path(
        'president-dashboard/',
        PresidentDashboardView.as_view(),
        name='president-dashboard',
    ),

    # Health check endpoint
    path('api/health/', health_check, name='health-check'),

    # Version de l'application mobile (public, pas d'auth requise)
    path('api/app-version/', app_version_view, name='app-version'),

    # Configuration prix minimum des résumés (public)
    path('api/resume-pricing-config/', resume_pricing_config_view, name='resume-pricing-config'),
    
    # Swagger documentation
    path('swagger<format>/', schema_view.without_ui(cache_timeout=0), name='schema-json'),
    path('swagger/', schema_view.with_ui('swagger', cache_timeout=0), name='schema-swagger-ui'),
    path('redoc/', schema_view.with_ui('redoc', cache_timeout=0), name='schema-redoc'),
]

# ── SILK — interface de diagnostic SQL (tâche 60) ───────────────────────────
# Réservée aux superusers par SILKY_PERMISSIONS. N'existe que si ENABLE_SILK.
if getattr(settings, 'ENABLE_SILK', False):
    urlpatterns += [path('silk/', include('silk.urls', namespace='silk'))]

if settings.DEBUG:
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)
    urlpatterns += static(settings.STATIC_URL, document_root=settings.STATIC_ROOT)
else:
    # Servir les fichiers media en production (temporaire)
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)
