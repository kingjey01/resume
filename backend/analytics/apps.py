from django.apps import AppConfig


class AnalyticsConfig(AppConfig):
    default_auto_field = 'django.db.models.BigAutoField'
    name = 'analytics'
    verbose_name = 'Statistiques métier et financières'

    def ready(self):
        import analytics.signals  # noqa: F401
