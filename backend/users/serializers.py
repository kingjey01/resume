from rest_framework import serializers
from django.contrib.auth.models import User
from django.contrib.auth import authenticate
from rest_framework_simplejwt.tokens import RefreshToken
from rest_framework_simplejwt.serializers import TokenRefreshSerializer
from rest_framework_simplejwt.exceptions import TokenError
from .models import UserProfile, CPRequest
from courses.models import Universite, Promotion, Filiere


class UserProfileSerializer(serializers.ModelSerializer):
    universite = serializers.PrimaryKeyRelatedField(queryset=Universite.objects.all(), required=False, allow_null=True)
    promotion = serializers.PrimaryKeyRelatedField(queryset=Promotion.objects.all(), required=False, allow_null=True)
    filiere = serializers.PrimaryKeyRelatedField(queryset=Filiere.objects.all(), required=False, allow_null=True)
    has_active_subscription = serializers.BooleanField(read_only=True)
    trial = serializers.SerializerMethodField()
    referral_code = serializers.CharField(source='public_id', read_only=True)
    referred_by_code = serializers.SerializerMethodField()
    profile_picture = serializers.SerializerMethodField()

    def get_profile_picture(self, obj):
        """URL absolue de la photo, toujours en HTTPS pour les clients PWA.

        Sans cela, derrière le reverse proxy Apache, `build_absolute_uri`
        pouvait renvoyer `http://...` : le navigateur en HTTPS bloquait l'image
        (contenu mixte) sans aucune erreur visible, et la photo semblait
        avoir disparu."""
        if not obj.profile_picture:
            return None
        # URL servie par l'API Django (CORS autorisé pour la PWA/CanvasKit)
        # au lieu de /media/ : le navigateur bloquait l'image cross-origin
        # sans en-tête Access-Control-Allow-Origin, donc elle ne s'affichait
        # jamais côté Flutter Web.
        try:
            from django.urls import reverse
            chemin = reverse('profile-picture', args=[obj.user_id])
        except Exception:
            try:
                chemin = obj.profile_picture.url
            except Exception:
                return None
        request = self.context.get('request')
        if request is None:
            return chemin
        try:
            absolue = request.build_absolute_uri(chemin)
        except Exception:
            absolue = chemin
        if absolue.startswith('http://'):
            from django.conf import settings as _settings
            host_prod = 'resumecours.gestionhospitaliare.site' in absolue
            if (not _settings.DEBUG or host_prod or
                    request.META.get('HTTP_X_FORWARDED_PROTO') == 'https'):
                absolue = 'https://' + absolue[len('http://'):]
        return absolue

    def get_referred_by_code(self, obj):
        parrain = obj.referred_by
        return parrain.public_id if parrain is not None else None

    def get_trial(self, obj):
        try:
            from payments.trials import essai_snapshot
            return essai_snapshot(obj.user)
        except Exception:
            return None
    
    class Meta:
        model = UserProfile
        fields = ['groupe', 'cp_onboarding_completed', 'phone', 'profile_picture', 'universite', 'promotion', 'filiere', 'academic_year', 'profile_update_required', 'public_id', 'preferred_language', 'points', 'has_active_subscription', 'trial', 'universite_libre', 'filiere_libre', 'promotion_libre', 'referral_code', 'referred_by_code', 'summary_bonus_credits']


class UserSerializer(serializers.ModelSerializer):
    profile = UserProfileSerializer(read_only=True)
    
    class Meta:
        model = User
        fields = ['id', 'username', 'email', 'first_name', 'last_name', 'profile']


