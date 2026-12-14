from rest_framework import serializers
from .models import (
    Course, Session, Summary, Transcription, Universite, Promotion, Filiere,
    Service, Abonnement, Professeur
)


class ProfesseurSerializer(serializers.ModelSerializer):
    """Serializer pour les professeurs"""
    user_full_name = serializers.CharField(source='user.get_full_name', read_only=True)
    user_username = serializers.CharField(source='user.username', read_only=True)
    universite_nom = serializers.CharField(source='universite.nom', read_only=True)
    
    class Meta:
        model = Professeur
        fields = ['id', 'user', 'user_full_name', 'user_username', 'telephone', 
                 'specialite', 'universite', 'universite_nom', 'is_active', 'created_at']


class CourseSerializer(serializers.ModelSerializer):
    # Noms lisibles des M2M (toutes les structures assignées)
    universites_noms = serializers.SerializerMethodField()
    filieres_noms = serializers.SerializerMethodField()
    promotions_noms = serializers.SerializerMethodField()

    # Tâche 58 : un cours qui possède déjà un résumé générique (IA) ne peut
    # plus être supprimé. Ce champ permet à Flutter de l'expliquer AVANT la
    # requête ; le backend reste seul juge (CourseDetailView.destroy).
    has_generic_summary = serializers.SerializerMethodField()

    # Champs de compatibilité frontend (premier élément M2M)
    universite_nom = serializers.SerializerMethodField()
    filiere_nom = serializers.SerializerMethodField()
    promotion_nom = serializers.SerializerMethodField()
    university = serializers.CharField(read_only=True)

    def get_universites_noms(self, obj):
        # `.all()` lit le cache de `prefetch_related` quand il existe.
        return [u.nom for u in obj.universites.all()]

    def get_filieres_noms(self, obj):
        return [f.nom for f in obj.filieres.all()]

    def get_promotions_noms(self, obj):
        return [p.nom for p in obj.promotions.all()]

    def get_universite_nom(self, obj):
        # `next(iter(...))` utilise le cache du prefetch ; `.first()` ajoute un
        # ORDER BY / LIMIT et peut le contourner.
        u = next(iter(obj.universites.all()), None)
        return u.nom if u else None

    def get_filiere_nom(self, obj):
        f = next(iter(obj.filieres.all()), None)
        return f.nom if f else None

    def get_promotion_nom(self, obj):
        p = next(iter(obj.promotions.all()), None)
        return p.nom if p else None

    def get_has_generic_summary(self, obj):
        """Vrai dès qu'un résumé générique (IA) existe pour ce cours.

        `_courses_optimises()` annote ce booléen dans la requête principale.
        Le repli `.exists()` couvre les autres usages du serializer (détail,
        scripts) qui ne passent pas par cette annotation.
        """
        annote = getattr(obj, 'a_un_resume_generique', None)
        if annote is not None:
            return annote
        return obj.summaries.filter(author_type='ai').exists()

    class Meta:
        model = Course
        fields = [
            'id', 'nom', 'filiere', 'university', 'description',
            'universites', 'universites_noms',
            'filieres', 'filieres_noms',
            'promotions', 'promotions_noms',
            'universite_nom', 'filiere_nom', 'promotion_nom',
            'has_generic_summary', 'scope', 'client_id',
            'created_at', 'updated_at',
        ]
        read_only_fields = ['university', 'filiere', 'scope', 'client_id',
                            'created_at', 'updated_at',
                            'has_generic_summary']


