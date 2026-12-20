from rest_framework import serializers
from .models import Purchase, Service, Abonnement
from courses.models import Summary


class PurchaseSerializer(serializers.ModelSerializer):
    summary_title = serializers.CharField(source='summary.titre', read_only=True, default=None)
    user_username = serializers.CharField(source='user.username', read_only=True)
    service_name = serializers.CharField(source='service.nom', read_only=True, default=None)
    purchase_type = serializers.SerializerMethodField()
    payment_state = serializers.SerializerMethodField()
    title = serializers.SerializerMethodField()
    order_number = serializers.CharField(source='provider_order_number', read_only=True, allow_null=True)

    class Meta:
        model = Purchase
        fields = ['id', 'user', 'user_username', 'summary', 'summary_title',
                 'service', 'service_name', 'purchase_type', 'title',
                 'hour_pack', 'hour_pack_name', 'hour_pack_minutes',
                 'hour_pack_seconds', 'order_number',
                 'amount', 'service_amount', 'payment_currency',
                 'exchange_rate', 'payment_method', 'status',
                 'payment_state',
                 'transaction_id', 'created_at', 'completed_at']
        read_only_fields = ['user', 'transaction_id', 'completed_at']

    def get_purchase_type(self, obj):
        if obj.summary_id:
            return 'summary'
        elif obj.service_id:
            return 'subscription'
        elif obj.hour_pack_id or obj.hour_pack_name:
            return 'hour_pack'
        return 'unknown'

    def get_payment_state(self, obj):
        if obj.status == 'completed':
            return 'success'
        if obj.status == 'failed':
            return 'failed'
        if obj.status == 'refunded':
            return 'cancelled'
        if getattr(obj, 'needs_review', False):
            return 'verification_unavailable'
        return 'pending'

    def get_title(self, obj):
        if obj.hour_pack_name:
            return obj.hour_pack_name
        if obj.summary_id and getattr(obj.summary, 'titre', None):
            return obj.summary.titre
        if obj.service_id and getattr(obj.service, 'nom', None):
            return f"Abonnement : {obj.service.nom}"
        return 'Paiement'


class CreatePurchaseSerializer(serializers.ModelSerializer):
    class Meta:
        model = Purchase
        fields = ['summary', 'payment_method']
    
    def create(self, validated_data):
        user = self.context['request'].user
        summary = validated_data['summary']
        
        # Set amount from summary price
        validated_data['amount'] = summary.prix
        validated_data['user'] = user
        
        # Generate transaction ID
        import uuid
        validated_data['transaction_id'] = str(uuid.uuid4())
        
        return super().create(validated_data)


class ServiceSerializer(serializers.ModelSerializer):
    class Meta:
        model = Service
        fields = ['id', 'nom', 'description', 'type', 'price', 'currency',
                 'duree_mois', 'features', 'is_active', 'created_at',
                 'allow_summary_generation', 'allow_qcm_generation',
                 'quota_resumes_mensuel', 'plafond_resumes_journalier',
                 'quota_qcm_mensuel', 'plafond_qcm_journalier']
        read_only_fields = ['created_at']


class AbonnementSerializer(serializers.ModelSerializer):
    service_name = serializers.CharField(source='service.nom', read_only=True)
    user_username = serializers.CharField(source='user.username', read_only=True)
    progress_percentage = serializers.SerializerMethodField()
    quota_info = serializers.SerializerMethodField()
    summary_quota_info = serializers.SerializerMethodField()
    montant = serializers.DecimalField(source='service.price', max_digits=10, decimal_places=2, read_only=True)
    devise = serializers.CharField(source='service.currency', read_only=True)

    class Meta:
        model = Abonnement
        fields = ['id', 'user', 'user_username', 'service', 'service_name',
                 'date_debut', 'date_fin', 'status', 'auto_renew', 'progress',
                 'progress_percentage', 'montant', 'devise', 'created_at',
                 'allow_summary_generation', 'allow_qcm_generation',
                 'quota_resumes_mensuel', 'plafond_resumes_journalier',
                 'quota_resumes_consomme',
                 'quota_qcm_mensuel', 'plafond_qcm_journalier',
                 'quota_qcm_consomme', 'quota_info', 'summary_quota_info']
        # Le quota est figé depuis le Service à la création : un client ne peut
        # ni le fixer ni le modifier lui-même (tâche 57).
        read_only_fields = ['user', 'created_at', 'date_debut', 'date_fin', 'status',
                            'quota_resumes_mensuel',
                            'plafond_resumes_journalier',
                            'quota_resumes_consomme',
                            'quota_qcm_mensuel', 'plafond_qcm_journalier',
                            'quota_qcm_consomme', 'quota_info',
                            'summary_quota_info']

    def get_progress_percentage(self, obj):
        """Calcule le pourcentage de progression de l'abonnement"""
        if obj.progress and obj.progress > 0:
            return min(obj.progress, 100)
        return 0

    def get_quota_info(self, obj):
        """Instantané du quota QCM (compteurs serveur, lecture seule)."""
        from courses.qcm_quota import quota_snapshot
        return quota_snapshot(obj)

    def get_summary_quota_info(self, obj):
        from courses.summary_quota import quota_snapshot
        return quota_snapshot(obj.user)
