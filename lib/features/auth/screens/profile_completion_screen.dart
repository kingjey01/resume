import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/features/app/screens/main_navigation_screen.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/features/onboarding/general_onboarding_screen.dart';

class ProfileCompletionScreen extends StatefulWidget {
  const ProfileCompletionScreen({
    super.key,
  });

  @override
  State<ProfileCompletionScreen> createState() =>
      _ProfileCompletionScreenState();
}

class _ProfileCompletionScreenState extends State<ProfileCompletionScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _universiteLibreController = TextEditingController();
  final _filiereLibreController = TextEditingController();
  final _promotionLibreController = TextEditingController();

  bool _isLoading = false;
  bool _isLoadingData = true;

  List<Map<String, dynamic>> _universites = [];
  List<Map<String, dynamic>> _promotions = [];
  List<Map<String, dynamic>> _filieres = [];

  int? _selectedUniversiteId;
  int? _selectedPromotionId;
  int? _selectedFiliereId;
  String? _suggestedPromotionName;
  String? _currentPromotionName;
  int? _currentPromotionId;
  int? _pendingUniversiteId;
  int? _pendingFiliereId;
  String _role = 'ETUDIANT';
  String _preferredLanguage = 'fr';

  late Dio _dio;

  @override
  void initState() {
    super.initState();
    _dio = Dio();
    _loadInitialData();
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _universiteLibreController.dispose();
    _filiereLibreController.dispose();
    _promotionLibreController.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _parseListResponse(dynamic data) {
    if (data is List) {
      return List<Map<String, dynamic>>.from(data);
    } else if (data is Map && data.containsKey('results')) {
      return List<Map<String, dynamic>>.from(data['results']);
    }
    return [];
  }

  Future<void> _loadInitialData() async {
    try {
      // Charger les universités, promotions et filières
      final responses = await Future.wait([
        _dio.get('${ApiService.baseUrl}/courses/universites/'),
        _dio.get('${ApiService.baseUrl}/courses/promotions/'),
        _dio.get('${ApiService.baseUrl}/courses/filieres/'),
      ]);

      // Préremplir le profil actuel (nom, université, filière, promotion).
      try {
        final token = await _getAccessToken();
        if (token != null) {
          final me = await _dio.get(
            '${ApiService.baseUrl}/auth/user/',
            options: Options(headers: {'Authorization': 'Bearer $token'}),
          );
          final profile = me.data['profile'] as Map<String, dynamic>?;
          if (profile != null) {
            _firstNameController.text = me.data['first_name'] ?? '';
            _lastNameController.text = me.data['last_name'] ?? '';
            _pendingUniversiteId = profile['universite'] as int?;
            _pendingFiliereId = profile['filiere'] as int?;
            _currentPromotionId = profile['promotion'] as int?;
            _role = profile['groupe']?.toString() ?? 'ETUDIANT';
            final langue = profile['preferred_language']?.toString();
            if (langue == 'fr' || langue == 'en' || langue == 'sw') {
              _preferredLanguage = langue!;
            }
          }
        }
      } catch (_) {/* préremplissage non bloquant */}

      if (mounted) {
        setState(() {
          _universites = _parseListResponse(responses[0].data);
          _promotions = _parseListResponse(responses[1].data);
          _filieres = _parseListResponse(responses[2].data);
          _selectedUniversiteId =
              _containsId(_universites, _pendingUniversiteId)
                  ? _pendingUniversiteId
                  : null;
          _selectedFiliereId = _containsId(_filieres, _pendingFiliereId)
              ? _pendingFiliereId
              : null;
          if (_currentPromotionId != null) {
            for (final promo in _promotions) {
              if (promo['id'] == _currentPromotionId) {
                _currentPromotionName = promo['nom']?.toString();
                break;
              }
            }
          }
          _applyPromotionSuggestion();
          _isLoadingData = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingData = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Erreur lors du chargement des données'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    }
  }

  // Récupérer le token d'accès depuis le storage
  Future<String?> _getAccessToken() async {
    try {
      final storageService = StorageService();
      return await storageService.accessToken;
    } catch (e) {
      print('❌ Erreur récupération token: $e');
      return null;
    }
  }

  bool get _cohorteObligatoire => _role == 'CP' || _role == 'ADMIN';

  bool _containsId(List<Map<String, dynamic>> items, int? id) {
    if (id == null) return false;
    return items.any((item) => item['id'] == id);
  }

  void _applyPromotionSuggestion() {
    final currentId = _currentPromotionId;
    // Sans promotion précédente connue, aucune suggestion n'est inventée.
    final nextNames = {
      'L1': 'L2',
      'L2': 'L3',
      'L3': 'M1',
      'M1': 'M2',
    };
    final currentName = _currentPromotionName;
    if (currentName == null) return;
    final proposed = nextNames[currentName] ?? currentName;
    Map<String, dynamic>? candidate;
    for (final promo in _promotions) {
      if (promo['nom']?.toString() == proposed) {
        candidate = promo;
        break;
      }
    }
    if (candidate == null && currentId != null) {
      for (final promo in _promotions) {
        if (promo['id'] == currentId) {
          candidate = promo;
          break;
        }
      }
    }
    if (candidate != null) {
      _suggestedPromotionName = candidate['nom']?.toString();
      _selectedPromotionId = candidate['id'] as int?;
    }
  }

  Future<void> _completeProfile() async {
    if (_formKey.currentState?.validate() ?? false) {
      FocusScope.of(context).unfocus();

      setState(() {
        _isLoading = true;
      });

      try {
        // Récupérer le token d'accès depuis le storage
        final accessToken = await _getAccessToken();

        if (accessToken == null) {
          throw Exception('Token non disponible');
        }

        if (kDebugMode) {
          print(
              'Profile completion - Access token: ${accessToken.isNotEmpty ? "Present" : "Missing"}');
          print('Profile completion - Token length: ${accessToken.length}');
        }

        final response = await _dio.post(
          '${ApiService.baseUrl}/auth/profile/complete/',
          data: {
            'first_name': _firstNameController.text.trim(),
            'last_name': _lastNameController.text.trim(),
            'universite_id': _universiteLibreController.text.trim().isEmpty
                ? _selectedUniversiteId
                : null,
            'promotion_id': _promotionLibreController.text.trim().isEmpty
                ? _selectedPromotionId
                : null,
            'filiere_id': _filiereLibreController.text.trim().isEmpty
                ? _selectedFiliereId
                : null,
            'universite_nom': _universiteLibreController.text.trim(),
            'filiere_nom': _filiereLibreController.text.trim(),
            'promotion_nom': _promotionLibreController.text.trim(),
            'preferred_language': _preferredLanguage,
          },
          options: Options(
            headers: {'Authorization': 'Bearer $accessToken'},
          ),
        );

        if (kDebugMode) {
          print('Profile completion - Response status: ${response.statusCode}');
          print('Profile completion - Response data: ${response.data}');
        }

        if (response.statusCode == 200) {
          // Référentiels personnels : stockés localement, sans dépendre de Django.
          if (_universiteLibreController.text.trim().isNotEmpty) {
            await PersonalContentStore.saveRef(
                type: 'universite',
                nom: _universiteLibreController.text.trim());
          }
          if (_filiereLibreController.text.trim().isNotEmpty) {
            await PersonalContentStore.saveRef(
                type: 'filiere', nom: _filiereLibreController.text.trim());
          }
          if (_promotionLibreController.text.trim().isNotEmpty) {
            await PersonalContentStore.saveRef(
                type: 'promotion', nom: _promotionLibreController.text.trim());
          }
          if (mounted) {
            // Déterminer le rôle pour choisir le parcours après la complétion.
            final userData = response.data['user'] as Map<String, dynamic>?;
            final profileData = userData?['profile'] as Map<String, dynamic>?;
            final role = profileData?['groupe']?.toString() ?? '';

            final isCP = role == 'CP' || role == 'ADMIN';
            final generalOnboardingDone =
                await StorageService().isGeneralOnboardingComplete();

            if (!isCP && !generalOnboardingDone) {
              // Étudiant / standard → onboarding général (2 pages) puis Accueil.
              // L'onboarding CP reste déclenché uniquement par la logique existante.
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(
                    builder: (_) => const GeneralOnboardingScreen()),
                (route) => false,
              );
              return;
            }

            // CP (l'onboarding CP est géré par MainNavigationScreen) ou
            // onboarding général déjà terminé → espace principal.
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(
                  builder: (_) =>
                      MainNavigationScreen(key: MainNavigationScreen.navKey)),
              (route) => false,
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          print('Profile completion - Error: $e');
          if (e is DioException) {
            print('Profile completion - Dio error: ${e.response?.statusCode}');
            print('Profile completion - Dio response: ${e.response?.data}');
            print('Profile completion - Dio headers: ${e.response?.headers}');
          }
        }

        if (mounted) {
          String errorMessage = 'Erreur lors de la complétion du profil';

          if (e is DioException && e.response?.data != null) {
            errorMessage = e.response?.data['error'] ??
                e.response?.data['message'] ??
                errorMessage;
          }

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(errorMessage),
              backgroundColor: AppTheme.error,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_isLoadingData) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Header
            Container(
              width: double.infinity,
              padding: EdgeInsets.only(
                top: MediaQuery.of(context).padding.top + 40,
                bottom: 40,
                left: 24,
                right: 24,
              ),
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
                  bottomLeft: Radius.circular(32),
                  bottomRight: Radius.circular(32),
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 70,
                    height: 70,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(Icons.person_add_rounded,
                        color: Colors.white, size: 36),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Complétez votre profil',
                    style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Quelques informations pour personnaliser votre expérience',
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.8), fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 28),

            // Formulaire
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Prénom
                      TextFormField(
                        controller: _firstNameController,
                        style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white
                                    : Colors.black87),
                        decoration: InputDecoration(
                          labelText: 'Prénom *',
                          labelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white70
                                  : AppTheme.primaryBlue),
                          floatingLabelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white
                                  : AppTheme.primaryBlue),
                          hintText: 'Votre prénom',
                          hintStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white38
                                  : Colors.grey),
                          prefixIcon: const Icon(Icons.person_outline_rounded),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        textInputAction: TextInputAction.next,
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Le prénom est obligatoire';
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: 16),

                      // Nom
                      TextFormField(
                        controller: _lastNameController,
                        style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white
                                    : Colors.black87),
                        decoration: InputDecoration(
                          labelText: 'Nom *',
                          labelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white70
                                  : AppTheme.primaryBlue),
                          floatingLabelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white
                                  : AppTheme.primaryBlue),
                          hintText: 'Votre nom de famille',
                          hintStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white38
                                  : Colors.grey),
                          prefixIcon: const Icon(Icons.person_outline_rounded),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        textInputAction: TextInputAction.next,
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Le nom est obligatoire';
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: 16),

                      // Université (saisie libre, indépendante de Django)
                      TextFormField(
                        controller: _universiteLibreController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: _cohorteObligatoire
                              ? 'Université *'
                              : 'Université (facultatif)',
                          hintText: 'Saisissez le nom de votre université',
                          prefixIcon: const Icon(Icons.school_outlined),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        validator: (value) {
                          if (_cohorteObligatoire &&
                              (value == null || value.trim().isEmpty) &&
                              _selectedUniversiteId == null) {
                            return 'Indiquez votre université';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 8),
                      // Ou sélection dans la liste existante
                      DropdownButtonFormField<int>(
                        value: _selectedUniversiteId,
                        isExpanded: true,
                        dropdownColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1A1D2E)
                                : Colors.white,
                        style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white
                                    : Colors.black87),
                        decoration: InputDecoration(
                          labelText: _cohorteObligatoire
                              ? 'Université *'
                              : 'Université (facultatif)',
                          labelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white70
                                  : AppTheme.primaryBlue),
                          floatingLabelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white
                                  : AppTheme.primaryBlue),
                          prefixIcon: const Icon(Icons.school_outlined),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        items: _universites.map((universite) {
                          return DropdownMenuItem<int>(
                            value: universite['id'],
                            child: Text(
                              universite['nom'],
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          );
                        }).toList(),
                        onChanged: (value) {
                          setState(() {
                            _selectedUniversiteId = value;
                          });
                        },
                        validator: (value) => null,
                      ),

                      const SizedBox(height: 16),

                      // Promotion (saisie libre)
                      TextFormField(
                        controller: _promotionLibreController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: _cohorteObligatoire
                              ? 'Promotion *'
                              : 'Promotion (facultatif)',
                          hintText: 'Ex. L2, Promotion 2025-2026…',
                          prefixIcon: const Icon(Icons.calendar_today_outlined),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        validator: (value) {
                          if (_cohorteObligatoire &&
                              (value == null || value.trim().isEmpty) &&
                              _selectedPromotionId == null) {
                            return 'Indiquez votre promotion';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 8),
                      // Ou sélection dans la liste existante
                      DropdownButtonFormField<int>(
                        value: _selectedPromotionId,
                        isExpanded: true,
                        dropdownColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1A1D2E)
                                : Colors.white,
                        style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white
                                    : Colors.black87),
                        decoration: InputDecoration(
                          labelText: _cohorteObligatoire
                              ? 'Promotion *'
                              : 'Promotion (facultatif)',
                          labelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white70
                                  : AppTheme.primaryBlue),
                          floatingLabelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white
                                  : AppTheme.primaryBlue),
                          prefixIcon: const Icon(Icons.calendar_today_outlined),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        items: _promotions.map((promotion) {
                          return DropdownMenuItem<int>(
                            value: promotion['id'],
                            child: Text(
                              promotion['nom'],
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          );
                        }).toList(),
                        onChanged: (value) {
                          setState(() {
                            _selectedPromotionId = value;
                          });
                        },
                        validator: (value) => null,
                      ),
                      if (_suggestedPromotionName != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, left: 4),
                          child: Text(
                            'Promotion proposée : $_suggestedPromotionName. '
                            'Vous pouvez conserver votre promotion si vous redoublez.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),

                      const SizedBox(height: 16),

                      // Filière (saisie libre)
                      TextFormField(
                        controller: _filiereLibreController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: _cohorteObligatoire
                              ? 'Filière *'
                              : 'Filière (facultatif)',
                          hintText: 'Saisissez le nom de votre filière',
                          prefixIcon: const Icon(Icons.subject_outlined),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        validator: (value) {
                          if (_cohorteObligatoire &&
                              (value == null || value.trim().isEmpty) &&
                              _selectedFiliereId == null) {
                            return 'Indiquez votre filière';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 8),
                      // Ou sélection dans la liste existante
                      DropdownButtonFormField<int>(
                        value: _selectedFiliereId,
                        isExpanded: true,
                        dropdownColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1A1D2E)
                                : Colors.white,
                        style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white
                                    : Colors.black87),
                        decoration: InputDecoration(
                          labelText: _cohorteObligatoire
                              ? 'Filière *'
                              : 'Filière (facultatif)',
                          labelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white70
                                  : AppTheme.primaryBlue),
                          floatingLabelStyle: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.white
                                  : AppTheme.primaryBlue),
                          prefixIcon: const Icon(Icons.subject_outlined),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        items: _filieres.map((filiere) {
                          return DropdownMenuItem<int>(
                            value: filiere['id'],
                            child: Text(
                              filiere['nom'],
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          );
                        }).toList(),
                        onChanged: (value) {
                          setState(() {
                            _selectedFiliereId = value;
                          });
                        },
                        validator: (value) => null,
                      ),

                      const SizedBox(height: 16),

                      // Langue préférée (facultative)
                      DropdownButtonFormField<String>(
                        value: _preferredLanguage,
                        isExpanded: true,
                        dropdownColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1A1D2E)
                                : Colors.white,
                        decoration: InputDecoration(
                          labelText: 'Langue préférée',
                          prefixIcon: const Icon(Icons.language_rounded),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        items: const [
                          DropdownMenuItem(
                              value: 'fr', child: Text('Français')),
                          DropdownMenuItem(value: 'en', child: Text('English')),
                          DropdownMenuItem(
                              value: 'sw', child: Text('Kiswahili')),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _preferredLanguage = value);
                          }
                        },
                      ),

                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlue.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline,
                                color: AppTheme.primaryBlue, size: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Ces informations nous permettent de vous proposer du contenu adapté à votre parcours.',
                                style: TextStyle(
                                  color: AppTheme.primaryBlue,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      // Bouton de validation
                      SizedBox(
                        height: 50,
                        child: ElevatedButton(
                          onPressed: _isLoading ? null : _completeProfile,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _isLoading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.5, color: Colors.white),
                                )
                              : const Text('Terminer l\'inscription',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }
}