class SessionSerializer(serializers.ModelSerializer):
    course_name = serializers.CharField(source='course.nom', read_only=True)
    secure_audio_url = serializers.SerializerMethodField()
    professeur_info = ProfesseurSerializer(source='professeur_fk', read_only=True)
    audio_duration_formatted = serializers.ReadOnlyField()
    is_duration_valid = serializers.ReadOnlyField()
    has_ai_summary = serializers.SerializerMethodField()
    ai_summary_id = serializers.SerializerMethodField()
    # Tâche 76 — suivi de traitement côté PWA (lecture seule).
    transcription_status = serializers.SerializerMethodField()
    ai_summary_is_validated = serializers.SerializerMethodField()
    ai_summary_created_at = serializers.SerializerMethodField()

    class Meta:
        model = Session
        fields = ['id', 'course', 'course_name', 'professeur_fk', 'professeur_info',
                 'date', 'professeur', 'audio_file',
                 'audio_duration', 'audio_duration_formatted', 'is_duration_valid',
                 'summary_title', 'summary_price',
                 'processing_status', 'error_message', 'submitted_at', 'processed_at',
                 'has_ai_summary', 'ai_summary_id',
                 'transcription_status', 'ai_summary_is_validated',
                 'ai_summary_created_at', 'idempotence_key',
                 'created_at', 'updated_at', 'secure_audio_url']
    
    def validate_course(self, value):
        if value is not None and value.is_archived:
            raise serializers.ValidationError(
                "Ce cours appartient à une année académique clôturée et ne "
                "peut plus recevoir de nouvelles sessions."
            )
        return value

    def get_secure_audio_url(self, obj):
        if not obj.audio_file:
            return None
        from django.core import signing
        token = signing.TimestampSigner().sign(str(obj.id))
        request = self.context.get('request')
        url = f'/api/courses/sessions/{obj.id}/serve-audio/?token={token}'
        return request.build_absolute_uri(url) if request else url

    def _resumes_ia(self, obj):
        """Résumés IA de la session, sans requête si `summaries` est préchargé.

        `prefetch_related('summaries')` remplit `_prefetched_objects_cache`.
        Utiliser `.filter()` sur le manager relancerait une requête par session
        (N+1) : on filtre donc la liste déjà chargée.
        """
        cache = getattr(obj, '_prefetched_objects_cache', None) or {}
        if 'summaries' in cache:
            return [s for s in cache['summaries'] if s.author_type == 'ai']
        return list(obj.summaries.filter(author_type='ai'))

    def get_has_ai_summary(self, obj):
        """Vérifie si la session a un résumé généré par IA"""
        return bool(self._resumes_ia(obj))

    def get_ai_summary_id(self, obj):
        """Retourne l'ID du résumé IA le plus récent pour cette session"""
        resumes = self._resumes_ia(obj)
        if not resumes:
            return None
        return max(resumes, key=lambda s: s.created_at).id

    def _transcriptions_session(self, obj):
        """Transcriptions de la session, sans requête si préchargées."""
        cache = getattr(obj, '_prefetched_objects_cache', None) or {}
        if 'transcriptions' in cache:
            return list(cache['transcriptions'])
        return list(obj.transcriptions.all())

    def _resume_ia_le_plus_recent(self, obj):
        resumes = self._resumes_ia(obj)
        if not resumes:
            return None
        return max(resumes, key=lambda s: s.created_at)

    def get_transcription_status(self, obj):
        """Statut de la transcription la plus récente (None si aucune)."""
        transcriptions = self._transcriptions_session(obj)
        if not transcriptions:
            return None
        return max(transcriptions, key=lambda t: t.updated_at).status

    def get_ai_summary_is_validated(self, obj):
        """None si aucun résumé IA, sinon son état de validation/publication."""
        resume = self._resume_ia_le_plus_recent(obj)
        return None if resume is None else resume.is_validated

    def get_ai_summary_created_at(self, obj):
        resume = self._resume_ia_le_plus_recent(obj)
        return None if resume is None else resume.created_at


class SessionCreateSerializer(serializers.ModelSerializer):
    """Serializer pour créer une session (professeur optionnel)"""
    
    class Meta:
        model = Session
        # `idempotence_key` : fournie par l'application, une fois par envoi, pour
        # qu'une reprise retrouve sa session au lieu d'en créer une seconde
        # (tâche 40, étape C). Voir la vue d'upload.
        fields = ['course', 'date', 'professeur', 'professeur_fk', 'audio_file',
                  'idempotence_key']
        extra_kwargs = {
            'professeur_fk': {'required': False, 'allow_null': True},
            'professeur': {'required': False, 'allow_blank': True},
        }
    
    def validate_professeur_fk(self, value):
        """Vérifie que le professeur est actif (si fourni)"""
        if value and not value.is_active:
            raise serializers.ValidationError("Ce professeur n'est pas actif.")
        return value