class RegisterSerializer(serializers.ModelSerializer):
    password = serializers.CharField(write_only=True, min_length=8)
    password_confirm = serializers.CharField(write_only=True)
    groupe = serializers.ChoiceField(choices=UserProfile.GROUPE_CHOICES, default='ETUDIANT')
    phone = serializers.CharField(required=False, allow_blank=True)
    universite = serializers.PrimaryKeyRelatedField(queryset=Universite.objects.all(), required=False, allow_null=True)
    promotion = serializers.PrimaryKeyRelatedField(queryset=Promotion.objects.all(), required=False, allow_null=True)
    filiere = serializers.PrimaryKeyRelatedField(queryset=Filiere.objects.all(), required=False, allow_null=True)
    
    class Meta:
        model = User
        fields = ['username', 'email', 'password', 'password_confirm', 'first_name', 'last_name', 
                 'groupe', 'phone', 'universite', 'promotion', 'filiere']
    
    def validate(self, attrs):
        if attrs['password'] != attrs['password_confirm']:
            raise serializers.ValidationError("Les mots de passe ne correspondent pas.")
        return attrs
    
    def create(self, validated_data):
        # Remove password_confirm and profile fields
        validated_data.pop('password_confirm')
        groupe = validated_data.pop('groupe', 'ETUDIANT')
        phone = validated_data.pop('phone', '')
        universite = validated_data.pop('universite', None)
        promotion = validated_data.pop('promotion', None)
        filiere = validated_data.pop('filiere', None)
        
        # Create user
        user = User.objects.create_user(**validated_data)
        
        # Create profile
        UserProfile.objects.create(
            user=user,
            groupe=groupe,
            phone=phone,
            universite=universite,
            promotion=promotion,
            filiere=filiere
        )
        
        return user


class LoginSerializer(serializers.Serializer):
    username = serializers.CharField()
    password = serializers.CharField()
    
    def validate(self, attrs):
        username = attrs.get('username')
        password = attrs.get('password')
        
        if username and password:
            user = authenticate(
                request=self.context.get('request'),
                username=username,
                password=password
            )
            if not user:
                msg = 'Impossible de se connecter avec les identifiants fournis.'
                raise serializers.ValidationError({'non_field_errors': [msg]}, code='authorization')
        else:
            msg = 'Les champs "username" et "password" sont requis.'
            raise serializers.ValidationError({'non_field_errors': [msg]}, code='authorization')
            
        attrs['user'] = user
        return attrs


class RefreshTokenSerializer(serializers.Serializer):
    """
    Sérialiseur pour valider les tokens de rafraîchissement
    """
    refresh = serializers.CharField()
    access = serializers.CharField(read_only=True)

    def validate(self, attrs):
        refresh = attrs.get('refresh')
        
        if not refresh:
            raise serializers.ValidationError(
                {'refresh': 'Ce champ est requis.'},
                code='required'
            )
            
        try:
            # Valider le token de rafraîchissement
            token = RefreshToken(refresh)
            
            # Vérifier que le token n'est pas dans la liste noire
            from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken, OutstandingToken
            
            if hasattr(token, 'check_blacklist') and token.check_blacklist():
                raise serializers.ValidationError(
                    {'refresh': 'Ce token a été révoqué.'},
                    code='token_blacklisted'
                )
                
            # Ajouter le nouveau token d'accès à la réponse
            attrs['access'] = str(token.access_token)
            
        except TokenError as e:
            raise serializers.ValidationError(
                {'refresh': 'Token invalide ou expiré.'},
                code='token_invalid'
            )

        return attrs


class CPRequestSerializer(serializers.ModelSerializer):
    """
    Sérialiseur pour les demandes de devenir CP.
    """
    username = serializers.CharField(source='user.username', read_only=True)
    user_name = serializers.SerializerMethodField()
    status_display = serializers.CharField(source='get_status_display', read_only=True)
    email = serializers.EmailField(required=False, allow_blank=True)
    phone = serializers.CharField(required=False, allow_blank=True)

    class Meta:
        model = CPRequest
        fields = [
            'id', 'username', 'user_name', 'email', 'phone', 'motivation',
            'status', 'status_display', 'admin_comment',
            'created_at', 'processed_at',
        ]
        read_only_fields = ['id', 'username', 'user_name', 'status', 'status_display',
                            'admin_comment', 'created_at', 'processed_at']

    def get_user_name(self, obj):
        user = obj.user
        full = user.get_full_name()
        return full if full else user.username
