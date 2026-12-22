import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:dio/dio.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/background_task_service.dart';
// Tâche 58 : état natif d'un transfert d'arrière-plan (iOS URLSession /
// Android WorkManager). Version sans effet sur le web.
import 'package:resume_plus_clean/services/background_upload_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/background_upload_io.dart'
    if (dart.library.js_interop) 'package:resume_plus_clean/services/background_upload_web.dart'
    as background_upload;
import 'package:resume_plus_clean/services/snackbar_service.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/services/audio_mime.dart';
import 'package:resume_plus_clean/services/audio_file_validator.dart';
import 'package:resume_plus_clean/services/audio_draft_service.dart';
import 'package:resume_plus_clean/services/audio_file_player_service.dart';
import 'package:resume_plus_clean/services/audio_upload_service.dart';
import 'package:resume_plus_clean/features/upload/models/audio_upload_messages.dart';
import 'package:resume_plus_clean/models/course.dart';
import 'package:resume_plus_clean/models/professeur.dart';
import 'package:resume_plus_clean/features/upload/screens/course_selection_screen.dart';
import '../../../services/mobile_audio_recorder.dart';
import '../../../services/account_scope.dart';
import '../../../services/personal_course_service.dart';
import '../../../services/wake_lock_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Classe pour gérer les enregistrements sauvegardés
class SavedRecording {
  final String id;
  final Uint8List bytes;
  final String mimeType;
  final String fileName;
  final Course course;
  final DateTime createdAt;
  final int duration;

  SavedRecording({
    required this.id,
    required this.bytes,
    required this.mimeType,
    required this.fileName,
    required this.course,
    required this.createdAt,
    required this.duration,
  });
}

class RecordAudioScreen extends StatefulWidget {
  /// Brouillon à ouvrir directement (reprise depuis l'écran de suivi).
  final String? initialDraftId;

  const RecordAudioScreen({super.key, this.initialDraftId});

  @override
  State<RecordAudioScreen> createState() => _RecordAudioScreenState();
}

enum RecordingState { idle, recording, paused, stopped }