class TranscriptionSerializer(serializers.ModelSerializer):
    """Serializer pour les transcriptions audio"""
    session_info = serializers.SerializerMethodField()
    
    class Meta:
        model = Transcription
        fields = ['id', 'session', 'session_info', 'texte_transcription', 'langue', 
                 'duree_audio', 'confidence', 'status', 'error_message', 'created_at']
    
    def get_session_info(self, obj):
        return {
            'id': obj.session.id,
            'course_name': obj.session.course.nom,
            'professor': obj.session.professeur,
            'date': obj.session.date
        }


class SummarySerializer(serializers.ModelSerializer):
    course_name = serializers.CharField(source='course.nom', read_only=True)
    filiere_name = serializers.SerializerMethodField()
    author_name = serializers.SerializerMethodField()
    transcription_id = serializers.IntegerField(source='transcription.id', read_only=True, allow_null=True)
    professeur_info = ProfesseurSerializer(source='professeur', read_only=True)
    professor_display = serializers.SerializerMethodField()

    def get_author_name(self, obj):
        """Nom de l'auteur — 'Inconnu' si le compte a été supprimé (auteur anonymisé)"""
        if obj.author_user:
            return obj.author_user.get_full_name() or obj.author_user.username
        return 'Inconnu'

    def get_professor_display(self, obj):
        """Retourne le nom du professeur (FK, session.professeur_fk, ou session.professeur texte)"""
        # 1. Professeur direct sur le résumé
        if obj.professeur:
            return obj.professeur.user.get_full_name() or obj.professeur.user.username
        # 2. Professeur FK sur la session liée
        if obj.session and obj.session.professeur_fk:
            return obj.session.professeur_fk.user.get_full_name() or obj.session.professeur_fk.user.username
        # 3. Nom texte du professeur sur la session
        if obj.session and obj.session.professeur:
            return obj.session.professeur
        return ''

    def get_filiere_name(self, obj):
        """Retourne le nom de la première filière M2M si disponible, sinon le champ texte"""
        try:
            if obj.course:
                # `course__filieres` est préchargé par `_summaries_optimises()`.
                first_f = next(iter(obj.course.filieres.all()), None)
                if first_f:
                    return first_f.nom
                return obj.course.filiere or ''
        except Exception:
            pass
        return ''

    class Meta:
        model = Summary
        fields = ['id', 'titre', 'texte_resume', 'professeur', 'professeur_info', 'professor_display',
                 'course', 'course_name', 'filiere_name', 'session',
                 'transcription_id', 'author_type', 'author_user', 'author_name', 'pdf_file', 'prix',
                 'is_free', 'is_validated', 'scope', 'created_at', 'updated_at']
    
    def to_representation(self, instance):
        """Contrôler l'accès au contenu selon le rôle utilisateur et le statut d'achat"""
        data = super().to_representation(instance)
        request = self.context.get('request')
        
        # Utilisateurs non authentifiés : aperçu très limité
        if not request or not request.user.is_authenticated:
            data['is_purchased'] = False
            if len(data['texte_resume']) > 50:
                data['texte_resume'] = data['texte_resume'][:50] + "..."
            return data
        
        user = request.user

        # Résumé personnel : son propriétaire en voit tout le contenu.
        if getattr(instance, 'scope', 'shared') == 'personal':
            data['is_purchased'] = True
            return data

        # Résumés gratuits : accès complet pour tous
        if instance.is_free:
            data['is_purchased'] = True  # Les résumés gratuits sont considérés comme "achetés"
            return data
        
        # Vérifier si l'utilisateur a acheté ce résumé.
        #
        # Les vues de liste fournissent `purchased_ids` (une seule requête pour
        # toute la page) via `SummaryPurchasedIdsMixin`. Le repli `.exists()`
        # couvre les usages ponctuels du serializer (ex. génération audio).
        purchased_ids = self.context.get('purchased_ids')
        if purchased_ids is not None:
            has_purchased = instance.id in purchased_ids
        else:
            from payments.models import Purchase
            has_purchased = Purchase.objects.filter(
                user=user,
                summary=instance,
                status='completed'
            ).exists()
        
        # Ajouter le statut d'achat aux données
        data['is_purchased'] = has_purchased
        
        if has_purchased:
            return data  # Accès complet si acheté
        
        # Vérifier le profil utilisateur
        if hasattr(user, 'profile'):
            user_profile = user.profile
            
            # CP et ADMIN : accès complet à tous les résumés
            if user_profile.has_free_access():
                return data
            
            # ETUDIANT : aperçu limité pour les résumés payants non achetés
            if user_profile.groupe == 'ETUDIANT':
                if len(data['texte_resume']) > 150:
                    data['texte_resume'] = data['texte_resume'][:150] + "..."
                return data
        
        # Par défaut : aperçu limité
        if len(data['texte_resume']) > 100:
            data['texte_resume'] = data['texte_resume'][:100] + "..."
        return data


