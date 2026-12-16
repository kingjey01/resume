import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/audio_file_player_service.dart';
import 'package:resume_plus_clean/services/audio_mime.dart';
import 'package:resume_plus_clean/services/background_upload_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/background_upload_io.dart'
    if (dart.library.js_interop) 'package:resume_plus_clean/services/background_upload_web.dart'
    as background_upload;
import 'package:resume_plus_clean/services/audio_draft_service.dart';
import 'package:resume_plus_clean/services/personal_archive_service.dart';
import 'package:resume_plus_clean/features/summary_details/screens/summary_details_screen.dart';
import 'package:resume_plus_clean/services/audio_upload_service.dart';
import 'package:resume_plus_clean/services/notification_service.dart';
import 'package:resume_plus_clean/services/snackbar_service.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/features/upload/models/audio_tracking_timeline.dart';
import 'package:resume_plus_clean/features/upload/models/audio_upload_messages.dart';
import 'package:resume_plus_clean/features/upload/screens/record_audio_screen.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/features/app/screens/main_navigation_screen.dart';

class AudioSessionsScreen extends StatefulWidget {
  const AudioSessionsScreen({super.key});

  @override
  State<AudioSessionsScreen> createState() => _AudioSessionsScreenState();
}

class _AudioSessionsScreenState extends State<AudioSessionsScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final ApiService _apiService = ApiService();
  // Tâche 79 : un seul lecteur, dont le moteur dépend de la plateforme
  // (HTMLAudioElement sur Web, audioplayers sur mobile).
  final AudioFilePlayerService _playerService = AudioFilePlayerService();
  late TabController _tabController;

  List<dynamic> _sessions = [];
  Map<String, dynamic> _stats = {};
  bool _isLoading = true;
  String? _currentPlayingUrl;
  bool _isPlaying = false;
  bool _isPaused = false;
  // Voir _playAudio : empêche deux préparations de lecture simultanées.
  bool _lectureEnPreparation = false;
  Set<int> _processingSessionIds = {};
  String _currentFilter = 'all';
  Timer? _autoRefreshTimer;
  bool _isRefreshing = false;

  // Tâche 76 — suivi local des envois (Web) et propriétaire des brouillons.
  List<AudioDraft> _localDrafts = [];
  String? _ownerPhone;
  final Map<String, _UploadSpeedSample> _uploadSamples = {};
  DateTime? _lastUploadUiUpdate;
  final Set<String> _reconciledDraftIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(_onTabChanged);
    _loadSessions();
    _setupAudioPlayer();
    _startAutoRefresh();
    _loadLocalDrafts();
    AudioUploadService.instance.active.addListener(_onUploadStateChanged);
    NotificationService().addNewNotifListener(_onNotification);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      // Ne pas interroger la file pendant que l'application est en arrière-plan.
      _autoRefreshTimer?.cancel();
      _autoRefreshTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      _reconciledDraftIds.clear();
      _loadLocalDrafts();
      _loadSessions(silent: true);
      _startAutoRefresh();
    }
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    final filters = ['all', 'pending', 'summarized', 'failed'];
    setState(() {
      _currentFilter = filters[_tabController.index];
    });
  }

  Future<void> _setupAudioPlayer() async {
    // Purge du cache des lectures, faite à l'ouverture et jamais pendant une
    // lecture (tâche 41 : ne pas supprimer un fichier que le lecteur utilise).
    _purgerCacheAncien();

    await _playerService.initialize();
    _playerService.onStart = () {
      if (!mounted) return;
      setState(() {
        _isPlaying = true;
        _isPaused = false;
      });
    };
    _playerService.onComplete = () {
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _isPaused = false;
        _currentPlayingUrl = null;
      });
    };
    _playerService.onPause = () {
      if (!mounted) return;
      setState(() => _isPaused = true);
    };
    _playerService.onResume = () {
      if (!mounted) return;
      setState(() => _isPaused = false);
    };
    _playerService.onError = (message) {
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _isPaused = false;
      });
      final incompatibilite = message == messageAudioNonCompatible;
      SnackbarService.show(
        incompatibilite ? message : '❌ $message',
        isError: !incompatibilite,
      );
    };
  }

  Future<void> _loadSessions({bool silent = false}) async {
    if (_isRefreshing) return; // éviter les appels simultanés
    _isRefreshing = true;
    try {
      print('🔄 Chargement de la file d\'attente...');
      final result = await _apiService.getSessionsQueue();

      if (result['success'] == true) {
        // La réponse peut arriver APRÈS la fermeture de l'écran (changement
        // d'onglet pendant un rafraîchissement) : setState sur un State détruit
        // lève une exception. On vérifie donc l'écran avant d'écrire.
        final serveur = List<Map<String, dynamic>>.from(
            (result['sessions'] as List? ?? const [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        // Archive locale vérifiée des sessions terminées non encore copiées
        // (le serveur n'est purgé qu'après vérification complète).
        unawaited(PersonalArchiveService.instance
            .archiverSessionsEnAttente(serveur)
            .catchError((_) {}));
        final locales = await PersonalArchiveService.instance.listQueueLocal();
        final idsServeur = serveur.map((s) => s['id']).toSet();
        final fusion = [
          ...serveur,
          ...locales.where((l) => !idsServeur.contains(l['id'])),
        ];
        final stats = <String, dynamic>{
          'total': fusion.length,
          'pending': fusion
              .where((s) => const {'pending', 'processing', 'transcribed'}
                  .contains(s['processing_status']))
              .length,
          'summarized': fusion
              .where((s) => s['processing_status'] == 'summarized')
              .length,
          'failed':
              fusion.where((s) => s['processing_status'] == 'failed').length,
        };
        if (!mounted) return;
        setState(() {
          _sessions = fusion;
          _stats = stats;
          _isLoading = false;
        });
        _startAutoRefresh();
        print('✅ ${_sessions.length} sessions trouvées');
      } else {
        throw Exception(result['error'] ?? 'Erreur inconnue');
      }
    } catch (e) {
      print('❌ Erreur chargement sessions: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      // Pas de snackbar lors du rafraîchissement automatique silencieux
      if (!silent) {
        SnackbarService.show('Erreur lors du chargement: $e', isError: true);
      }
    } finally {
      _isRefreshing = false;
    }
  }

  /// CACHE DE LECTURE — un fichier stable par enregistrement.
  ///
  /// CE QUI CAUSAIT `FileSystemException: writeFrom failed` (tâche 41) : chaque
  /// lecture téléchargeait l'audio et l'écrivait sous un NOUVEAU nom horodaté,
  /// sans jamais supprimer les précédents. Un enregistrement de 65 Mo relu
  /// quelques fois remplissait donc le dossier temporaire de l'application, et
  /// l'écriture suivante échouait — « writeFrom failed », exactement l'erreur
  /// signalée, et intermittente par nature.
  ///
  /// Avec ce cache : un seul fichier par enregistrement, réutilisé d'une lecture
  /// à l'autre. Plus d'écriture répétée, plus d'accumulation — et surtout plus
  /// de téléchargement quand le fichier est déjà là (tâche 41, §2 et §6).
  Directory get _dossierCache =>
      Directory('${Directory.systemTemp.path}/lectures_muhtasari');

  /// Clé stable, tirée du NOM DU FICHIER dans l'URL (les paramètres changent).
  String _cleDeCache(String url) {
    final nom = url.split('?').first.split('/').last;
    final propre = nom.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return propre.isEmpty ? 'audio' : propre;
  }

  String _baseDeCle(String cle) =>
      cle.contains('.') ? cle.substring(0, cle.lastIndexOf('.')) : cle;

  /// Lecture déjà en cache, quelle que soit l'extension retenue à l'écriture.
  File? _fichierEnCache(String cle) {
    try {
      if (!_dossierCache.existsSync()) return null;
      final base = _baseDeCle(cle);
      for (final entree in _dossierCache.listSync()) {
        if (entree is! File) continue;
        final nom = entree.uri.pathSegments.last;
        final nomBase =
            nom.contains('.') ? nom.substring(0, nom.lastIndexOf('.')) : nom;
        if (nomBase == base && entree.lengthSync() > 0) return entree;
      }
    } catch (_) {
      // Un cache illisible n'empêche pas de retélécharger.
    }
    return null;
  }

  /// Supprime les lectures en cache depuis plus de sept jours.
  ///
  /// Appelée à l'ouverture de l'écran, jamais pendant une lecture : on ne
  /// supprime pas un fichier que le lecteur utilise (tâche 41, contraintes).
  void _purgerCacheAncien() {
    try {
      if (!_dossierCache.existsSync()) return;
      final limite = DateTime.now().subtract(const Duration(days: 7));
      for (final entree in _dossierCache.listSync()) {
        if (entree is File && entree.statSync().modified.isBefore(limite)) {
          entree.deleteSync();
        }
      }
    } catch (_) {
      // Sans conséquence : au pire, le cache reste un peu plus longtemps.
    }
  }

  /// Écrit les octets dans le cache, sous un nom STABLE, avec l'extension
  /// réelle du contenu — AVPlayer la lit pour choisir son décodeur.
  Future<File> _ecrireDansCache(
      String cle, Uint8List octets, String extension) async {
    if (!_dossierCache.existsSync()) {
      await _dossierCache.create(recursive: true);
    }
    final fichier = File('${_dossierCache.path}/${_baseDeCle(cle)}.$extension');
    // Une écriture ratée (stockage plein, sandbox) est dite clairement à
    // l'appelant, qui affichera un message compréhensible.
    await fichier.writeAsBytes(octets, flush: true);
    return fichier;
  }

  /// Extension RÉELLE, déduite des premiers octets du fichier.
  ///
  /// POURQUOI LE CONTENU ET NON L'URL (constat du 2026-10-14) : le même fichier
  /// se lit sur Android et échoue sur iOS. La différence est là — ExoPlayer
  /// inspecte le contenu pour choisir son décodeur, AVPlayer se fie à
  /// l'EXTENSION du fichier. Un nom qui ne reflète pas le format (renommé au
  /// dépôt, extension perdue, conteneur différent) passe donc sur Android et
  /// échoue sur iOS avec « Unknown error ».
  ///
  /// Renvoie `null` si la signature est inconnue : l'appelant retombe alors sur
  /// l'extension de l'URL.
  String? _extensionDepuisContenu(Uint8List octets) {
    if (octets.length < 12) return null;

    // Conteneur MP4 / M4A : « ftyp » aux octets 4 à 7.
    if (octets[4] == 0x66 &&
        octets[5] == 0x74 &&
        octets[6] == 0x79 &&
        octets[7] == 0x70) {
      return 'm4a';
    }
    // WAV : « RIFF ».
    if (octets[0] == 0x52 &&
        octets[1] == 0x49 &&
        octets[2] == 0x46 &&
        octets[3] == 0x46) {
      return 'wav';
    }
    // Ogg / Opus : « OggS ».
    if (octets[0] == 0x4F &&
        octets[1] == 0x67 &&
        octets[2] == 0x67 &&
        octets[3] == 0x53) {
      return 'ogg';
    }
    // AMR : « #!AMR ».
    if (octets[0] == 0x23 &&
        octets[1] == 0x21 &&
        octets[2] == 0x41 &&
        octets[3] == 0x4D) {
      return 'amr';
    }
    // MP3 avec étiquette ID3, ou première trame MPEG (0xFF 0xEx/0xFx).
    if (octets[0] == 0x49 && octets[1] == 0x44 && octets[2] == 0x33) {
      return 'mp3';
    }
    if (octets[0] == 0xFF && (octets[1] & 0xE0) == 0xE0) {
      return ((octets[1] & 0xF6) == 0xF0) ? 'aac' : 'mp3';
    }
    return null;
  }

  /// Extension de fichier déduite de l'URL du média — dernier recours, quand la
  /// signature du contenu n'est pas reconnue.
  String _extensionDepuisUrl(String url) {
    final sansParametres = url.split('?').first;
    final point = sansParametres.lastIndexOf('.');
    if (point == -1) return 'm4a';
    final extension = sansParametres.substring(point + 1).toLowerCase();
    return (extension.isNotEmpty && extension.length <= 5) ? extension : 'm4a';
  }

  Future<void> _playAudio(String audioUrl) async {
    // ANTI-DOUBLE-APPUI (tâche 41, §6). Deux appuis rapides lanceraient deux
    // téléchargements vers LE MÊME fichier de cache : une écriture concurrente
    // — dont « FileSystemException: writeFrom failed » était le symptôme.
    if (_lectureEnPreparation) return;
    _lectureEnPreparation = true;
    try {
      if (_currentPlayingUrl == audioUrl && _isPlaying) {
        await _playerService.pause();
      } else if (_currentPlayingUrl == audioUrl && _isPaused) {
        await _playerService.resume();
      } else {
        await _playerService.stop();

        // Construire l'URL complète en utilisant le baseUrl de production
        final baseUrl = ApiService.baseUrl.replaceAll('/api', '');
        final fullUrl =
            audioUrl.startsWith('http') ? audioUrl : '$baseUrl$audioUrl';

        // Tâche 75 — Web : pas de fichier local ni de cache disque. On
        // télécharge les octets (avec le jeton) et on les confie au lecteur
        // HTML5 via `BytesSource`.
        if (kIsWeb) {
          SnackbarService.show('🎵 Lecture en cours...', isError: false);

          final octets = await _apiService.telechargerFichier(fullUrl);
          if (octets.isEmpty) {
            throw Exception('le serveur a renvoyé un fichier vide');
          }
          if (octets.first == 0x3C) {
            throw Exception(
              'le serveur a renvoyé du HTML au lieu de l\'audio — '
              'le fichier n\'est pas accessible à cette adresse',
            );
          }

          // Tâche 79 — Web : téléchargement authentifié puis lecture par
          // `HTMLAudioElement` (flux + MIME réel + durée des métadonnées).
          final extension = extensionAudioDepuisContenu(octets) ??
              _extensionDepuisUrl(fullUrl);
          await _playerService.playBytes(
            octets,
            mimeAudioDepuisExtension(extension),
          );
          if (mounted) {
            setState(() {
              _currentPlayingUrl = audioUrl;
            });
          }
          return;
        }

        SnackbarService.show('🎵 Lecture en cours...', isError: false);

        // TÉLÉCHARGER PUIS LIRE, au lieu de confier l'URL à AVPlayer.
        //
        // AVPlayer n'envoie aucun en-tête et, quand la réponse ne lui convient
        // pas — fichier absent, page d'erreur HTML, absence de support des
        // requêtes « Range » —, il répond seulement
        // « AVPlayerItem.Status.failed on setSourceUrl: Unknown error, null ».
        // Via Dio, la requête porte le jeton de l'application, et un échec
        // devient un code HTTP que l'on peut afficher.
        // 1. DÉJÀ EN CACHE ? On lit, sans toucher au réseau (tâche 41, §2) :
        //    un fichier présent localement ne doit pas être retéléchargé.
        final cle = _cleDeCache(fullUrl);
        var fichier = _fichierEnCache(cle);

        if (fichier == null) {
          final octets = await _apiService.telechargerFichier(fullUrl);
          if (octets.isEmpty) {
            throw Exception('le serveur a renvoyé un fichier vide');
          }

          // LE SERVEUR PEUT RÉPONDRE 200 AVEC AUTRE CHOSE QUE L'AUDIO.
          // Une page de connexion, une page d'erreur HTML : les lire comme un
          // fichier audio fait échouer le lecteur avec « Unknown error », sans
          // jamais dire que ce n'est pas de l'audio. Un '<' en premier octet
          // est la signature d'un document HTML ou XML.
          if (octets.first == 0x3C) {
            throw Exception(
              'le serveur a renvoyé du HTML (${octets.length} octets) au lieu '
              'de l\'audio — le fichier n\'est pas accessible à cette adresse',
            );
          }

          // L'EXTENSION VIENT DU CONTENU, ET NON DE L'URL : c'est elle
          // qu'AVPlayer lit pour choisir son décodeur. Le nom stocké par le
          // serveur peut ne pas refléter le format réel — et c'est ce qui fait
          // qu'un même fichier se lit sur Android (qui inspecte le contenu) et
          // échoue sur iOS.
          final extension =
              _extensionDepuisContenu(octets) ?? _extensionDepuisUrl(fullUrl);
          try {
            fichier = await _ecrireDansCache(cle, octets, extension);
          } catch (e) {
            // L'ÉCRITURE LOCALE ÉCHOUE (stockage plein, accès refusé) : c'est
            // l'erreur « writeFrom failed » signalée. On la nomme, au lieu de
            // la laisser remonter sous la forme d'une exception inconnue.
            throw Exception(
              'Impossible d\'écrire le fichier de lecture (stockage plein ou '
              'accès refusé). Libérez de l\'espace puis réessayez. ($e)',
            );
          }
        }

        try {
          await _playerService.playFile(
            fichier.path,
            // Le fichier de cache porte l'extension déduite du contenu.
            mimeType:
                mimeAudioDepuisExtension(_extensionDepuisUrl(fichier.path)),
          );
        } on PlatformException {
          // LE FICHIER EST LÀ, MAIS LE LECTEUR LE REFUSE : le problème est son
          // CONTENU, pas le réseau. On nomme le fichier, qui reste vérifiable
          // même lorsqu'il venait du cache.
          throw Exception(
            'audio refusé par le lecteur '
            '(${fichier.path.split('/').last}) — format non pris en charge '
            'ou fichier incomplet',
          );
        }
        setState(() {
          _currentPlayingUrl = audioUrl;
        });
      }
    } catch (e) {
      // Le code HTTP est ce qui distingue « fichier absent » (404) de « accès
      // refusé » (403) ou d'un serveur en erreur (500). « Unknown error » ne
      // permettait aucune de ces distinctions.
      final detail = (e is DioException && e.response?.statusCode != null)
          ? 'le serveur a répondu ${e.response!.statusCode}'
          : '$e';
      SnackbarService.show('❌ Erreur de lecture : $detail', isError: true);
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _currentPlayingUrl = null;
        });
      }
    } finally {
      _lectureEnPreparation = false;
    }
  }

  /// Relancer une session en échec (traitement asynchrone en arrière-plan)
  Future<void> _retryFailedSession(int sessionId) async {
    setState(() {
      _processingSessionIds.add(sessionId);
    });

    try {
      SnackbarService.show('🔄 Relance du traitement en arrière-plan...',
          isError: false);

      final result = await _apiService.retryFailedSession(sessionId);

      if (result['success'] == true) {
        SnackbarService.show(
          '✅ Traitement relancé en arrière-plan. La transcription et le résumé seront générés automatiquement.',
          isError: false,
        );
        await _loadSessions();
      } else {
        SnackbarService.show('❌ Erreur: ${result['error']}', isError: true);
        await _loadSessions();
      }
    } catch (e) {
      SnackbarService.show('❌ Erreur lors de la relance: $e', isError: true);
      await _loadSessions();
    } finally {
      setState(() {
        _processingSessionIds.remove(sessionId);
      });
    }
  }

  /// Obtenir la couleur du statut
  Color _getStatusColor(String status) {
    switch (status) {
      case 'pending':
        return Colors.orange;
      case 'processing':
        return Colors.blue;
      case 'transcribed':
        return Colors.teal;
      case 'summarized':
        return Colors.green;
      case 'cancelled':
        return Colors.blueGrey;
      case 'failed':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  /// Obtenir l'icône du statut
  IconData _getStatusIcon(String status) {
    switch (status) {
      case 'pending':
        return Icons.hourglass_empty;
      case 'processing':
        return Icons.sync;
      case 'transcribed':
        return Icons.text_snippet;
      case 'summarized':
        return Icons.check_circle;
      case 'cancelled':
        return Icons.stop_circle_outlined;
      case 'failed':
        return Icons.error;
      default:
        return Icons.help;
    }
  }

  /// Obtenir le libellé du statut
  String _getStatusLabel(String status) {
    switch (status) {
      case 'pending':
        return 'Audio reçu — en attente de transcription';
      case 'processing':
        return 'Traitement en cours';
      case 'transcribed':
        return 'Transcription terminée — résumé en attente';
      case 'summarized':
        return 'Résumé généré';
      case 'failed':
        return 'Échec du traitement';
      default:
        return 'Inconnu';
    }
  }

  /// Filtrer les sessions selon l'onglet actif
  List<dynamic> get _filteredSessions {
    if (_currentFilter == 'all') {
      return _sessions;
    }
    return _sessions
        .where((s) => s['processing_status'] == _currentFilter)
        .toList();
  }

  /// Afficher le résultat de la transcription
  /// [summaryId] - ID du résumé créé (optionnel)
  void _showTranscriptionResult(Map<String, dynamic> result, {int? summaryId}) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green),
            SizedBox(width: 8),
            Text('Transcription terminée'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                result['message'] ?? 'Résumé créé avec succès',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              if (result['confidence'] != null && result['confidence'] > 0)
                Text(
                    'Confiance: ${(result['confidence'] * 100).toStringAsFixed(1)}%'),
              const SizedBox(height: 12),
              const Text('Aperçu de la transcription:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey[100],
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  (result['transcript'] ?? '').toString().substring(
                          0,
                          (result['transcript']?.toString().length ?? 0) > 300
                              ? 300
                              : (result['transcript']?.toString().length ??
                                  0)) +
                      '...',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fermer'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _openValidationScreen(summaryId: summaryId);
            },
            child: const Text('Voir le résumé'),
          ),
        ],
      ),
    );
  }

  /// Ouvrir la page de validation des résumés (onglet Validation dans la nav principale)
  /// [summaryId] - ID du résumé spécifique à afficher (optionnel)
  Future<void> _openValidationScreen({int? summaryId}) async {
    if (summaryId == null) return;
    try {
      // Ouvrir directement le résumé de l'utilisateur : l'onglet Validation
      // est réservé aux CP (/summaries/validation/ → 403 pour un étudiant).
      final resume = await _apiService.getSummaryById(summaryId);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => SummaryDetailsScreen(summary: resume)),
      );
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      MainNavigationScreen.navKey.currentState
          ?.switchToTab(2, summaryId: summaryId);
    }
  }

  /// Tâche 76 — rafraîchissement adaptatif.
  ///
  /// - 10 s tant qu'une transcription est en attente/en cours ;
  /// - 60 s tant qu'un résumé attend la validation ;
  /// - arrêt complet quand tout est terminé ou en échec.
  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    if (!mounted) return;

    Duration? delay;
    final sessions =
        _sessions.map(_sessionMap).whereType<Map<String, dynamic>>();

    final transcriptionActive = sessions.any(
      (s) => const {'pending', 'processing', 'transcribed'}
          .contains(s['processing_status']),
    );
    final validationPending = sessions.any(
      (s) =>
          s['processing_status'] == 'summarized' &&
          s['ai_summary_is_validated'] == false,
    );
    final localActive =
        _localDrafts.any((draft) => draft.uploadState == 'uploading');

    if (transcriptionActive || localActive) {
      delay = const Duration(seconds: 10);
    } else if (validationPending) {
      delay = const Duration(seconds: 60);
    }

    if (delay == null) return;
    _autoRefreshTimer = Timer(delay, () async {
      if (!mounted) return;
      await _loadLocalDrafts();
      await _loadSessions(silent: true);
      _startAutoRefresh();
    });
  }

  Map<String, dynamic>? _sessionMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  Future<void> _loadLocalDrafts() async {
    final phone = _ownerPhone ?? await StorageService().getRegisteredPhone();
    _ownerPhone = phone;
    var drafts = await AudioDraftService().listDraftsForOwner(phone);

    // Tâche 76 — à la réouverture, vérifier auprès du serveur si un envoi
    // interrompu a malgré tout été reçu, puis éviter tout doublon.
    var changed = false;
    for (final draft in List<AudioDraft>.from(drafts)) {
      if (_reconciledDraftIds.contains(draft.id)) continue;
      final key = draft.idempotenceKey;
      if (key == null || key.isEmpty) continue;

      final snapshot = AudioUploadService.instance.etatPour(key);
      if (snapshot?.enCours == true) continue; // Transfert réellement actif.

      if (draft.uploadState == 'uploading' ||
          draft.uploadState == 'pending' ||
          draft.uploadState == 'failed') {
        // Tâche 78 — un transfert Background Fetch/natif peut encore tourner
        // après réouverture : ne jamais le déclarer interrompu à tort.
        final statut = await background_upload.statutTacheArrierePlan(
          draft.nativeTaskId ?? key,
        );
        final actif = statut == 'running' ||
            statut == 'enqueued' ||
            statut == 'waitingToRetry' ||
            statut == 'paused';
        if (actif) {
          if (draft.uploadState != 'uploading') {
            await AudioDraftService().setUploadState(draft.id, 'uploading');
            changed = true;
          }
          continue;
        }

        _reconciledDraftIds.add(draft.id);
        try {
          final recu = await _apiService.sessionByIdempotenceKey(key);
          if (recu?['found'] == true) {
            // Le serveur possède déjà cet audio : le brouillon local est un
            // doublon, on le supprime sans renvoyer le fichier.
            await AudioDraftService().deleteDraft(draft.id);
            changed = true;
          } else if (draft.uploadState == 'uploading') {
            // Aucun état natif actif : l'envoi a été interrompu.
            await AudioDraftService().setUploadState(draft.id, 'pending');
            changed = true;
          }
        } catch (_) {
          // Réseau indisponible : ne rien perdre, on réessaiera plus tard.
        }
      }
    }

    if (changed) {
      drafts = await AudioDraftService().listDraftsForOwner(phone);
    }
    if (!mounted) return;
    setState(() => _localDrafts = drafts);
    if (changed) _loadSessions(silent: true);
  }

  void _onUploadStateChanged() {
    if (!mounted) return;
    final etat = AudioUploadService.instance.active.value;

    if (etat?.sentBytes != null) {
      final now = DateTime.now();
      final previous = _uploadSamples[etat!.key];
      if (previous != null) {
        final dt = now.difference(previous.at).inMilliseconds / 1000.0;
        if (dt >= 0.3) {
          _uploadSamples[etat.key] = _UploadSpeedSample(
            sentBytes: etat.sentBytes!,
            at: now,
            bytesPerSecond: (etat.sentBytes! - previous.sentBytes) / dt,
          );
        }
      } else {
        _uploadSamples[etat.key] = _UploadSpeedSample(
          sentBytes: etat.sentBytes!,
          at: now,
        );
      }
    }

    final now = DateTime.now();
    if (_lastUploadUiUpdate == null ||
        now.difference(_lastUploadUiUpdate!).inMilliseconds >= 150) {
      _lastUploadUiUpdate = now;
      setState(() {});
    }

    if (etat != null &&
        (etat.phase == AudioUploadPhase.completed ||
            etat.phase == AudioUploadPhase.failed ||
            etat.phase == AudioUploadPhase.interrupted)) {
      _loadLocalDrafts();
      _loadSessions(silent: true);
    }
  }

  void _onNotification() {
    if (!mounted) return;
    _loadSessions(silent: true);
    _loadLocalDrafts();
  }

  Future<void> _reprendreBrouillon(AudioDraft draft) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecordAudioScreen(initialDraftId: draft.id),
      ),
    );
    if (!mounted) return;
    _loadLocalDrafts();
    _loadSessions(silent: true);
  }

  Future<void> _supprimerBrouillon(AudioDraft draft) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ce brouillon ?'),
        content: const Text(
          'Le fichier audio local et ses informations seront supprimés '
          'définitivement. Le serveur n\'est pas concerné.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.error),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirme != true) return;
    await AudioDraftService().deleteDraft(draft.id);
    await _loadLocalDrafts();
    if (mounted) SnackbarService.show('Brouillon supprimé.');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AudioUploadService.instance.active.removeListener(_onUploadStateChanged);
    NotificationService().removeNewNotifListener(_onNotification);
    _autoRefreshTimer?.cancel();
    _tabController.dispose();
    // Le lecteur est un singleton partagé : l'arrêter, sans le détruire.
    _playerService.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final theme = Theme.of(context);
    final showLocalUploads =
        kIsWeb && _currentFilter == 'all' && _localDrafts.isNotEmpty;
    final localCount = showLocalUploads ? _localDrafts.length : 0;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Column(
        children: [
          // Header bleu courbé
          Container(
            width: double.infinity,
            padding: EdgeInsets.only(
                top: topPadding + 8, left: 20, right: 20, bottom: 16),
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
            child: Column(
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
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
                    Expanded(
                      child: Text(
                        'File d\'attente Audio',
                        style: theme.textTheme.titleLarge?.copyWith(
                            color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                    ),
                    GestureDetector(
                      onTap: _isLoading ? null : _loadSessions,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: _isLoading
                            ? const Padding(
                                padding: EdgeInsets.all(10),
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.refresh_rounded,
                                color: Colors.white, size: 22),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Tabs
                Container(
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    indicator: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    labelColor: AppTheme.primaryBlue,
                    unselectedLabelColor: Colors.white.withOpacity(0.8),
                    labelStyle: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600),
                    unselectedLabelStyle: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w500),
                    dividerColor: Colors.transparent,
                    tabAlignment: TabAlignment.start,
                    padding: const EdgeInsets.all(2),
                    tabs: [
                      Tab(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Text('Tout'),
                        const SizedBox(width: 4),
                        _buildBadge(_stats['total'] ?? 0, AppTheme.textLight)
                      ])),
                      Tab(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Text('En attente'),
                        const SizedBox(width: 4),
                        _buildBadge(_stats['pending'] ?? 0, AppTheme.warning)
                      ])),
                      Tab(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Text('Terminé'),
                        const SizedBox(width: 4),
                        _buildBadge(_stats['summarized'] ?? 0, AppTheme.success)
                      ])),
                      Tab(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Text('Échec'),
                        const SizedBox(width: 4),
                        _buildBadge(_stats['failed'] ?? 0, AppTheme.error)
                      ])),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Body
          Expanded(
            child: _isLoading
                ? const Center(
                    child:
                        CircularProgressIndicator(color: AppTheme.primaryBlue))
                : _filteredSessions.isEmpty && localCount == 0
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue.withOpacity(0.1),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.audiotrack_rounded,
                                  size: 36, color: AppTheme.primaryBlue),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _currentFilter == 'all'
                                  ? 'Aucune session audio trouvée'
                                  : 'Aucune session ${_getStatusLabel(_currentFilter).toLowerCase()}',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      Theme.of(context).colorScheme.onSurface),
                            ),
                            const SizedBox(height: 6),
                            const Text('Les sessions apparaîtront ici',
                                style: TextStyle(
                                    color: AppTheme.textLight, fontSize: 13)),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadSessions,
                        color: AppTheme.primaryBlue,
                        child: ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: localCount + _filteredSessions.length,
                          itemBuilder: (context, index) {
                            if (index < localCount) {
                              return _buildLocalDraftCard(_localDrafts[index]);
                            }
                            final session =
                                _filteredSessions[index - localCount];
                            return _buildSessionCard(session);
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildBadge(int count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$count',
        style:
            TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }

  /// Supprime un enregistrement de la file, après confirmation (tâche 42, §2).
  ///
  /// Le fichier de lecture mis en cache est supprimé AUSSI : sinon il resterait
  /// sur l'appareil, rattaché à un enregistrement qui n'existe plus.
  Future<void> _supprimerSession(
      Map<String, dynamic> session, int sessionId) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer cet enregistrement ?'),
        content: const Text(
          'Le fichier sera supprimé du serveur et de cet appareil. '
          'Cette action est définitive.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.error),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirme != true) return;

    if (session['_localOnly'] == true) {
      try {
        await PersonalArchiveService.deleteLocalArchive(sessionId);
        if (!mounted) return;
        await _loadSessions();
        SnackbarService.show('Enregistrement local supprimé.');
      } catch (e) {
        SnackbarService.show('Suppression impossible : $e', isError: true);
      }
      return;
    }

    try {
      await _apiService.supprimerSessionAudio(sessionId);

      // LE CACHE LOCAL AUSSI (voir _fichierEnCache) : un fichier oublié
      // occuperait l'espace de l'appareil pour rien.
      final url = (session['secure_audio_url'] ?? session['audio_file'] ?? '')
          .toString();
      if (url.isNotEmpty) {
        try {
          _fichierEnCache(_cleDeCache(url))?.deleteSync();
        } catch (_) {
          // Sans conséquence : la purge à l'ouverture le fera.
        }
      }

      if (!mounted) return;
      await _loadSessions();
      SnackbarService.show('Enregistrement supprimé.');
    } catch (e) {
      SnackbarService.show('Suppression impossible : $e', isError: true);
    }
  }

  Future<void> _annulerSession(int sessionId) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Arrêter le traitement ?'),
        content: const Text(
          'La transcription ou la génération du résumé en cours sera '
          'interrompue. Le quota réservé sera restitué.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Continuer'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.error),
            child: const Text('Arrêter'),
          ),
        ],
      ),
    );
    if (confirme != true) return;
    try {
      await _apiService.annulerSessionAudio(sessionId);
      if (!mounted) return;
      await _loadSessions();
      SnackbarService.show('Traitement annulé.');
    } catch (e) {
      SnackbarService.show('Annulation impossible : $e', isError: true);
    }
  }

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return 'Taille inconnue';
    const units = ['o', 'Ko', 'Mo', 'Go'];
    var value = bytes.toDouble();
    var index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index++;
    }
    final decimals = value >= 10 || index == 0 ? 0 : 1;
    return '${value.toStringAsFixed(decimals)} ${units[index]}';
  }

  String _formatSpeed(double? bytesPerSecond) {
    if (bytesPerSecond == null || bytesPerSecond <= 0) return '—';
    return '${_formatBytes(bytesPerSecond.round())}/s';
  }

  String _formatEta(int? seconds) {
    if (seconds == null || seconds < 0) return '—';
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} h ${minutes % 60} min';
  }

  String _localUploadStateLabel(
    AudioDraft draft,
    AudioUploadSnapshot? snapshot,
  ) {
    if (snapshot != null) {
      switch (snapshot.phase) {
        case AudioUploadPhase.preparing:
          return 'Préparation de l\'envoi';
        case AudioUploadPhase.queued:
          return 'En attente de démarrage';
        case AudioUploadPhase.uploading:
          return 'Envoi en cours';
        case AudioUploadPhase.interrupted:
          return 'Envoi interrompu — fichier conservé';
        case AudioUploadPhase.failed:
          return 'Échec de l\'envoi';
        case AudioUploadPhase.completed:
          return 'Reçu par le serveur';
      }
    }
    switch (draft.uploadState) {
      case 'uploading':
        return 'Envoi interrompu — fichier conservé';
      case 'pending':
        return 'Envoi interrompu — fichier conservé';
      case 'failed':
        return 'Échec de l\'envoi';
      case 'uploaded':
        return 'Reçu par le serveur';
      default:
        return 'En attente d\'envoi';
    }
  }

  Widget _buildLocalDraftCard(AudioDraft draft) {
    final theme = Theme.of(context);
    final snapshot = AudioUploadService.instance.etatPour(draft.idempotenceKey);
    final total = snapshot?.totalBytes ?? draft.fileSize;
    final sent = snapshot?.sentBytes;
    final progress = snapshot?.progress;
    final enCours = snapshot?.enCours ?? false;
    final speed =
        snapshot == null ? null : _uploadSamples[snapshot.key]?.bytesPerSecond;
    final eta = (speed != null &&
            speed > 0 &&
            total != null &&
            sent != null &&
            total > sent)
        ? ((total - sent) / speed).ceil()
        : null;
    final stateLabel = _localUploadStateLabel(draft, snapshot);
    final stateColor = snapshot?.phase == AudioUploadPhase.failed ||
            draft.uploadState == 'failed'
        ? AppTheme.error
        : enCours
            ? AppTheme.primaryBlue
            : AppTheme.warning;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: stateColor.withOpacity(0.35)),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: stateColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.cloud_upload_rounded,
                    color: stateColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft.title ?? 'Enregistrement audio',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      '${draft.courseName ?? "Cours non sélectionné"} • '
                      '${draft.professeurNom ?? "Professeur non précisé"}',
                      style: TextStyle(
                        color: theme.colorScheme.onSurface.withOpacity(0.7),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildInfoRow(
            Icons.calendar_today_rounded,
            'Date',
            _formatDate(draft.createdAt.toIso8601String()),
          ),
          const SizedBox(height: 6),
          _buildInfoRow(
            Icons.storage_rounded,
            'Taille',
            _formatBytes(total),
          ),
          const SizedBox(height: 6),
          _buildInfoRow(Icons.info_outline_rounded, 'État', stateLabel),
          if (enCours) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: AppTheme.primaryBlue.withOpacity(0.12),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  AppTheme.primaryBlue,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    progress == null
                        ? 'Transfert…'
                        : '${(progress * 100).clamp(0, 100).toStringAsFixed(0)} %',
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  '${_formatBytes(sent)} / ${_formatBytes(total)}',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Vitesse : ${_formatSpeed(speed)}',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                Text(
                  'Reste : ${_formatEta(eta)}',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ],
          if (enCours) ...[
            const SizedBox(height: 8),
            const Text(
              audioUploadWarningText,
              softWrap: true,
              style: TextStyle(
                fontSize: 11,
                height: 1.35,
                color: AppTheme.textLight,
              ),
            ),
          ] else ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _reprendreBrouillon(draft),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(
                      draft.uploadState == 'failed' ||
                              draft.uploadState == 'pending'
                          ? 'Reprendre l\'envoi'
                          : 'Ouvrir le brouillon',
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.primaryBlue,
                      side: BorderSide(
                          color: AppTheme.primaryBlue.withOpacity(0.5)),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Supprimer le brouillon',
                  onPressed: () => _supprimerBrouillon(draft),
                  icon: const Icon(Icons.delete_outline_rounded),
                  color: AppTheme.error,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTimelineStep(AudioTrackingStep step) {
    final theme = Theme.of(context);
    Color color;
    IconData icon;
    switch (step.state) {
      case AudioTrackingStepState.done:
        color = AppTheme.success;
        icon = Icons.check_circle_rounded;
        break;
      case AudioTrackingStepState.current:
        color = AppTheme.primaryBlue;
        icon = Icons.radio_button_checked_rounded;
        break;
      case AudioTrackingStepState.failed:
        color = AppTheme.error;
        icon = Icons.error_rounded;
        break;
      case AudioTrackingStepState.pending:
        color = AppTheme.textLight;
        icon = Icons.radio_button_unchecked_rounded;
        break;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: step.state == AudioTrackingStepState.current
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: step.state == AudioTrackingStepState.pending
                        ? theme.colorScheme.onSurface.withOpacity(0.6)
                        : theme.colorScheme.onSurface,
                  ),
                ),
                if (step.detail != null && step.detail!.isNotEmpty)
                  Text(
                    step.detail!,
                    style: TextStyle(fontSize: 10.5, color: color),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionCard(Map<String, dynamic> session) {
    final sessionId = session['id'] as int?;
    final status = session['processing_status'] as String? ?? 'pending';
    final isProcessing =
        sessionId != null && _processingSessionIds.contains(sessionId);
    final hasTranscription = session['has_ai_summary'] == true;
    final duration = session['audio_duration_formatted'] as String? ?? '00:00';
    final errorMessage = session['error_message'] as String?;

    final canTranscribe = (status == 'pending' ||
            status == 'failed' ||
            status == 'transcribed') &&
        !hasTranscription;
    final canViewSummary = status == 'summarized';

    final cardTheme = Theme.of(context).colorScheme.surface;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: cardTheme,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _getStatusColor(status).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(_getStatusIcon(status),
                      color: _getStatusColor(status), size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session['course_name'] ?? 'Session audio',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                            color: Theme.of(context).colorScheme.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Prof: ${_getProfesseurName(session)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withOpacity(0.7),
                            fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Flexible(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _getStatusColor(status).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_getStatusIcon(status),
                            size: 12, color: _getStatusColor(status)),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            _getStatusLabel(status),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11,
                                color: _getStatusColor(status),
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Barre de progression si en cours de traitement
            if (status == 'pending' ||
                status == 'processing' ||
                (status == 'transcribed' && !hasTranscription) ||
                isProcessing) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    status == 'pending'
                        ? 'En attente de traitement...'
                        : status == 'processing'
                            ? 'Transcription de l\'audio en cours...'
                            : (status == 'transcribed' && !hasTranscription)
                                ? 'Génération du résumé intelligent...'
                                : 'Relance du traitement...',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: 4,
                  backgroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? Colors.white10
                          : const Color(0xFFE0E0E0),
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 12),
            ],

            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  if (session['summary_title'] != null &&
                      (session['summary_title'] as String).isNotEmpty) ...[
                    _buildInfoRow(Icons.title_rounded, 'Résumé',
                        session['summary_title']),
                    const SizedBox(height: 6),
                  ],
                  _buildInfoRow(Icons.calendar_today_rounded, 'Date',
                      session['date'] ?? 'Non spécifiée'),
                  const SizedBox(height: 6),
                  _buildInfoRow(
                    Icons.timer_rounded,
                    'Durée',
                    duration,
                  ),
                  if (session['submitted_at'] != null) ...[
                    const SizedBox(height: 6),
                    _buildInfoRow(Icons.send_rounded, 'Soumis le',
                        _formatDate(session['submitted_at'])),
                  ],
                  if (session['processed_at'] != null) ...[
                    const SizedBox(height: 6),
                    _buildInfoRow(Icons.done_all_rounded, 'Traité le',
                        _formatDate(session['processed_at'])),
                  ],
                ],
              ),
            ),

            // Android et PWA partagent la même timeline : les statuts viennent
            // du même backend, seule la présentation doit rester cohérente.
            const SizedBox(height: 8),
            const Divider(height: 1),
            Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                initiallyExpanded: status == 'failed',
                title: const Text(
                  'Suivi du traitement',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                children: AudioTrackingTimeline.fromSession(session)
                    .map(_buildTimelineStep)
                    .toList(),
              ),
            ),

            if (kIsWeb && status != 'failed') ...[
              const SizedBox(height: 8),
              Text(
                audioProcessingContinuesText,
                style: const TextStyle(fontSize: 11, color: AppTheme.textLight),
              ),
            ],

            if (errorMessage != null &&
                (status == 'failed' || status == 'cancelled')) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.error.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                        status == 'cancelled'
                            ? Icons.stop_circle_outlined
                            : Icons.error_outline,
                        color: status == 'cancelled'
                            ? Colors.blueGrey
                            : AppTheme.error,
                        size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        errorMessage,
                        style: TextStyle(
                            color: status == 'cancelled'
                                ? Colors.blueGrey
                                : AppTheme.error,
                            fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),

            Row(
              children: [
                // SUPPRIMER (tâche 42, §2) — seulement « En attente » ou
                // « En échec » : les deux états où le serveur l'autorise. Une
                // transcription en cours ou un enregistrement déjà traité ne se
                // suppriment pas d'un glissement de doigt.
                if (sessionId != null && status != 'processing')
                  OutlinedButton(
                    onPressed: () => _supprimerSession(session, sessionId),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.error,
                      side: BorderSide(color: AppTheme.error.withOpacity(0.6)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Icon(Icons.delete_outline_rounded, size: 18),
                  ),

                if (sessionId != null &&
                    (status == 'pending' ||
                        status == 'processing' ||
                        status == 'transcribed'))
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: isProcessing
                          ? null
                          : () => _annulerSession(sessionId),
                      icon: isProcessing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.stop_circle_outlined, size: 18),
                      label: Text(
                        isProcessing
                            ? 'Annulation...'
                            : 'Arrêter le traitement',
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.error,
                        side:
                            BorderSide(color: AppTheme.error.withOpacity(0.6)),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),

                if (sessionId != null && status == 'failed' && canTranscribe)
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: isProcessing
                          ? null
                          : () => _retryFailedSession(sessionId),
                      icon: isProcessing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(isProcessing ? 'Relance...' : 'Réessayer'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.warning,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),

                if (canViewSummary)
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        final summaryId = session['ai_summary_id'] as int?;
                        _openValidationScreen(summaryId: summaryId);
                      },
                      icon: const Icon(Icons.description_rounded, size: 18),
                      label: const Text('Voir résumé'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.success,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value,
      {Color? valueColor, String? suffix}) {
    final defaultTextColor = Theme.of(context).colorScheme.onSurface;
    return Row(
      children: [
        Icon(icon, size: 14, color: AppTheme.textLight),
        const SizedBox(width: 8),
        Text('$label: ',
            style: const TextStyle(color: AppTheme.textLight, fontSize: 12)),
        Expanded(
          child: Text(
            '$value${suffix ?? ''}',
            style: TextStyle(
              fontWeight: FontWeight.w500,
              fontSize: 12,
              color: valueColor ?? defaultTextColor,
            ),
          ),
        ),
      ],
    );
  }

  String _getProfesseurName(Map<String, dynamic> session) {
    final info = session['professeur_info'] as Map<String, dynamic>?;
    if (info != null) {
      final fullName = info['user_full_name']?.toString() ?? '';
      if (fullName.trim().isNotEmpty) return fullName;
      final username = info['user_username']?.toString() ?? '';
      if (username.trim().isNotEmpty) return username;
    }
    return session['professeur']?.toString().isNotEmpty == true
        ? session['professeur']
        : 'Inconnu';
  }

  String _formatDate(String? dateStr) {
    if (dateStr == null) return 'N/A';
    try {
      final date = DateTime.parse(dateStr);
      return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    } catch (e) {
      return dateStr;
    }
  }
}

/// Échantillon de progression pour calculer la vitesse et le temps restant.
class _UploadSpeedSample {
  final int sentBytes;
  final DateTime at;
  final double? bytesPerSecond;

  const _UploadSpeedSample({
    required this.sentBytes,
    required this.at,
    this.bytesPerSecond,
  });
}