class _RecordAudioScreenState extends State<RecordAudioScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Utiliser le recorder universel (supporte Web et Mobile)
  final MobileAudioRecorder _audioRecorder = MobileAudioRecorder();
  final ApiService _apiService = ApiService();
  final AudioFilePlayerService _player = AudioFilePlayerService();

  Course? _selectedCourse;
  Professeur? _selectedProfesseur;
  List<Professeur> _professeurs = [];
  bool _isLoadingProfesseurs = false;
  // Erreur transitoire au chargement : non bloquante (le champ professeur est
  // en saisie libre), on propose juste un « Réessayer » discret dans l'UI.
  bool _professeursLoadFailed = false;

  // Auto-résolution du professeur via Dispense (Objectif 7)
  String? _autoResolvedProfessorName;
  int? _autoResolvedProfessorId;
  bool _isResolvingProfessor = false;
  final TextEditingController _professorNameController =
      TextEditingController();
  Uint8List? _recordedBytes;
  // LE FICHIER SUR LE DISQUE, QUAND IL EXISTE (2026-10-16).
  //
  // L'enregistreur écrit un .m4a et l'import fournit un chemin : dans les deux
  // cas le fichier est déjà là. L'envoyer DEPUIS LE DISQUE plutôt que depuis
  // une copie en mémoire rend la progression fiable — le système ne peut pas
  // tamponner un gros fichier, donc la lecture avance au rythme du réseau et
  // le garde-fou anti-blocage redevient un vrai détecteur de panne.
  //
  // Reste `null` pour un brouillon restauré (octets seuls, sans fichier) :
  // l'envoi retombe alors sur les octets, comme avant.
  String? _recordedFilePath;
  String? _recordedMimeType;
  int _recordDuration = 0;
  bool _isPlaying = false;
  bool _isAudioLoading = false;
  Duration _audioPosition = Duration.zero;
  Duration _audioDuration = Duration.zero;
  bool _isUploading = false;
  // Tâche 77 — l'avertissement de transfert n'est affiché qu'une fois par envoi.
  bool _uploadWarningAccepted = false;
  int _uploadProgress = 0; // Pourcentage de progression (0-100)
  double _uploadSpeed = 0; // KB/s
  int _estimatedSecondsRemaining = 0;
  // Tâche 59 : la tâche native peut être « en file » sans progresser. On
  // affiche alors une barre indéterminée + le statut réel, jamais un faux 0 %.
  bool _uploadIndeterminate = false;
  String _uploadStatusMessage = 'Préparation de l\'envoi…';
  DateTime? _uploadStartTime;
  // Tâche 58 : identité stable de l'envoi courant et drapeau de reprise.
  String? _uploadIdempotenceKey;
  bool _uploadInterromptu = false;
  // Passe à true si l'application a été mise en arrière-plan pendant l'envoi :
  // un échec au retour ne doit pas être présenté comme une vraie panne réseau.
  bool _envoiPasseEnArrierePlan = false;
  RecordingState _recordingState = RecordingState.idle;
  Timer? _timer;

  // Champs obligatoires pour le résumé
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _priceController =
      TextEditingController(text: '0');
  double _minimumPrice = 500; // Valeur par défaut, mise à jour via API
  String _role = 'ETUDIANT';
  bool get _afficherPrix => _role == 'CP' || _role == 'ADMIN';
  final _formKey = GlobalKey<FormState>();

  // Brouillons audio locaux
  List<AudioDraft> _localDrafts = [];
  bool _isLoadingDrafts = false;
  String?
      _activeDraftId; // ID du brouillon actuellement chargé dans le formulaire
  Future<void>?
      _pendingDraftSave; // Sauvegarde de brouillon en cours (attente avant sortie)
  bool _isExiting = false; // Anti double-sortie pendant la sauvegarde de sortie
  bool _draftIntentionallyDiscarded =
      false; // Brouillon actif supprimé explicitement → ne pas le recréer à la sortie

  // Tâche 76 — propriétaire des brouillons (isolation entre comptes).
  String? _ownerPhone;

  // Sauvegarde locale - Liste des 5 derniers enregistrements
  List<SavedRecording> _savedRecordings = [];
  static const int maxSavedRecordings = 5;

  // Upload fichier audio existant
  bool _isFileUploaded = false;
  String? _uploadedFileName;
  bool _isImporting = false; // Indique qu'une importation est en cours

  // Animation controllers pour les effets visuels
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeAnimations();
    _setupRecorderCallbacks();
    _setupPlayer();
    _loadPricingConfig();
    _loadRole();
    _loadDraftsList();
    _chargerTelephoneProprietaire();
    if (widget.initialDraftId != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ouvrirBrouillonInitial(),
      );
    }
    // Tâche 58 : réconcilier les envois interrompus/terminés pendant que
    // l'application était fermée.
    _reconcilerEnvois();
    // Tâche 59 : l'envoi vit dans un service, pas dans ce widget. On s'abonne
    // à son état pour retrouver progression et statut après une navigation.
    AudioUploadService.instance.active.addListener(_onUploadServiceState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Le service peut avoir progressé pendant que l'écran était détruit ;
    // on réapplique son état dès qu'on connaît la clé active.
    _onUploadServiceState();
  }

  Future<void> _chargerTelephoneProprietaire() async {
    final phone = await StorageService().getRegisteredPhone();
    if (mounted) _ownerPhone = phone;
  }

  Future<void> _ouvrirBrouillonInitial() async {
    if (!mounted) return;
    final id = widget.initialDraftId;
    if (id == null) return;

    final phone = _ownerPhone ?? await StorageService().getRegisteredPhone();
    _ownerPhone = phone;

    final draft = await AudioDraftService().getDraft(id);
    if (draft == null || !mounted) return;

    if (draft.ownerPhone != null &&
        phone != null &&
        draft.ownerPhone != phone) {
      SnackbarService.show(
        'Ce brouillon appartient à un autre compte.',
        isError: true,
      );
      return;
    }

    await _loadDraftIntoForm(draft);
  }

  void _onUploadServiceState() {
    if (!mounted) return;
    final etat = AudioUploadService.instance.active.value;
    if (etat == null || etat.key != _uploadIdempotenceKey) return;

    switch (etat.phase) {
      case AudioUploadPhase.preparing:
      case AudioUploadPhase.queued:
        setState(() {
          _isUploading = true;
          _uploadIndeterminate = true;
          _uploadStatusMessage = etat.message;
        });
      case AudioUploadPhase.uploading:
        setState(() {
          _isUploading = true;
          _uploadStatusMessage = etat.message;
          if (etat.progress != null) {
            _uploadIndeterminate = false;
            // Le reste (80→100 %) est la phase traitement serveur.
            _uploadProgress = (etat.progress! * 80).round();
          } else {
            _uploadIndeterminate = true;
          }
        });
      case AudioUploadPhase.completed:
        setState(() {
          _uploadIndeterminate = false;
          _uploadProgress = 100;
          _uploadStatusMessage = etat.message;
        });
      case AudioUploadPhase.interrupted:
      case AudioUploadPhase.failed:
        setState(() {
          _isUploading = false;
          _uploadIndeterminate = false;
          _uploadStatusMessage = etat.message;
        });
    }
  }

  /// Au retour dans l'application : vérifier ce que le serveur a déjà reçu et
  /// reprendre automatiquement un envoi interrompu.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive) &&
        _isUploading) {
      _envoiPasseEnArrierePlan = true;
    }
    if (state != AppLifecycleState.resumed) return;
    if (kIsWeb &&
        _recordingState == RecordingState.recording &&
        !_audioRecorder.isCaptureActive) {
      // Le navigateur a interrompu le micro pendant la suspension : on
      // finalise les chunks déjà reçus sans redémarrer automatiquement.
      SnackbarService.show(
        'Capture interrompue par le navigateur. Les données déjà reçues sont conservées.',
        isError: true,
      );
      _stopRecording();
    }
    _reconcilerEnvois();
    // Tâche 79 §12 — sur PWA, aucun moteur ne garantit la poursuite après
    // fermeture ; réappeler l'envoi au retour annulerait une Background Fetch
    // encore active. La reprise reste explicite via le brouillon.
    if (!kIsWeb && _uploadInterromptu && !_isUploading) {
      _uploadInterromptu = false;
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted && !_isUploading && _recordedBytes != null) {
          _uploadRecording();
        }
      });
    }
  }

  /// Charge la liste des brouillons locaux depuis le service.
  Future<void> _loadDraftsList() async {
    if (!mounted) return;
    setState(() => _isLoadingDrafts = true);
    final phone = _ownerPhone ?? await StorageService().getRegisteredPhone();
    _ownerPhone = phone;
    final drafts = await AudioDraftService().listDraftsForOwner(phone);
    if (mounted) {
      setState(() {
        _localDrafts = drafts;
        _isLoadingDrafts = false;
      });
    }
  }

  /// Réconcilie les brouillons dont l'envoi n'a pas été confirmé (tâche 58).
  ///
  /// Ordre de vérité :
  ///  1. le serveur (clé d'idempotence) : s'il a déjà reçu l'audio, le
  ///     brouillon est supprimé sans rien renvoyer ;
  ///  2. le moteur natif (URLSession / WorkManager) : un transfert encore
  ///     actif n'est PAS une erreur ;
  ///  3. sinon, le transfert est réellement interrompu → état `failed`,
  ///     le fichier reste sur disque et peut être repris.
  Future<void> _reconcilerEnvois() async {
    final service = AudioDraftService();
    final pending = await service.listPendingUploads();
    if (pending.isEmpty) return;

    var changement = false;

    for (final draft in pending) {
      final cle = draft.idempotenceKey;
      if (cle == null || cle.isEmpty) continue;

      // Ne jamais déclarer « échoué » un envoi qui tourne encore dans CET
      // écran (le moteur natif peut ne pas avoir encore créé sa tâche).
      if (_isUploading && _uploadIdempotenceKey == cle) continue;

      final recu = await _apiService.sessionByIdempotenceKey(cle);
      if (recu != null && recu['found'] == true) {
        await service.deleteDraft(draft.id);
        if (_activeDraftId == draft.id) {
          _activeDraftId = null;
          _uploadIdempotenceKey = null;
          // L'audio est déjà sur le serveur : vider le formulaire évite un
          // second envoi accidentel de la même piste.
          if (mounted) {
            setState(() {
              _recordedBytes = null;
              _recordedFilePath = null;
              _recordedMimeType = null;
              _recordDuration = 0;
              _recordingState = RecordingState.idle;
            });
          }
        }
        changement = true;
        if (mounted) {
          SnackbarService.show(
            '✅ Envoi terminé : le serveur avait déjà reçu cet audio.',
            isError: false,
          );
        }
        continue;
      }

      final statut = await background_upload.statutTacheArrierePlan(
        draft.nativeTaskId ?? cle,
      );
      final actif = statut == 'running' ||
          statut == 'enqueued' ||
          statut == 'waitingToRetry' ||
          statut == 'paused' ||
          // Terminé pendant l'absence : le résultat doit être relu/confirmé
          // avant de déclarer le brouillon « échoué ».
          statut == 'complete';

      if (actif && draft.uploadState != 'uploading') {
        await service.setUploadState(draft.id, 'uploading');
        changement = true;
      } else if (!actif &&
          draft.uploadState == 'uploading' &&
          (draft.uploadUpdatedAt == null ||
              DateTime.now().difference(draft.uploadUpdatedAt!) >
                  const Duration(seconds: 30))) {
        await service.setUploadState(draft.id, 'failed');
        changement = true;
      }
    }

    if (changement) await _loadDraftsList();
  }

  /// Charge un brouillon spécifique dans le formulaire.
  Future<void> _loadDraftIntoForm(AudioDraft draft) async {
    if (!mounted) return;

    // Restaurer le titre
    if (draft.title != null && draft.title!.isNotEmpty) {
      _titleController.text = draft.title!;
    }

    // Restaurer la durée
    if (draft.duration > 0) {
      _recordDuration = draft.duration;
    }

    // Restaurer le prix
    if (draft.price != null && draft.price! > 0) {
      _priceController.text = draft.price!.toStringAsFixed(0);
    }

    // Restaurer le cours COMPLET (avec son université / filière / promotion)
    if (draft.courseId != null && draft.courseName != null) {
      _selectedCourse = Course(
        id: draft.courseId!,
        nom: draft.courseName!,
        filiere: draft.filiereNom ?? '',
        description: '',
        university: draft.universiteNom ?? '',
        scope: 'personal',
        createdAt: DateTime.now(),
        universiteFk: draft.universiteFk,
        universiteNom: draft.universiteNom,
        filiereFk: draft.filiereFk,
        filiereNom: draft.filiereNom,
        promotionFk: draft.promotionFk,
        promotionNom: draft.promotionNom,
      );
    }

    // Restaurer le professeur (auto-résolu ou saisi manuellement)
    if (draft.professeurNom != null && draft.professeurNom!.isNotEmpty) {
      _autoResolvedProfessorName = draft.professeurNom;
      _professorNameController.text = draft.professeurNom!;
    }
    if (draft.professeurId != null) {
      _autoResolvedProfessorId = draft.professeurId;
    }

    // Restaurer les bytes audio (fichier mobile ou IndexedDB Web)
    Uint8List? audioBytes = draft.audioBytes;
    if (audioBytes == null) {
      try {
        audioBytes = await AudioDraftService().loadDraftAudio(draft.id);
      } catch (e) {
        print('⚠️ AudioDraft: erreur lecture audio: $e');
      }
    }

    if (audioBytes != null) {
      _recordedBytes = audioBytes;
      // Sur Web, les octets sont dans IndexedDB : aucun chemin de fichier.
      _recordedFilePath = kIsWeb ? null : draft.audioFilePath;
      _recordedMimeType = draft.mimeType != null
          ? normaliserMimeAudio(draft.mimeType)
          : 'audio/mp4';
    }

    _activeDraftId = draft.id;
    // L'identité d'envoi voyage avec le brouillon : une reprise après
    // redémarrage réutilise EXACTEMENT la même clé (pas de doublon serveur).
    _uploadIdempotenceKey = draft.idempotenceKey;
    _uploadInterromptu = false;

    if (mounted) setState(() {});
  }

  Future<void> _loadRole() async {
    try {
      final profil = await _apiService.getUserProfile();
      final role = profil['profile']?['groupe']?.toString();
      if (mounted && role != null) setState(() => _role = role);
    } catch (_) {}
  }

  Future<void> _loadPricingConfig() async {
    final minPrice = await _apiService.getMinimumResumePrice();
    if (mounted) {
      setState(() {
        _minimumPrice = minPrice;
        _priceController.text = minPrice.toStringAsFixed(0);
      });
    }
  }

  Future<void> _loadProfesseurs({int retryCount = 0}) async {
    const maxRetries = 3;
    setState(() {
      _isLoadingProfesseurs = true;
      _professeursLoadFailed = false;
    });

    try {
      print(
          '🔍 [Flutter] Chargement des professeurs... (tentative ${retryCount + 1}/$maxRetries)');
      final professeursData = await _apiService.getProfesseurs();
      print('✅ [Flutter] ${professeursData.length} professeurs chargés');

      setState(() {
        _professeurs =
            professeursData.map((json) => Professeur.fromJson(json)).toList();
        _isLoadingProfesseurs = false;
        _professeursLoadFailed = false;
      });
    } on DioException catch (e) {
      print(
          '❌ [Flutter] DioException chargement professeurs: ${e.type} | ${e.message} | status: ${e.response?.statusCode}');
      setState(() {
        _isLoadingProfesseurs = false;
      });

      if (retryCount < maxRetries - 1) {
        print('🔄 [Flutter] Retry dans 2s...');
        await Future.delayed(const Duration(seconds: 2));
        return _loadProfesseurs(retryCount: retryCount + 1);
      }

      final statusCode = e.response?.statusCode;
      // Erreur réseau transitoire (connexion, timeout) : NON bloquante — le
      // champ professeur reste utilisable en saisie libre. On affiche juste un
      // « Réessayer » discret dans l'UI au lieu d'une alerte alarmante.
      final isNetworkError = e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.unknown;

      setState(() => _professeursLoadFailed = true);

      if (isNetworkError || statusCode == null) {
        return;
      }

      // Erreur serveur réelle → message clair
      String userMessage;
      if (statusCode == 500) {
        userMessage =
            'Le serveur rencontre un problème temporaire. Veuillez réessayer plus tard.';
      } else if (statusCode == 403) {
        userMessage = 'Accès refusé. Vérifiez vos permissions.';
      } else if (statusCode == 404) {
        userMessage = 'Service indisponible.';
      } else {
        userMessage = 'Impossible de charger la liste des professeurs.';
      }
      SnackbarService.show(userMessage, isError: true);
    } catch (e) {
      print('❌ [Flutter] Erreur inattendue chargement professeurs: $e');
      setState(() {
        _isLoadingProfesseurs = false;
        _professeursLoadFailed = true;
      });
      SnackbarService.show('Impossible de charger la liste des professeurs.',
          isError: true);
    }
  }

  void _initializeAnimations() {
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1000),
      vsync: this,
    );
    _pulseAnimation = Tween<double>(begin: 0.8, end: 1.2).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  void _setupRecorderCallbacks() {
    // Callbacks pour le recorder universel (Web + Mobile)
    _audioRecorder.onStart = _onRecordingStart;
    _audioRecorder.onStop = _onRecordingStop;
    _audioRecorder.onPause = _onRecordingPause;
    _audioRecorder.onResume = _onRecordingResume;
    _audioRecorder.onRecordingComplete = _onRecordingComplete;
    _audioRecorder.onError = _onRecordingError;
    _audioRecorder.onDebug = (msg) => print('🎤 Recorder: $msg');
  }

  /// Tâche 79 — lecteur commun (HTML5 sur Web, audioplayers sur mobile),
  /// avec durée réelle, progression et erreurs explicites.
  Future<void> _setupPlayer() async {
    final pret = await _player.initialize();
    if (!mounted) return;
    if (!pret) {
      SnackbarService.show('Lecteur audio indisponible', isError: true);
      return;
    }

    _player.onStart = () {
      if (!mounted) return;
      setState(() {
        _isPlaying = true;
        _isAudioLoading = false;
      });
    };
    _player.onComplete = () {
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _audioPosition = Duration.zero;
      });
    };
    _player.onPause = () {
      if (!mounted) return;
      setState(() => _isPlaying = false);
    };
    _player.onResume = () {
      if (!mounted) return;
      setState(() => _isPlaying = true);
    };
    _player.onError = (message) {
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _isAudioLoading = false;
      });
      final incompatibilite = message == messageAudioNonCompatible;
      SnackbarService.show(
        incompatibilite ? message : '❌ $message',
        isError: !incompatibilite,
      );
    };
    _player.onDurationChanged = (duree) {
      if (!mounted) return;
      setState(() => _audioDuration = duree);
    };
    _player.onPositionChanged = (position) {
      if (!mounted) return;
      setState(() => _audioPosition = position);
    };
    _player.onLoadingChanged = (chargement) {
      if (!mounted) return;
      setState(() => _isAudioLoading = chargement);
    };
  }

  void _onRecordingStart() {
    if (!mounted) return;
    setState(() {
      _recordingState = RecordingState.recording;
    });
    _startTimer();
    _pulseController.repeat(reverse: true);
  }

  void _onRecordingStop() {
    if (!mounted) return;
    setState(() {
      _recordingState = RecordingState.stopped;
    });
    _stopTimer();
    _pulseController.stop();
  }

  void _onRecordingPause() {
    if (!mounted) return;
    setState(() {
      _recordingState = RecordingState.paused;
    });
    _stopTimer();
    _pulseController.stop();
  }

  void _onRecordingResume() {
    if (!mounted) return;
    setState(() {
      _recordingState = RecordingState.recording;
    });
    _startTimer();
    _pulseController.repeat(reverse: true);
  }

  void _onRecordingComplete(Uint8List bytes, String mimeType) {
    if (!mounted) return;
    setState(() {
      _recordedBytes = bytes;
      // L'enregistreur a écrit un .m4a sur le disque : on retient son chemin
      // pour envoyer DEPUIS LE DISQUE (voir _recordedFilePath).
      _recordedFilePath = _audioRecorder.currentPath;
      _recordedMimeType = mimeType;
    });
    // Sauvegarder automatiquement le brouillon (le future est mémorisé
    // pour être attendu avant toute sortie d'écran)
    _pendingDraftSave = _autoSaveDraft(bytes, mimeType);
  }

  /// Construit un [AudioDraft] à partir de l'état courant du formulaire.
  /// Les champs vides du formulaire sont conservés depuis [base] (s'il existe)
  /// afin de ne jamais perdre les métadonnées d'un brouillon chargé.
  AudioDraft _buildDraftFromCurrent({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    DateTime? createdAt,
    AudioDraft? base,
    String? idempotenceKey,
    bool resetUploadState = false,
    String? audioFilePath,
  }) {
    final price =
        _afficherPrix ? double.tryParse(_priceController.text.trim()) : 0.0;
    final title = _titleController.text.trim();
    final profNom = _professorNameController.text.trim().isNotEmpty
        ? _professorNameController.text.trim()
        : _autoResolvedProfessorName;
    return AudioDraft(
      id: id,
      audioBytes: bytes,
      audioFilePath: audioFilePath ?? base?.audioFilePath,
      mimeType: mimeType,
      fileName: 'recording_${DateTime.now().millisecondsSinceEpoch}.m4a',
      courseId: _selectedCourse?.id ?? base?.courseId,
      courseName: _selectedCourse?.nom ?? base?.courseName,
      universiteFk: _selectedCourse?.universiteFk ?? base?.universiteFk,
      universiteNom: _selectedCourse?.universiteNom ?? base?.universiteNom,
      filiereFk: _selectedCourse?.filiereFk ?? base?.filiereFk,
      filiereNom: _selectedCourse?.filiereNom ?? base?.filiereNom,
      promotionFk: _selectedCourse?.promotionFk ?? base?.promotionFk,
      promotionNom: _selectedCourse?.promotionNom ?? base?.promotionNom,
      title: title.isNotEmpty ? title : base?.title,
      price: price ?? base?.price,
      duration: _recordDuration,
      professeurNom:
          profNom?.isNotEmpty == true ? profNom : base?.professeurNom,
      professeurId: (_autoResolvedProfessorId ?? _selectedProfesseur?.id) ??
          base?.professeurId,
      fileSize: bytes.length,
      ownerPhone: _ownerPhone ?? base?.ownerPhone,
      ownerId: AccountScope.currentOwnerId ?? base?.ownerId,
      createdAt: createdAt ?? DateTime.now(),
      // Nouvelle piste = nouvelle clé ; simple sauvegarde = même clé.
      idempotenceKey: idempotenceKey ?? base?.idempotenceKey,
      uploadState: resetUploadState ? null : base?.uploadState,
      sessionId: resetUploadState ? null : base?.sessionId,
      uploadUpdatedAt: resetUploadState ? null : base?.uploadUpdatedAt,
      nativeTaskId: resetUploadState ? null : base?.nativeTaskId,
    );
  }

  /// Sauvegarde automatique du brouillon audio après chaque enregistrement.
  /// Si un brouillon est actif (chargé dans le formulaire), il est mis à jour
  /// au lieu d'en créer un doublon.
  Future<void> _autoSaveDraft(Uint8List bytes, String mimeType) async {
    _ownerPhone ??= await StorageService().getRegisteredPhone();
    final draftService = AudioDraftService();

    // Mettre à jour le brouillon actif s'il existe (re-enregistrement).
    if (_activeDraftId != null) {
      final existing = await draftService.getDraft(_activeDraftId!);
      if (existing != null) {
        // Nouvelle piste audio = nouvelle identité d'envoi : l'ancienne clé
        // ne doit pas renvoyer la session d'un audio précédent.
        final nouvelleCle = AudioDraftService.nouvelleCleIdempotence();
        _uploadIdempotenceKey = nouvelleCle;
        _uploadInterromptu = false;
        await draftService.updateDraft(_buildDraftFromCurrent(
          id: existing.id,
          bytes: bytes,
          mimeType: mimeType,
          createdAt: existing.createdAt,
          base: existing,
          idempotenceKey: nouvelleCle,
          resetUploadState: true,
        ));
        _showStorageErrorIfAny(draftService);
        await _loadDraftsList();
        return;
      }
    }

    // Vérifier la limite avant d'ajouter
    if (await draftService.isFull()) {
      SnackbarService.show(
        'Limite de ${AudioDraftService.maxDrafts} brouillons atteinte. '
        'Envoyez ou supprimez un brouillon avant d\'en créer un nouveau.',
        isError: true,
      );
      return;
    }

    final nouvelleCle = AudioDraftService.nouvelleCleIdempotence();
    final draft = _buildDraftFromCurrent(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      bytes: bytes,
      mimeType: mimeType,
      idempotenceKey: nouvelleCle,
      resetUploadState: true,
    );

    final added = await draftService.addDraft(draft);
    if (added) {
      _activeDraftId = draft.id;
      _uploadIdempotenceKey = nouvelleCle;
      _uploadInterromptu = false;
      await _loadDraftsList();
    } else if (draftService.lastStorageError != null) {
      SnackbarService.show(draftService.lastStorageError!, isError: true);
    }
  }

  /// Affiche l'erreur de stockage audio (quota IndexedDB, stockage bloqué…)
  /// au lieu de perdre le brouillon silencieusement.
  void _showStorageErrorIfAny(AudioDraftService service) {
    final error = service.lastStorageError;
    if (error != null && error.isNotEmpty) {
      SnackbarService.show(error, isError: true);
    }
  }

  void _onRecordingError(String error) {
    SnackbarService.show('❌ Erreur d\'enregistrement: $error', isError: true);
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {
        _recordDuration++;
      });
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  String _formatDuration(int seconds) {
    final minutes = seconds ~/ 60;
    final remainingSeconds = seconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}';
  }

  String _formatDureeLecture(Duration duree) {
    final minutes = duree.inMinutes.remainder(60);
    final secondes = duree.inSeconds.remainder(60);
    return '${minutes.toString().padLeft(2, '0')}:'
        '${secondes.toString().padLeft(2, '0')}';
  }

  /// Progression de lecture (tâche 79) : position réelle remontée par le
  /// lecteur, durée des métadonnées. Affiché uniquement quand une durée est
  /// connue ou qu'une lecture a commencé.
  Widget _buildLectureProgression() {
    final duree = _audioDuration > Duration.zero
        ? _audioDuration
        : Duration(seconds: _recordDuration);
    if (duree <= Duration.zero &&
        _audioPosition <= Duration.zero &&
        !_isPlaying &&
        !_isAudioLoading) {
      return const SizedBox.shrink();
    }

    final valeur = duree > Duration.zero
        ? (_audioPosition.inMilliseconds / duree.inMilliseconds).clamp(0.0, 1.0)
        : null;

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Text(
            _formatDureeLecture(_audioPosition),
            style: const TextStyle(color: AppTheme.textLight, fontSize: 12),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: LinearProgressIndicator(
                value: valeur,
                minHeight: 4,
                backgroundColor: Colors.grey.shade200,
                color: AppTheme.success,
              ),
            ),
          ),
          Text(
            duree > Duration.zero ? _formatDureeLecture(duree) : '--:--',
            style: const TextStyle(color: AppTheme.textLight, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Future<void> _selectCourse() async {
    final selectedCourse = await Navigator.of(context).push<Course>(
      MaterialPageRoute(
        builder: (ctx) => CourseSelectionScreen(
          onCourseSelected: (course) {
            Navigator.of(ctx).pop(course);
          },
        ),
      ),
    );

    if (selectedCourse != null && mounted) {
      setState(() {
        _selectedCourse = selectedCourse;
        _autoResolvedProfessorName = null;
        _autoResolvedProfessorId = null;
        _selectedProfesseur = null;
        _professorNameController.clear();
        _isResolvingProfessor = true;
      });
      SnackbarService.show('✅ Cours sélectionné: ${selectedCourse.nom}',
          isError: false);

      // Auto-résoudre le professeur via Dispense (Objectif 7)
      try {
        final result = await _apiService.resolveProfessor(selectedCourse.id);
        if (!mounted) return;
        if (result['found'] == true && result['professor'] != null) {
          final prof = result['professor'] as Map<String, dynamic>;
          setState(() {
            _autoResolvedProfessorName = prof['name'] as String?;
            _autoResolvedProfessorId = prof['professeur_fk'] as int?;
            _isResolvingProfessor = false;
          });
        } else {
          setState(() => _isResolvingProfessor = false);
        }
      } catch (_) {
        if (mounted) setState(() => _isResolvingProfessor = false);
      }
    }
  }

  /// Sélectionner un fichier audio depuis l'appareil
  Future<void> _pickAudioFile() async {
    try {
      // `FileType.audio` EST UN PIÈGE SUR iOS — NE PAS Y REVENIR.
      //
      // Sur iOS, ce type n'ouvre PAS les Fichiers : file_picker présente le
      // sélecteur de la BIBLIOTHÈQUE MUSICALE (MPMediaPickerController). Or
      // toucher à la bibliothèque musicale exige une déclaration de confidentialité,
      // et sans elle iOS tue l'application — c'est ce plantage, relevé sur
      // l'iPhone :
      //
      //   termination: namespace "TCC"
      //   "The app's Info.plist must contain an NSAppleMusicUsageDescription key"
      //
      // Deux raisons de préférer `FileType.custom` :
      //   1. il ouvre le sélecteur de DOCUMENTS (Fichiers, iCloud, Téléchargements),
      //      qui est ce qu'on veut pour un cours enregistré — le sélecteur
      //      Musique, lui, ne montre que la musique synchronisée ;
      //   2. il ne demande AUCUNE autorisation : plus de risque de plantage TCC.
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'mp3',
          'm4a',
          'aac',
          'wav',
          'ogg',
          'opus',
          'amr',
          'flac',
          'caf',
          'webm',
        ],
        allowMultiple: false,
        // Sur Web, le fichier est fourni en mémoire (pas de chemin local).
        withData: kIsWeb,
      );

      if (result == null || result.files.isEmpty) return;

      // Nouvelle importation = nouvelle intention de brouillon.
      _draftIntentionallyDiscarded = false;

      final pickedFile = result.files.first;

      // Feedback immédiat dès que le fichier est sélectionné
      if (mounted) {
        setState(() => _isImporting = true);
        SnackbarService.show(
          '⏳ Importation de "${pickedFile.name}"...',
          isError: false,
        );
      }

      if (kIsWeb ? pickedFile.bytes == null : pickedFile.path == null) {
        if (mounted) setState(() => _isImporting = false);
        SnackbarService.show('Impossible de lire le fichier', isError: true);
        return;
      }

      // Lire les bytes du fichier (mémoire sur Web, fichier sur mobile)
      final bytes = kIsWeb
          ? pickedFile.bytes!
          : await File(pickedFile.path!).readAsBytes();

      if (bytes.isEmpty) {
        if (mounted) setState(() => _isImporting = false);
        SnackbarService.show('Le fichier est vide', isError: true);
        return;
      }

      // Validation du contenu réel : aucun fichier vidéo n'entre dans la
      // file d'attente, même renommé avec une extension audio.
      final validation = validateAudioFileForImport(
        bytes,
        pickedFile.name,
        mimeType: pickedFile.extension != null
            ? mimeAudioDepuisExtension(pickedFile.extension)
            : null,
      );
      if (!validation.accepted) {
        if (mounted) setState(() => _isImporting = false);
        SnackbarService.show(
          validation.isVideo
              ? "Ce fichier vidéo n'est pas accepté. Veuillez sélectionner un fichier audio."
              : (validation.reason ??
                  'Format audio non pris en charge. Sélectionnez un fichier audio.'),
          isError: true,
        );
        return;
      }

      // Tâche 79 — le MIME vient d'abord du CONTENU (signature binaire).
      // Un fichier nommé `.aac` qui contient du MP4 doit être lu comme
      // `audio/mp4`, sinon Safari refuse la lecture.
      final mimeType = mimeAudioEffectif(
        bytes,
        mimeAudioDepuisExtension(pickedFile.extension),
      );

      // Durée réelle à partir des métadonnées du fichier.
      const int maxDurationSeconds = 10800; // 3 heures = 180 minutes
      final duration = await _player.durationOf(bytes, mimeType);

      if (duration != null) {
        final totalSeconds = duration.inSeconds;
        final totalMinutes = totalSeconds / 60.0;
        print('🎵 [Flutter] Fichier audio sélectionné: ${pickedFile.name}');
        print('🎵 [Flutter] Durée brute (Duration): $duration');
        print('🎵 [Flutter] Durée en secondes: $totalSeconds');
        print(
            '🎵 [Flutter] Durée en minutes: ${totalMinutes.toStringAsFixed(2)}');
        print(
            '🎵 [Flutter] Limite max: ${maxDurationSeconds}s (${maxDurationSeconds ~/ 60}min)');
      } else {
        print(
          '⚠️ [Flutter] Durée illisible pour ${pickedFile.name} : le fichier '
          'est conservé, la durée sera affichée comme inconnue.',
        );
      }

      if (duration != null && duration.inSeconds > maxDurationSeconds) {
        if (mounted) setState(() => _isImporting = false);
        SnackbarService.show(
          'La durée de l\'audio ne doit pas dépasser 3 heures (${_formatDuration(duration.inSeconds)} détecté)',
          isError: true,
        );
        return;
      }

      setState(() {
        _recordedBytes = bytes;
        _recordedFilePath = kIsWeb ? null : pickedFile.path;
        _recordedMimeType = mimeType;
        _recordDuration = duration?.inSeconds ?? 0;
        _recordingState = RecordingState.stopped;
        _isFileUploaded = true;
        _uploadedFileName = pickedFile.name;
        _isImporting = false;
      });

      // Tâche 58 : le fichier importé est immédiatement persisté comme
      // brouillon, avec sa clé d'idempotence, pour survivre à un
      // verrouillage ou à un redémarrage pendant l'envoi.
      _pendingDraftSave = _autoSaveDraft(bytes, mimeType);

      SnackbarService.show(
        '✅ Fichier importé avec succès: ${pickedFile.name}',
        isError: false,
      );
    } catch (e) {
      if (mounted) setState(() => _isImporting = false);
      SnackbarService.show('❌ Erreur lors de l\'importation: $e',
          isError: true);
    }
  }

  /// Supprimer le fichier audio uploadé et remettre en mode enregistrement
  void _clearUploadedFile() {
    _stopPlayback();
    setState(() {
      _recordedBytes = null;
      _recordedFilePath = null;
      _recordedMimeType = null;
      _recordDuration = 0;
      _recordingState = RecordingState.idle;
      _isFileUploaded = false;
      _uploadedFileName = null;
      _uploadIdempotenceKey = null;
      _uploadInterromptu = false;
    });
  }

  Future<bool> _avertissementEnregistrementWeb() async {
    final wakeLockSupporte = WakeLockService.instance.isSupported;
    final choix = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text(
            'Gardez votre téléphone éveillé pendant l\'enregistrement'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pour éviter toute interruption ou perte de votre audio, votre écran '
                'doit rester allumé et l\'application ouverte pendant toute la durée '
                'de l\'enregistrement.\n\n'
                'Si vous verrouillez votre téléphone ou quittez l\'application, votre '
                'enregistrement risque de s\'interrompre. Nous vous recommandons de '
                'garder votre téléphone déverrouillé jusqu\'à la fin.',
              ),
              if (!wakeLockSupporte) ...[
                const SizedBox(height: 12),
                const Text(
                  'Votre navigateur ne prend pas en charge le maintien automatique '
                  'de l\'écran allumé (Wake Lock). Pensez à désactiver la veille '
                  'automatique ou à garder l\'écran actif manuellement.',
                  style: TextStyle(fontSize: 12.5, color: Colors.deepOrange),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Vous souhaitez verrouiller votre téléphone ?',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Utilisez l\'application d\'enregistrement audio de votre téléphone. '
                'Vous pourrez ensuite revenir dans Muhtasari+ et importer le fichier '
                'audio pour lancer sa transcription et la génération du résumé.',
                style: TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('annuler'),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('alternative'),
            child: const Text('Utiliser le microphone de mon téléphone'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop('ok'),
            child: const Text('OK, commencer l\'enregistrement'),
          ),
        ],
      ),
    );
    if (choix == 'alternative') {
      if (!mounted) return false;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enregistrer avec votre téléphone'),
          content: const Text(
            'Ouvrez l\'application d\'enregistrement audio de votre appareil, '
            'enregistrez votre cours, puis revenez ici. Appuyez sur « Importer un '
            'fichier audio » pour choisir l\'enregistrement : il suivra le traitement '
            'habituel (transcription, résumé, QCM).',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Fermer'),
            ),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                _pickAudioFile();
              },
              icon: const Icon(Icons.audio_file_rounded),
              label: const Text('Importer un fichier audio'),
            ),
          ],
        ),
      );
      return false;
    }
    return choix == 'ok';
  }

  Future<void> _startRecording() async {
    if (_selectedCourse == null) {
      SnackbarService.show('⚠️ Veuillez d\'abord sélectionner un cours',
          isError: true);
      return;
    }

    // Nouvel enregistrement = nouvelle intention de brouillon.
    _draftIntentionallyDiscarded = false;

    // Vérifier la limite de brouillons avant d'enregistrer
    if (await AudioDraftService().isFull()) {
      SnackbarService.show(
        '⚠️ Limite de ${AudioDraftService.maxDrafts} brouillons atteinte. '
        'Envoyez ou supprimez un brouillon avant d\'en créer un nouveau.',
        isError: true,
      );
      return;
    }

    if (kIsWeb) {
      final confirme = await _avertissementEnregistrementWeb();
      if (!confirme) return;
    }

    // Le service de premier plan est démarré AVANT le micro : Android 14+
    // refuse de convertir un service en type microphone une fois l'accès micro
    // déjà consommé par une application qui passe en arrière-plan. Il doit
    // être actif pendant que l'application est encore au premier plan.
    if (!kIsWeb) {
      await BackgroundTaskService.demarrer(
        titre: 'Enregistrement en cours',
        texte: 'Votre cours est enregistré, même en arrière-plan.',
      );
    }

    final success = await _audioRecorder.startRecording();

    if (!success) {
      if (!kIsWeb) await BackgroundTaskService.arreter();
      SnackbarService.show('❌ Impossible de démarrer l\'enregistrement',
          isError: true);
      return;
    }
  }

  Future<void> _stopRecording() async {
    await _audioRecorder.stopRecording();
    // L'enregistrement est terminé : plus rien à protéger de la mise en
    // arrière-plan (tâche 40). L'envoi, lui, a son propre service — voir
    // _uploadAudio, qui le relance avec sa propre notification.
    if (!kIsWeb) {
      await BackgroundTaskService.arreter();
    }
  }

  Future<void> _pauseRecording() async {
    await _audioRecorder.pauseRecording();
  }

  Future<void> _resumeRecording() async {
    await _audioRecorder.resumeRecording();
  }

  /// Tâche 79 — lecture via le service commun.
  ///
  /// Le service choisit le moteur : `HTMLAudioElement` sur Web (flux, MIME
  /// réel, durée des métadonnées) et `audioplayers` sur mobile (fichier
  /// temporaire avec extension, car AVPlayer en a besoin).
  Future<void> _playAudioBytes(Uint8List bytes, String? mimeType) async {
    await _player.playBytes(bytes, mimeType);
  }

  Future<void> _playRecording() async {
    if (_recordedBytes == null || _recordedBytes!.isEmpty) {
      SnackbarService.show('❌ Aucun audio à lire', isError: true);
      return;
    }

    setState(() => _isAudioLoading = true);
    // Sur mobile, jouer le fichier déjà écrit (sans recopier 60 Mo en
    // temporaire) ; sur Web, les octets sont la seule source disponible.
    final chemin = _recordedFilePath;
    if (!kIsWeb &&
        chemin != null &&
        chemin.isNotEmpty &&
        File(chemin).existsSync()) {
      await _player.playFile(chemin, mimeType: _recordedMimeType);
    } else {
      await _playAudioBytes(_recordedBytes!, _recordedMimeType);
    }
  }

  /// Lecture d'un enregistrement sauvegardé
  Future<void> _playSavedRecording(SavedRecording recording) async {
    setState(() => _isAudioLoading = true);
    await _playAudioBytes(recording.bytes, recording.mimeType);
  }

  /// Arrêter la lecture audio
  Future<void> _stopPlayback() async {
    try {
      await _player.stop();

      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _isAudioLoading = false;
        _audioPosition = Duration.zero;
      });
    } catch (e) {
      print('❌ Erreur arrêt lecture: $e');
    }
  }

  /// Ajouter un enregistrement à la liste sauvegardée
  void _addSavedRecording(SavedRecording recording) {
    setState(() {
      _savedRecordings.insert(0, recording);

      // Limiter à 5 enregistrements maximum
      if (_savedRecordings.length > maxSavedRecordings) {
        _savedRecordings = _savedRecordings.take(maxSavedRecordings).toList();
      }
    });
  }

  /// Supprimer un enregistrement sauvegardé
  void _removeSavedRecording(String recordingId) {
    setState(() {
      _savedRecordings.removeWhere((recording) => recording.id == recordingId);
    });
  }

  Future<bool?> _showUploadWarningDialog(String message) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.cloud_upload_rounded),
        title: const Text('Envoi de l\'enregistrement'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Plus tard (garder en brouillon)'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Continuer l\'envoi'),
          ),
        ],
      ),
    );
  }

  Future<void> _uploadRecording() async {
    // Valider le formulaire
    if (!_formKey.currentState!.validate()) {
      SnackbarService.show('❌ Veuillez remplir tous les champs obligatoires',
          isError: true);
      return;
    }

    if (_recordedBytes == null) {
      SnackbarService.show('❌ Aucun enregistrement audio', isError: true);
      return;
    }

    if (_selectedCourse == null) {
      SnackbarService.show('❌ Veuillez sélectionner un cours', isError: true);
      return;
    }

    // Vérifier le droit de génération AVANT d'envoyer des mégaoctets :
    // un refus de quota/abonnement ne doit jamais apparaître comme une
    // coupure réseau au milieu du transfert.
    try {
      final quota = await _apiService.getSummaryQuota();
      if (quota['peut_generer'] == false) {
        if (!mounted) return;
        final message = quota['message_blocage']?.toString() ??
            'Abonnement ou période d\'essai requis pour générer un résumé.';
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Génération indisponible'),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Fermer'),
              ),
            ],
          ),
        );
        return;
      }
    } catch (_) {
      // Si le contrôle est injoignable, l'upload garde son propre contrôle
      // serveur ; on ne bloque pas pour une erreur réseau transitoire.
    }

    // ── TÂCHE 58 — PERSISTER L'IDENTITÉ DE L'ENVOI AVANT LE TRANSFERT ──────
    // Le brouillon (fichier + métadonnées + clé d'idempotence) doit exister
    // AVANT que l'application puisse être suspendue ou tuée. Une reprise
    // réutilise alors la même clé : le serveur reconnaît l'audio déjà reçu et
    // ne crée pas de doublon.
    _draftIntentionallyDiscarded = false;
    await _persistCurrentFormAsDraft();
    if (_activeDraftId != null) {
      final draft = await AudioDraftService().getDraft(_activeDraftId!);
      _uploadIdempotenceKey = draft?.idempotenceKey ?? _uploadIdempotenceKey;
    }
    _uploadIdempotenceKey ??= AudioDraftService.nouvelleCleIdempotence();
    _envoiPasseEnArrierePlan = false;
    _uploadInterromptu = false;

    // Harmonisation 2026-11-14 — le même avertissement est affiché AVANT
    // l'envoi sur Android, iOS et PWA. Un seul texte, aucune promesse de
    // continuité en arrière-plan.
    if (!_uploadWarningAccepted) {
      final accepted = await _showUploadWarningDialog(audioUploadWarningText);
      if (accepted != true) {
        if (mounted) {
          SnackbarService.show(
            'Enregistrement conservé en brouillon. '
            'Vous pourrez l\'envoyer plus tard.',
          );
        }
        return;
      }
      _uploadWarningAccepted = true;
    }

    if (!mounted) return;
    setState(() {
      _isUploading = true;
      _uploadProgress = 0;
      _uploadSpeed = 0;
      _estimatedSecondsRemaining = 0;
      _uploadStartTime = DateTime.now();
    });

    if (_activeDraftId != null) {
      await AudioDraftService().setUploadState(_activeDraftId!, 'uploading');
    }

    int? sessionId;

    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = _isFileUploaded && _uploadedFileName != null
          ? _uploadedFileName!
          : 'session_${_selectedCourse!.id}_$timestamp.webm';
      final summaryTitle = _titleController.text.trim();
      final summaryPrice = _afficherPrix
          ? (double.tryParse(_priceController.text.trim()) ?? 0.0)
          : 0.0;

      // Logs de debug avant upload
      print('🚀 [Flutter Upload] Préparation upload audio:');
      print('   - Fichier: $fileName');
      print(
          '   - Taille: ${_recordedBytes!.length} bytes (${(_recordedBytes!.length / 1024 / 1024).toStringAsFixed(2)} MB)');
      print('   - MIME: ${_recordedMimeType ?? "audio/wav"}');
      print(
          '   - Durée: ${_recordDuration}s (${(_recordDuration / 60).toStringAsFixed(2)}min)');
      print('   - Limite max: 10800s (180min)');
      print(
          '   - Statut durée: ${_recordDuration <= 10800 ? "✅ Valide" : "❌ Trop longue"}');

      // Identifier le cours LOCAL (SQLite) : un brouillon restauré ou un
      // ancien cours ne porte pas toujours clientId/serverId en mémoire.
      // Sans cela, l'id SQLite était envoyé comme course_id Django → 403
      // « Vous n'avez pas accès à ce cours ».
      String? localClientId = _selectedCourse!.clientId;
      int? serverCourseId = _selectedCourse!.serverId;
      if (localClientId == null) {
        try {
          final rows = await PersonalCourseService().listCoursesLocal();
          for (final row in rows) {
            final lid = (row['local_id'] as num?)?.toInt();
            final sid = (row['server_id'] as num?)?.toInt();
            if (lid == _selectedCourse!.id ||
                (sid != null && sid == _selectedCourse!.serverId) ||
                row['nom']?.toString() == _selectedCourse!.nom) {
              localClientId = row['client_id']?.toString();
              serverCourseId ??= sid;
              break;
            }
          }
        } catch (_) {}
      }
      final estCoursLocal = localClientId != null && localClientId.isNotEmpty;
      final metadata = <String, dynamic>{
        if (!estCoursLocal)
          'course_id': serverCourseId ??
              _selectedCourse!.serverId ??
              _selectedCourse!.id,
        if (estCoursLocal) 'local_course_client_id': localClientId,
        if (estCoursLocal) 'local_course_nom': _selectedCourse!.nom,
        'title': 'Session ${_selectedCourse!.nom}',
        'description':
            'Enregistrement de session pour le cours ${_selectedCourse!.nom}',
        'summary_title': summaryTitle,
        'summary_price': summaryPrice.toString(),
        'audio_duration': _recordDuration.toString(),
      };
      // Envoyer l'université du cours (restaurée depuis le brouillon) pour que
      // le backend puisse s'en servir en secours si le profil n'en a pas.
      if (_selectedCourse?.universiteFk != null) {
        metadata['universite_id'] = _selectedCourse!.universiteFk;
      }

      // LE MÊME SERVICE, POUR L'ENVOI (tâche 40). Sans lui, Android peut geler
      // le processus en plein transfert : un envoi de 65 Mo qui dure cinq
      // minutes survivrait mal à un verrouillage d'écran. La notification
      // change simplement de texte, puisque c'est le même service qui tourne.
      if (!kIsWeb) {
        await BackgroundTaskService.demarrer(
          titre: 'Envoi en cours',
          texte: 'Votre enregistrement est envoyé au serveur.',
        );
      }

      // Tâche 59 : l'envoi est confié au service applicatif. Ce widget peut
      // être détruit (retour, navigation, arrière-plan) sans interrompre le
      // transfert ; le service possède l'état, la progression et la reprise.
      final draftExistant = _activeDraftId != null
          ? await AudioDraftService().getDraft(_activeDraftId!)
          : null;
      final draftPourEnvoi = draftExistant ??
          _buildDraftFromCurrent(
            id: 'direct_${DateTime.now().millisecondsSinceEpoch}',
            bytes: _recordedBytes!,
            mimeType: _recordedMimeType ?? 'audio/m4a',
            idempotenceKey: _uploadIdempotenceKey,
            audioFilePath: _recordedFilePath,
          );

      final response = await AudioUploadService.instance.demarrer(
        draft: draftPourEnvoi,
        audioBytes: _recordedBytes!,
        fileName: fileName,
        mimeType: _recordedMimeType ?? 'audio/wav',
        metadata: metadata,
        onProgress: (sent, total) {
          if (total > 0) {
            final now = DateTime.now();
            final elapsed = _uploadStartTime != null
                ? now.difference(_uploadStartTime!).inMilliseconds / 1000.0
                : 0.0;

            double speed = 0;
            int remainingSeconds = 0;

            if (elapsed > 0) {
              speed = (sent / 1024.0) / elapsed; // KB/s
              final remainingBytes = total - sent;
              if (speed > 0) {
                remainingSeconds = (remainingBytes / 1024.0 / speed).round();
              }
            }

            // Upload phase: 0-80%
            final uploadPercent = (sent / total) * 80;

            // L'utilisateur peut avoir quitté l'écran : le transfert continue,
            // mais on ne met à jour que si le State existe encore.
            if (mounted) {
              setState(() {
                _uploadIndeterminate = false;
                _uploadStatusMessage = 'Envoi en cours…';
                _uploadProgress = uploadPercent.round();
                _uploadSpeed = speed;
                _estimatedSecondsRemaining = remainingSeconds;
              });
            }
          }
        },
      );

      // Get session ID from response
      sessionId = response['session']?['id'];

      // Upload complete - show 100% briefly
      if (mounted) {
        setState(() {
          _uploadProgress = 100;
        });
        await Future.delayed(const Duration(milliseconds: 500));
      }

      // Start polling for status in background (non-blocking)
      if (sessionId != null && mounted) {
        _pollProcessingStatus(sessionId);
      }

      // Afficher un dialogue clair de confirmation
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(Icons.check_circle, color: Colors.green, size: 48),
            title: Text(kIsWeb
                ? 'Enregistrement envoyé'
                : 'Session enregistrée avec succès'),
            content: Text(
              kIsWeb
                  ? audioUploadSuccessText
                  : 'Votre audio est en cours de traitement.\n\n'
                      'Pour voir le résultat, allez dans Accueil puis cliquez '
                      'sur l\'icône en haut à droite (🎙️) pour accéder à vos sessions audio.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Compris'),
              ),
            ],
          ),
        );
      }

      // Créer un enregistrement sauvegardé
      final savedRecording = SavedRecording(
        id: timestamp.toString(),
        bytes: Uint8List.fromList(_recordedBytes!),
        mimeType: _recordedMimeType ?? 'audio/webm',
        fileName: fileName,
        course: _selectedCourse!,
        createdAt: DateTime.now(),
        duration: _recordDuration,
      );

      // Ajouter à la liste des enregistrements sauvegardés
      _addSavedRecording(savedRecording);

      // Supprimer le brouillon local après envoi réussi — uniquement celui
      // correspondant à l'audio envoyé. Jamais un autre brouillon sans
      // action explicite de l'utilisateur.
      if (_activeDraftId != null) {
        // Confirmation serveur reçue : le brouillon peut disparaître. On
        // marque d'abord `uploaded` pour qu'une reprise concurrente (au cas
        // où la suppression échouerait) sache que le transfert est terminé.
        await AudioDraftService().setUploadState(
          _activeDraftId!,
          'uploaded',
          sessionId: sessionId is int ? sessionId : null,
        );
        await AudioDraftService().deleteDraft(_activeDraftId!);
        _activeDraftId = null;
      }
      _uploadIdempotenceKey = null;
      _uploadInterromptu = false;
      await _loadDraftsList();
      print('🗑️ AudioDraft: brouillon supprimé après upload réussi');

      // Réinitialiser l'enregistrement en cours (si l'écran est encore monté)
      if (mounted) {
        setState(() {
          _recordedBytes = null;
          _recordedFilePath = null;
          _recordedMimeType = null;
          _recordDuration = 0;
          _recordingState = RecordingState.idle;
          _selectedCourse = null;
          _isPlaying = false;
          _isFileUploaded = false;
          _uploadedFileName = null;
          _titleController.clear();
          _priceController.text = _minimumPrice.toStringAsFixed(0);
        });
      }

      // Arrêter la lecture si en cours
      _stopPlayback();
    } catch (e) {
      // Tâche 58 — DISTINGUER UNE VRAIE PANNE D'UN ENVOI INTERROMPU PAR LE
      // SYSTÈME. Si l'application est passée en arrière-plan pendant le
      // transfert, un échec au retour n'est PAS une erreur réseau définitive :
      // le fichier reste sur disque, le brouillon passe en `pending` et
      // l'utilisateur peut relancer l'envoi depuis cette page.
      final interrompuParLeSysteme = _envoiPasseEnArrierePlan ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;

      if (_activeDraftId != null) {
        await AudioDraftService().setUploadState(
          _activeDraftId!,
          interrompuParLeSysteme ? 'pending' : 'failed',
        );
      }

      if (interrompuParLeSysteme) {
        _uploadInterromptu = true;

        // Harmonisation 2026-11-14 — le message affiché reste neutre, sans
        // promesse de poursuite en arrière-plan. Le statut natif sert
        // uniquement à décider d'une reprise technique côté application.
        String? tacheNative;
        if (_activeDraftId != null) {
          final brouillon = await AudioDraftService().getDraft(_activeDraftId!);
          tacheNative = brouillon?.nativeTaskId;
        }
        final statut = tacheNative == null
            ? null
            : await background_upload.statutTacheArrierePlan(tacheNative);
        final natifActif = statut == 'running' ||
            statut == 'enqueued' ||
            statut == 'waitingToRetry' ||
            statut == 'paused' ||
            statut == 'complete';

        if (mounted) {
          // Harmonisation 2026-11-14 — message neutre, identique quelle que
          // soit la plateforme ; aucune promesse de poursuite en arrière-plan.
          SnackbarService.show(
            'Envoi interrompu — le fichier et le brouillon sont conservés. '
            'Rouvrez cette page pour relancer l\'envoi.',
            isError: false,
          );
        }

        // Reprogrammation automatique uniquement lorsque le moteur natif
        // (iOS/Android) garantit la continuité. Sur Web, on laisse
        // l'utilisateur relancer depuis le brouillon : réappeler l'envoi
        // annulerait une Background Fetch encore active.
        if (!kIsWeb &&
            natifActif &&
            mounted &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted && !_isUploading && _recordedBytes != null) {
              _uploadInterromptu = false;
              _uploadRecording();
            }
          });
        }
      } else {
        _uploadInterromptu = false;
        if (mounted) {
          SnackbarService.show(
            '❌ Erreur d\'upload: ${ApiService.getErrorMessage(e)}',
            isError: true,
          );
        }
      }
    } finally {
      // L'envoi est terminé — abouti ou non : plus rien à maintenir vivant
      // (tâche 40). Le `finally` garantit l'arrêt même en cas d'erreur, sinon
      // la notification resterait à l'écran indéfiniment.
      _envoiPasseEnArrierePlan = false;
      _uploadWarningAccepted = false;
      if (!kIsWeb) {
        await BackgroundTaskService.arreter();
      }
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AudioUploadService.instance.active.removeListener(_onUploadServiceState);
    _pulseController.dispose();
    _titleController.dispose();
    _priceController.dispose();
    _professorNameController.dispose();
    // Sauvegarde d'urgence si l'écran est démonté pendant un enregistrement
    // (fire-and-forget : jamais de perte audio, même si le stop arrive après).
    if (_audioRecorder.isRecording) {
      final pendingPath = _audioRecorder.currentPath;
      _emergencySaveOnExit(pendingPath);
    }
    // Ne pas disposer le recorder car c'est un singleton - juste reset
    _audioRecorder.reset();
    // Le lecteur est un singleton partagé : on l'arrête, sans le détruire.
    _player.stop();
    _stopTimer();
    super.dispose();
  }

  /// Quitte proprement l'écran : stoppe un enregistrement en cours (ce qui
  /// déclenche l'auto-sauvegarde du brouillon), attend la fin de la sauvegarde,
  /// persiste les métadonnées courantes dans le brouillon actif, puis ferme.
  Future<void> _handleExit() async {
    if (_isExiting) return;
    _isExiting = true;
    final navigator = Navigator.of(context);

    // 1. Stopper un enregistrement en cours → l'auto-sauvegarde se déclenche.
    if (_audioRecorder.isRecording) {
      await _audioRecorder.stopRecording();
    }

    // 2. Attendre la fin de l'auto-sauvegarde du brouillon.
    if (_pendingDraftSave != null) {
      await _pendingDraftSave;
    }

    // 3. Persister l'état courant du formulaire (titre, cours, prof, audio).
    await _persistCurrentFormAsDraft();

    if (!mounted) return;
    navigator.pop();
  }

  /// Persiste l'état courant du formulaire dans le brouillon actif.
  /// Si aucun brouillon n'est actif mais qu'un audio existe en mémoire
  /// (fichier importé, enregistrement bloqué par la limite), il est
  /// sauvegardé comme nouveau brouillon tant que la limite le permet.
  Future<void> _persistCurrentFormAsDraft() async {
    if (_isUploading) return;
    if (_recordedBytes == null || _recordedBytes!.isEmpty) return;
    // Brouillon actif supprimé explicitement : ne pas le recréer à la sortie.
    if (_draftIntentionallyDiscarded) return;

    _ownerPhone ??= await StorageService().getRegisteredPhone();
    final draftService = AudioDraftService();

    if (_activeDraftId != null) {
      final existing = await draftService.getDraft(_activeDraftId!);
      if (existing != null) {
        // Sauvegarde de sortie : conserver la clé d'envoi en cours.
        _uploadIdempotenceKey ??= existing.idempotenceKey;
        await draftService.updateDraft(_buildDraftFromCurrent(
          id: existing.id,
          bytes: _recordedBytes!,
          mimeType: _recordedMimeType ?? 'audio/m4a',
          createdAt: existing.createdAt,
          base: existing,
          idempotenceKey: _uploadIdempotenceKey,
        ));
        _showStorageErrorIfAny(draftService);
      }
      return;
    }

    // Aucun brouillon actif : sauvegarder l'audio (ex: fichier importé).
    if (await draftService.isFull()) {
      SnackbarService.show(
        '⚠️ Limite de ${AudioDraftService.maxDrafts} brouillons atteinte. '
        'L\'audio ne sera pas conservé.',
        isError: true,
      );
      return;
    }

    final cle =
        _uploadIdempotenceKey ?? AudioDraftService.nouvelleCleIdempotence();
    final draft = _buildDraftFromCurrent(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      bytes: _recordedBytes!,
      mimeType: _recordedMimeType ?? 'audio/m4a',
      idempotenceKey: cle,
    );

    final added = await draftService.addDraft(draft);
    if (added) {
      _activeDraftId = draft.id;
      _uploadIdempotenceKey = cle;
      await _loadDraftsList();
    } else if (draftService.lastStorageError != null) {
      SnackbarService.show(draftService.lastStorageError!, isError: true);
    }
  }

  /// Sauvegarde d'urgence (écran déjà démonté pendant un enregistrement) :
  /// stoppe le recorder, relit le fichier temp et crée le brouillon.
  /// Ne dépend pas de `mounted` — les callbacks sont ignorés à ce stade.
  Future<void> _emergencySaveOnExit(String? pendingPath) async {
    try {
      await _audioRecorder.stopRecording();
      if (kIsWeb) {
        // Sur Web, les octets de l'enregistrement sont déjà en mémoire et
        // partent dans IndexedDB ; il n'existe pas de fichier temporaire.
        final bytes = _recordedBytes;
        if (bytes == null || bytes.isEmpty) return;
        await _autoSaveDraft(bytes, _recordedMimeType ?? 'audio/webm');
        return;
      }
      if (pendingPath == null) return;
      final file = File(pendingPath);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      final mime = pendingPath.endsWith('.wav')
          ? 'audio/wav'
          : pendingPath.endsWith('.m4a')
              ? 'audio/mp4'
              : 'audio/mpeg';
      await _autoSaveDraft(bytes, mime);
    } catch (e) {
      print('⚠️ AudioDraft: sauvegarde d\'urgence échouée: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    // PopScope : toute sortie (flèche, bouton retour système, geste)
    // passe par [_handleExit] pour ne jamais perdre un brouillon.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleExit();
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SingleChildScrollView(
          child: Column(
            children: [
              // Header bleu courbé
              Container(
                padding: EdgeInsets.only(
                    top: topPadding + 8, left: 20, right: 20, bottom: 20),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppTheme.primaryBlueDark,
                      AppTheme.primaryBlue,
                      AppTheme.primaryBlueLight
                    ],
                  ),
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(24),
                    bottomRight: Radius.circular(24),
                  ),
                ),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => _handleExit(),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.arrow_back_rounded,
                            color: Colors.white, size: 22),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      'Enregistrement Audio',
                      style: theme.textTheme.titleLarge?.copyWith(
                          color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      // Sélection de cours (obligatoire)
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: AppTheme.softShadow,
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: (_selectedCourse != null
                                      ? AppTheme.success
                                      : AppTheme.primaryBlue)
                                  .withOpacity(0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              Icons.school_rounded,
                              color: _selectedCourse != null
                                  ? AppTheme.success
                                  : AppTheme.primaryBlue,
                              size: 20,
                            ),
                          ),
                          title: Text(
                              _selectedCourse?.nom ?? 'Sélectionner un cours *',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                  color: AppTheme.textPrimary)),
                          subtitle: _selectedCourse != null
                              ? Text(
                                  '${_selectedCourse!.universiteDisplay} - ${_selectedCourse!.filiereDisplay}',
                                  style: const TextStyle(
                                      color: AppTheme.textLight, fontSize: 12))
                              : const Text('Obligatoire',
                                  style: TextStyle(
                                      color: AppTheme.error, fontSize: 12)),
                          trailing: const Icon(Icons.chevron_right_rounded,
                              color: AppTheme.textLight),
                          onTap: _selectCourse,
                        ),
                      ),

                      const SizedBox(height: 16),

                      // Titre du résumé (obligatoire)
                      TextFormField(
                        controller: _titleController,
                        decoration: InputDecoration(
                          labelText: 'Titre du résumé *',
                          hintText: 'Ex: Chapitre 1 - Introduction',
                          prefixIcon: const Icon(Icons.title),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          filled: true,
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Le titre est obligatoire';
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: 16),

                      // Prix du résumé : réservé au catalogue partagé CP. Le
                      // parcours personnel est couvert par l'abonnement.
                      if (_afficherPrix) ...[
                        TextFormField(
                          controller: _priceController,
                          decoration: InputDecoration(
                            labelText: 'Prix du résumé (CDF) *',
                            hintText:
                                'Prix minimum : ${_minimumPrice.toStringAsFixed(0)} CDF',
                            prefixIcon: const Icon(Icons.attach_money),
                            suffixText: 'CDF',
                            helperText:
                                'Prix minimum : ${_minimumPrice.toStringAsFixed(0)} CDF. Les résumés gratuits ne sont pas autorisés.',
                            helperMaxLines: 2,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            filled: true,
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Le prix est obligatoire';
                            }
                            final price = double.tryParse(value);
                            if (price == null) {
                              return 'Entrez un prix valide (nombre)';
                            }
                            if (price < _minimumPrice) {
                              return 'Le prix minimum est ${_minimumPrice.toStringAsFixed(0)} CDF';
                            }
                            return null;
                          },
                        ),
                      ],

                      const SizedBox(height: 16),

                      const SizedBox(height: 16),

                      // Bouton d'import de fichier audio (visible uniquement si pas en cours d'enregistrement)
                      if (!_isFileUploaded &&
                          _recordingState == RecordingState.idle &&
                          _recordedBytes == null)
                        Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: _isImporting
                                  ? AppTheme.primaryBlue.withOpacity(0.6)
                                  : AppTheme.primaryBlue.withOpacity(0.3),
                              width: 1.5,
                            ),
                            borderRadius: BorderRadius.circular(14),
                            color: _isImporting
                                ? AppTheme.primaryBlue.withOpacity(0.08)
                                : AppTheme.primaryBlue.withOpacity(0.05),
                          ),
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: _isImporting ? null : _pickAudioFile,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 18, horizontal: 16),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryBlue
                                            .withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: _isImporting
                                          ? const Padding(
                                              padding: EdgeInsets.all(10),
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.5,
                                                color: AppTheme.primaryBlue,
                                              ),
                                            )
                                          : const Icon(
                                              Icons.upload_file_rounded,
                                              color: AppTheme.primaryBlue,
                                              size: 22),
                                    ),
                                    const SizedBox(width: 12),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _isImporting
                                              ? 'Importation en cours...'
                                              : 'Importer un fichier audio',
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        ),
                                        Text(
                                          _isImporting
                                              ? 'Lecture et vérification du fichier...'
                                              : 'MP3, WAV, OGG, M4A • Max 3 heures',
                                          style: TextStyle(
                                              color: AppTheme.textLight,
                                              fontSize: 12),
                                        ),
                                      ],
                                    ),
                                    const Spacer(),
                                    if (_isImporting)
                                      const SizedBox(width: 20)
                                    else
                                      const Icon(Icons.chevron_right_rounded,
                                          color: AppTheme.primaryBlue),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      if (!_isFileUploaded &&
                          _recordingState == RecordingState.idle &&
                          _recordedBytes == null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            children: [
                              const Expanded(child: Divider()),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Text('OU',
                                    style: TextStyle(
                                        color: AppTheme.textLight,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13)),
                              ),
                              const Expanded(child: Divider()),
                            ],
                          ),
                        ),

                      // Fichier audio uploadé - info card
                      if (_isFileUploaded && _recordedBytes != null)
                        _buildUploadedFileInfo(),

                      // Visualisation de l'enregistrement (masquée si fichier uploadé)
                      if (!_isFileUploaded)
                        SizedBox(
                          height: 300,
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                // Bouton d'enregistrement principal
                                AnimatedBuilder(
                                  animation: _pulseAnimation,
                                  builder: (context, child) {
                                    return Transform.scale(
                                      scale: _recordingState ==
                                              RecordingState.recording
                                          ? _pulseAnimation.value
                                          : 1.0,
                                      child: Container(
                                        width: 120,
                                        height: 120,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: _getRecordingColor(),
                                          boxShadow: [
                                            BoxShadow(
                                              color: _getRecordingColor()
                                                  .withOpacity(0.3),
                                              blurRadius: 20,
                                              spreadRadius: 5,
                                            ),
                                          ],
                                        ),
                                        child: Icon(
                                          _getRecordingIcon(),
                                          size: 48,
                                          color: Colors.white,
                                        ),
                                      ),
                                    );
                                  },
                                ),

                                const SizedBox(height: 24),

                                // Durée d'enregistrement
                                Text(
                                  _formatDuration(_recordDuration),
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: _getRecordingColor(),
                                      ),
                                ),

                                const SizedBox(height: 16),

                                // État de l'enregistrement
                                Text(
                                  _getRecordingStateText(),
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyLarge
                                      ?.copyWith(
                                        color: Colors.grey[600],
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),

                      // Contrôles d'enregistrement (masqués si fichier uploadé)
                      if (!_isFileUploaded) _buildRecordingControls(),

                      const SizedBox(height: 16),

                      // Brouillons locaux — TOUJOURS visibles, même sans enregistrement
                      // en cours, pour permettre de reprendre ou supprimer un brouillon
                      // existant après avoir quitté et rouvert l'écran (tache6).
                      if (_localDrafts.isNotEmpty) _buildDraftsPanel(),

                      if (_localDrafts.isNotEmpty) const SizedBox(height: 16),

                      // Contrôles de session
                      if (_recordedBytes != null) _buildSessionControls(),

                      const SizedBox(height: 16),

                      // Section des enregistrements sauvegardés
                      if (_savedRecordings.isNotEmpty)
                        _buildSavedRecordingsSection(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUploadedFileInfo() {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
        border: Border.all(color: AppTheme.success.withOpacity(0.3)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.success.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.audio_file_rounded,
                      color: AppTheme.success, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _uploadedFileName ?? 'Fichier audio',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Durée: ${_recordDuration > 0 ? _formatDuration(_recordDuration) : 'inconnue'} • Taille: ${(_recordedBytes!.length / 1024).toStringAsFixed(1)} KB',
                        style: TextStyle(
                            color: theme.colorScheme.onSurface.withOpacity(0.6),
                            fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _clearUploadedFile,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  tooltip: 'Retirer le fichier',
                  style: IconButton.styleFrom(
                    foregroundColor: AppTheme.error,
                    backgroundColor: AppTheme.error.withOpacity(0.1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.warning.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded,
                      size: 16, color: AppTheme.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'L\'enregistrement audio est désactivé lorsqu\'un fichier est importé.',
                      style: TextStyle(
                          color: AppTheme.warning,
                          fontSize: 12,
                          fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Panneau listant tous les brouillons audio locaux.
  /// Chaque brouillon peut être chargé dans le formulaire ou supprimé.
  Widget _buildDraftsPanel() {
    if (_localDrafts.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.save_rounded, size: 16, color: AppTheme.warning),
            const SizedBox(width: 6),
            Text(
              'Brouillons locaux (${_localDrafts.length}/${AudioDraftService.maxDrafts})',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ..._localDrafts.map((draft) => _buildDraftTile(draft)),
      ],
    );
  }

  /// Tuile compacte d'un brouillon local, responsive petit/moyen écran.
  Widget _buildDraftTile(AudioDraft draft) {
    final isActive = draft.id == _activeDraftId;
    final theme = Theme.of(context);
    // Tâche 58 : un brouillon dont l'envoi n'a pas été confirmé reste
    // visible et reprenable — le fichier n'est jamais perdu.
    final aReprendre =
        draft.uploadState == 'pending' || draft.uploadState == 'failed';
    final enCours = draft.uploadState == 'uploading';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: isActive
            ? AppTheme.primaryBlue.withOpacity(0.06)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive
              ? AppTheme.primaryBlue.withOpacity(0.3)
              : theme.dividerTheme.color ?? Colors.grey.shade200,
          width: isActive ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          // Icône
          Icon(Icons.audio_file_rounded,
              size: 24,
              color: isActive ? AppTheme.primaryBlue : AppTheme.textLight),
          const SizedBox(width: 8),
          // Texte
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  draft.title ?? draft.fileName ?? 'Sans titre',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Flexible(
                  child: Text(
                    '${draft.durationFormatted} — ${draft.createdAt.toString().substring(0, 10)}',
                    style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurface.withOpacity(0.5)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (enCours || aReprendre) ...[
                  const SizedBox(height: 2),
                  Text(
                    enCours
                        ? 'Envoi en cours…'
                        : 'Envoi interrompu — reprise possible',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: enCours ? AppTheme.primaryBlue : AppTheme.warning,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          // Reprendre l'envoi interrompu
          if (aReprendre)
            SizedBox(
              width: 30,
              height: 30,
              child: IconButton(
                onPressed: () async {
                  await _loadDraftIntoForm(draft);
                  if (mounted) setState(() {});
                  await _uploadRecording();
                },
                icon: const Icon(Icons.restart_alt_rounded,
                    size: 16, color: AppTheme.warning),
                tooltip: 'Reprendre l\'envoi',
                padding: EdgeInsets.zero,
              ),
            ),
          // Charger
          if (!isActive)
            SizedBox(
              width: 30,
              height: 30,
              child: IconButton(
                onPressed: () async {
                  await _loadDraftIntoForm(draft);
                  if (mounted) setState(() {});
                },
                icon: Icon(Icons.download_rounded,
                    size: 16, color: AppTheme.primaryBlue),
                tooltip: 'Charger',
                padding: EdgeInsets.zero,
              ),
            ),
          // Supprimer
          SizedBox(
            width: 30,
            height: 30,
            child: IconButton(
              onPressed: () async {
                await AudioDraftService().deleteDraft(draft.id);
                if (_activeDraftId == draft.id) {
                  _activeDraftId = null;
                  // L'audio encore chargé dans le formulaire ne doit pas
                  // être re-brouillonné automatiquement à la sortie.
                  _draftIntentionallyDiscarded = true;
                }
                await _loadDraftsList();
                if (mounted) setState(() {});
                SnackbarService.show('Brouillon supprimé', isError: false);
              },
              icon: Icon(Icons.delete_outline_rounded,
                  size: 16, color: AppTheme.error),
              tooltip: 'Supprimer',
              padding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordingControls() {
    final controles = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (_recordingState == RecordingState.idle ||
            _recordingState == RecordingState.stopped)
          ElevatedButton.icon(
            onPressed: _startRecording,
            icon: const Icon(Icons.mic_rounded),
            label: const Text('Démarrer'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.success,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
        if (_recordingState == RecordingState.recording)
          ElevatedButton.icon(
            onPressed: _pauseRecording,
            icon: const Icon(Icons.pause_rounded),
            label: const Text('Pause'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
        if (_recordingState == RecordingState.paused)
          ElevatedButton.icon(
            onPressed: _resumeRecording,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Reprendre'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
        if (_recordingState == RecordingState.recording ||
            _recordingState == RecordingState.paused)
          ElevatedButton.icon(
            onPressed: _stopRecording,
            icon: const Icon(Icons.stop_rounded),
            label: const Text('Arrêter'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.error,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
      ],
    );
    if (!kIsWeb ||
        (_recordingState != RecordingState.recording &&
            _recordingState != RecordingState.paused)) {
      return controles;
    }
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: Colors.orange.withOpacity(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Row(
            children: [
              Icon(Icons.lightbulb_outline, size: 16, color: Colors.deepOrange),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Gardez l\'écran allumé et l\'application ouverte pendant l\'enregistrement.',
                  style: TextStyle(fontSize: 12, color: Colors.deepOrange),
                ),
              ),
            ],
          ),
        ),
        controles,
      ],
    );
  }

  Widget _buildSessionControls() {
    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: AppTheme.softShadow,
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppTheme.success.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.check_circle_rounded,
                          color: AppTheme.success, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Enregistrement terminé',
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                        'Taille: ${(_recordedBytes!.length / 1024).toStringAsFixed(1)} KB',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 13)),
                    const SizedBox(width: 16),
                    Text(
                        _recordDuration > 0
                            ? 'Durée: ${_formatDuration(_recordDuration)}'
                            : 'Durée: inconnue',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 13)),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    ElevatedButton.icon(
                      onPressed: (_isUploading || _isPlaying || _isAudioLoading)
                          ? null
                          : _playRecording,
                      icon: (_isPlaying || _isAudioLoading)
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(_isAudioLoading
                          ? 'Chargement...'
                          : _isPlaying
                              ? 'Lecture...'
                              : 'Écouter'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.success,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    if (_isPlaying || _isAudioLoading)
                      ElevatedButton.icon(
                        onPressed: _stopPlayback,
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: const Text('Arrêter'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ElevatedButton.icon(
                      onPressed: (_isUploading || _isPlaying)
                          ? null
                          : () {
                              _stopPlayback();
                              setState(() {
                                _recordedBytes = null;
                                _recordedFilePath = null;
                                _recordedMimeType = null;
                                _recordDuration = 0;
                                _recordingState = RecordingState.idle;
                              });
                            },
                      icon: const Icon(Icons.delete_rounded, size: 18),
                      label: const Text('Supprimer'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.error,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: (_isUploading || _isPlaying)
                          ? null
                          : _uploadRecording,
                      icon: _isUploading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: Text(_isUploading ? 'Upload...' : 'Sauvegarder'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryBlue,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ],
                ),
                _buildLectureProgression(),
              ],
            ),
          ),
        ),

        // Overlay de chargement pendant l'upload avec progression
        if (_isUploading == true)
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.9),
                borderRadius: BorderRadius.circular(16),
              ),
              // Contenu adaptatif : si l'écran est petit ou la police grande,
              // le contenu défile au lieu de déborder sur les boutons.
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Barre de progression
                      Container(
                        width: 200,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            // null = indéterminé : la tâche est en file, pas à 0 %.
                            value: _uploadIndeterminate
                                ? null
                                : _uploadProgress / 100,
                            backgroundColor: Colors.transparent,
                            color: AppTheme.primaryBlue,
                            minHeight: 8,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Pourcentage (ou état indéterminé)
                      Text(
                        _uploadIndeterminate
                            ? 'En cours…'
                            : '$_uploadProgress%',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryBlue,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _uploadStatusMessage,
                        textAlign: TextAlign.center,
                        softWrap: true,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                      ),
                      const SizedBox(height: 10),
                      // Message unique, identique sur Android, iOS et PWA.
                      Text(
                        audioUploadWarningText,
                        textAlign: TextAlign.center,
                        softWrap: true,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          color: AppTheme.textLight,
                        ),
                      ),
                      if (!_uploadIndeterminate) ...[
                        const SizedBox(height: 8),
                        // Vitesse et temps restant
                        Text(
                          '${_uploadSpeed.toStringAsFixed(1)} KB/s · '
                          '${_estimatedSecondsRemaining}s restantes',
                          textAlign: TextAlign.center,
                          softWrap: true,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: AppTheme.textLight,
                                  ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSavedRecordingsSection() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppTheme.primaryBlue.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.history_rounded,
                      color: AppTheme.primaryBlue, size: 20),
                ),
                const SizedBox(width: 10),
                Text(
                  'Enregistrements récents (${_savedRecordings.length}/$maxSavedRecordings)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _savedRecordings.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final recording = _savedRecordings[index];
                return _buildSavedRecordingCard(recording);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedRecordingCard(SavedRecording recording) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.primaryBlue.withOpacity(0.15)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryBlue.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.school_rounded,
                      color: AppTheme.primaryBlue, size: 16),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recording.course.nom,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${recording.course.universiteDisplay} • ${_formatDuration(recording.duration)}',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 12),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Text(
                  _formatDate(recording.createdAt),
                  style:
                      const TextStyle(color: AppTheme.textLight, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(Icons.info_outline_rounded,
                          size: 14, color: AppTheme.textLight),
                      const SizedBox(width: 4),
                      Text(
                        'Détails du fichier',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Taille: ${(recording.bytes.length / 1024).toStringAsFixed(1)} KB',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 11),
                      ),
                      Text(
                        'Format: ${recording.mimeType.split('/').last.toUpperCase()}',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 11),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Filière: ${recording.course.filiereDisplay}',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 11),
                      ),
                      Text(
                        'ID: ${recording.id.substring(recording.id.length - 6)}',
                        style: const TextStyle(
                            color: AppTheme.textLight, fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: (_isPlaying || _isAudioLoading)
                        ? null
                        : () => _playSavedRecording(recording),
                    icon: (_isPlaying || _isAudioLoading)
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.play_arrow_rounded, size: 16),
                    label: Text(_isAudioLoading
                        ? 'Chargement...'
                        : _isPlaying
                            ? 'Lecture...'
                            : 'Écouter'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.success,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      textStyle: const TextStyle(fontSize: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_isPlaying || _isAudioLoading)
                  ElevatedButton.icon(
                    onPressed: _stopPlayback,
                    icon: const Icon(Icons.stop_rounded, size: 16),
                    label: const Text('Arrêter'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orange,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          vertical: 8, horizontal: 12),
                      textStyle: const TextStyle(fontSize: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: (_isPlaying || _isAudioLoading)
                      ? null
                      : () => _removeSavedRecording(recording.id),
                  icon: const Icon(Icons.delete_rounded, size: 16),
                  label: const Text('Suppr.'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.error,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding:
                        const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    textStyle: const TextStyle(fontSize: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
            _buildLectureProgression(),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inMinutes < 1) {
      return 'À l\'instant';
    } else if (difference.inHours < 1) {
      return '${difference.inMinutes}min';
    } else if (difference.inDays < 1) {
      return '${difference.inHours}h';
    } else {
      return '${difference.inDays}j';
    }
  }

  Color _getRecordingColor() {
    switch (_recordingState) {
      case RecordingState.recording:
        return Colors.red;
      case RecordingState.paused:
        return Colors.orange;
      case RecordingState.stopped:
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  IconData _getRecordingIcon() {
    switch (_recordingState) {
      case RecordingState.recording:
        return Icons.mic;
      case RecordingState.paused:
        return Icons.pause;
      case RecordingState.stopped:
        return Icons.stop;
      default:
        return Icons.mic_none;
    }
  }

  String _getRecordingStateText() {
    switch (_recordingState) {
      case RecordingState.recording:
        return 'Enregistrement en cours...';
      case RecordingState.paused:
        return 'Enregistrement en pause';
      case RecordingState.stopped:
        return 'Enregistrement terminé';
      default:
        return 'Prêt à enregistrer';
    }
  }

  /// Polling du statut de traitement en arrière-plan (non-bloquant)
  /// Pour les fichiers longs (2h+), le traitement peut prendre 15-30 min
  void _pollProcessingStatus(int sessionId) async {
    // Attendre que l'UI se stabilise
    await Future.delayed(const Duration(seconds: 2));

    if (!mounted) return;

    // Mettre à jour la barre pour montrer le traitement
    setState(() {
      _uploadProgress = 90;
    });

    // Poll pour le statut (max 200 tentatives x 10s = ~33 minutes)
    // Suffisant pour transcription Deepgram + résumé DeepSeek de fichiers longs
    bool isComplete = false;
    int attempts = 0;
    const maxAttempts = 200;

    while (!isComplete && attempts < maxAttempts && mounted) {
      await Future.delayed(const Duration(seconds: 10));
      attempts++;

      try {
        final statusResponse =
            await _apiService.getAudioSessionStatus(sessionId);
        final status = statusResponse['status'] as String?;

        if (status == null) {
          print('⚠️ Status null, retry...');
          continue;
        }

        if (status == 'summarized' || status == 'completed') {
          isComplete = true;
          if (mounted) {
            setState(() => _uploadProgress = 100);
          }
          print('✅ Traitement terminé!');
        } else if (status == 'failed') {
          print('❌ Traitement échoué');
          break;
        } else if (status == 'transcribed') {
          // Transcription terminée, résumé en cours → 95%
          if (mounted) {
            setState(() => _uploadProgress = 95);
          }
          print('📝 Transcription OK, génération du résumé...');
        } else {
          // Processing: 90-94% based on attempts (progression lente)
          final processingProgress =
              90 + ((attempts / maxAttempts) * 4).round();
          if (mounted) {
            setState(() => _uploadProgress = processingProgress.clamp(90, 94));
          }
        }
      } catch (e) {
        // Continue polling on error
        print('⚠️ Erreur polling status: $e');
      }
    }

    if (!isComplete && mounted) {
      print(
          '⏱️ Polling arrêté après ${attempts * 10}s, traitement toujours en cours en arrière-plan');
    }
  }
}