class SummaryCreateSerializer(serializers.ModelSerializer):
    professeur_nom = serializers.CharField(required=False, allow_blank=True, write_only=True,
                                          help_text="Nom du professeur (texte libre)")
    
    class Meta:
        model = Summary
        fields = ['titre', 'texte_resume', 'professeur', 'professeur_nom', 'course', 'session', 'author_type', 
                 'pdf_file', 'prix', 'is_free']
        extra_kwargs = {
            'professeur': {'required': False, 'allow_null': True},
        }
    
    def validate_course(self, value):
        if value is not None and value.is_archived:
            raise serializers.ValidationError(
                "Ce cours appartient à une année académique clôturée : "
                "aucun nouveau résumé ne peut y être ajouté."
            )
        request = self.context.get('request')
        if value is not None and request is not None:
            if value.scope == 'personal':
                if value.owner_id != request.user.id:
                    raise serializers.ValidationError(
                        "Vous ne pouvez pas ajouter un résumé à ce cours."
                    )
            else:
                profile = getattr(request.user, 'profile', None)
                if profile is None or not profile.can_create_summary():
                    raise serializers.ValidationError(
                        "Seuls les CP et Admin peuvent créer un résumé partagé."
                    )
        return value

    def validate_professeur(self, value):
        """Vérifie que le professeur est actif"""
        if value and not value.is_active:
            raise serializers.ValidationError("Ce professeur n'est pas actif.")
        return value
    
    def validate_texte_resume(self, value):
        """Valider et nettoyer le texte du résumé pour éviter les erreurs d'encodage"""
        if value:
            # Remplacer les emojis et caractères spéciaux problématiques
            import re
            # Supprimer les emojis (caractères Unicode > U+FFFF)
            value = re.sub(r'[^\u0000-\uFFFF]', '', value)
            # Remplacer les caractères problématiques courants
            replacements = {
                '\u2018': "'",  # Apostrophe courbe gauche
                '\u2019': "'",  # Apostrophe courbe droite
                '\u201c': '"',  # Guillemet courbe gauche
                '\u201d': '"',  # Guillemet courbe droite
                '\u2013': '-',  # Tiret demi-cadratin
                '\u2014': '-',  # Tiret cadratin
            }
            for old, new in replacements.items():
                value = value.replace(old, new)
        return value
    
    def validate_titre(self, value):
        """Valider et nettoyer le titre"""
        if value:
            import re
            value = re.sub(r'[^\u0000-\uFFFF]', '', value)
        return value
    
    def create(self, validated_data):
        request = self.context['request']
        course = validated_data.get('course')
        if course is not None and course.scope == 'personal':
            validated_data['author_user'] = request.user
            validated_data['scope'] = 'personal'
            validated_data['is_validated'] = True
            validated_data['prix'] = 0
            validated_data['is_free'] = False
        elif validated_data.get('author_type') == 'cp':
            validated_data['author_user'] = request.user
        
        # Handle professeur_nom - create or find Professeur if name provided
        professeur_nom = validated_data.pop('professeur_nom', None)
        professeur = validated_data.get('professeur')
        
        if professeur_nom and not professeur:
            # Try to find existing professor by name
            from django.db.models import Q
            professeur = Professeur.objects.filter(
                Q(user__first_name__icontains=professeur_nom) | 
                Q(user__last_name__icontains=professeur_nom) |
                Q(specialite__icontains=professeur_nom)
            ).filter(is_active=True).first()
            
            if not professeur:
                from django.contrib.auth.models import User
                # Create a unique username for the professor
                base_username = 'prof_' + professeur_nom.lower().replace(' ', '_')
                username = base_username
                counter = 1
                while User.objects.filter(username=username).exists():
                    username = f"{base_username}_{counter}"
                    counter += 1
                
                user = User.objects.create(
                    username=username,
                    first_name=professeur_nom.split()[0] if professeur_nom.split() else professeur_nom,
                    last_name=' '.join(professeur_nom.split()[1:]) if len(professeur_nom.split()) > 1 else ''
                )
                
                # Get the user's university from profile
                request_user = self.context['request'].user
                universite = None
                if hasattr(request_user, 'profile') and request_user.profile.universite:
                    universite = request_user.profile.universite
                
                professeur = Professeur.objects.create(
                    user=user,
                    universite=universite,
                    specialite='Professeur',
                    is_active=True
                )
            
            validated_data['professeur'] = professeur
        
        return super().create(validated_data)


class PromotionSerializer(serializers.ModelSerializer):
    class Meta:
        model = Promotion
        fields = ['id', 'nom', 'annee', 'created_at']


class FiliereSerializer(serializers.ModelSerializer):
    promotions = PromotionSerializer(many=True, read_only=True)
    
    class Meta:
        model = Filiere
        fields = ['id', 'nom', 'description', 'promotions', 'created_at']


class UniversiteSerializer(serializers.ModelSerializer):
    filieres = FiliereSerializer(many=True, read_only=True)
    
    class Meta:
        model = Universite
        fields = ['id', 'nom', 'adresse', 'filieres', 'created_at']


class FiliereWithUniversiteSerializer(serializers.ModelSerializer):
    universites = serializers.SerializerMethodField()
    
    class Meta:
        model = Filiere
        fields = ['id', 'nom', 'description', 'universites', 'created_at']
    
    def get_universites(self, obj):
        return [{
            'id': u.id,
            'nom': u.nom,
            'adresse': u.adresse
        } for u in obj.universites.all()]


class ServiceSerializer(serializers.ModelSerializer):
    class Meta:
        model = Service
        fields = ['id', 'nom', 'description', 'prix', 'created_at', 'updated_at']
        read_only_fields = ['created_at', 'updated_at']


class AbonnementSerializer(serializers.ModelSerializer):
    service_nom = serializers.CharField(source='service.nom', read_only=True)
    etudiant_username = serializers.CharField(source='etudiant.username', read_only=True)
    is_active = serializers.ReadOnlyField()
    
    class Meta:
        model = Abonnement
        fields = ['id', 'description', 'service', 'service_nom', 'etudiant', 
                 'etudiant_username', 'date_debut', 'date_fin', 'montant', 
                 'devise', 'is_active', 'created_at', 'updated_at']
        read_only_fields = ['created_at', 'updated_at', 'etudiant']
    
    def create(self, validated_data):
        # Set etudiant to current user
        validated_data['etudiant'] = self.context['request'].user
        return super().create(validated_data)


class AbonnementCreateSerializer(serializers.ModelSerializer):
    class Meta:
        model = Abonnement
        fields = ['description', 'service', 'date_debut', 'date_fin', 'montant', 'devise']
    
    def create(self, validated_data):
        validated_data['etudiant'] = self.context['request'].user
        return super().create(validated_data)
