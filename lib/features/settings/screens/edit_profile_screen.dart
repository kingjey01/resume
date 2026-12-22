import 'package:resume_plus_clean/utils/profile_picture_url.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/services/profile_cache_store.dart';
import 'package:resume_plus_clean/services/token_utils.dart';
import 'package:resume_plus_clean/features/auth/providers/auth_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/services/snackbar_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:dio/dio.dart';

class EditProfileScreen extends StatefulWidget {
  final Map<String, dynamic> userProfile;

  const EditProfileScreen({
    super.key,
    required this.userProfile,
  });

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _universiteLibreController = TextEditingController();
  final _filiereLibreController = TextEditingController();
  final _promotionLibreController = TextEditingController();
  final ApiService _apiService = ApiService();
  final ImagePicker _picker = ImagePicker();

  XFile? _profileImage;
  String? _currentProfileImageUrl;
  bool _isLoading = false;
  bool _isLoadingData = false;
  bool _isFieldsLocked = true;

  List<Map<String, dynamic>> _universites = [];
  List<Map<String, dynamic>> _promotions = [];
  List<Map<String, dynamic>> _filieres = [];

  int? _selectedUniversiteId;
  int? _selectedPromotionId;
  int? _selectedFiliereId;

  @override
  void initState() {
    super.initState();
    _initializeFields();
    _loadInitialData();
  }

  void _initializeFields() {
    final profile = widget.userProfile['profile'];
    _firstNameController.text = widget.userProfile['first_name'] ?? '';
    _lastNameController.text = widget.userProfile['last_name'] ?? '';
    _emailController.text = widget.userProfile['email'] ?? '';
    _phoneController.text = widget.userProfile['username'] ?? '';

    if (profile != null) {
      _selectedUniversiteId = profile['universite'];
      _selectedPromotionId = profile['promotion'];
      _selectedFiliereId = profile['filiere'];
      _universiteLibreController.text =
          profile['universite_libre']?.toString() ?? '';
      _filiereLibreController.text = profile['filiere_libre']?.toString() ?? '';
      _promotionLibreController.text =
          profile['promotion_libre']?.toString() ?? '';
      final groupe = profile['groupe']?.toString().toUpperCase() ?? 'ETUDIANT';
      _isFieldsLocked = groupe == 'ETUDIANT' || groupe == 'CP';
      final rawPic = profile['profile_picture'];
      _currentProfileImageUrl = resolveProfilePictureUrl(rawPic);
    }
  }

  Future<void> _loadInitialData() async {
    // Les référentiels Django ne sont plus chargés pour le profil personnel.
    if (mounted) setState(() => _isLoadingData = false);
  }

  List<Map<String, dynamic>> _parseListResponse(dynamic data) {
    if (data is List) {
      return List<Map<String, dynamic>>.from(data);
    } else if (data is Map && data.containsKey('results')) {
      return List<Map<String, dynamic>>.from(data['results']);
    }
    return [];
  }

  Future<void> _pickImage() async {
    try {
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );

      if (image != null) {
        debugPrint(
            'PROFILE_IMAGE_SELECTED name=${image.name} path=${kIsWeb ? "blob" : image.path}');
        setState(() {
          _profileImage = image;
        });
      }
    } catch (e) {
      SnackbarService.showError('Erreur lors de la sélection de l\'image');
    }
  }

  Future<void> _saveProfile() async {
    debugPrint(
        'PROFILE_UPDATE_START user_profile_id=${widget.userProfile['id']}');
    if (!_formKey.currentState!.validate()) {
      debugPrint('PROFILE_UPDATE_FAILURE raison=validation_formulaire');
      return;
    }

    setState(() => _isLoading = true);

    try {
      final formData = FormData.fromMap({
        'first_name': _firstNameController.text.trim(),
        'last_name': _lastNameController.text.trim(),
        'email': _emailController.text.trim(),
        if (_selectedUniversiteId != null)
          'universite_id': _selectedUniversiteId,
        if (_selectedPromotionId != null) 'promotion_id': _selectedPromotionId,
        if (_selectedFiliereId != null) 'filiere_id': _selectedFiliereId,
        'universite_libre': _universiteLibreController.text.trim(),
        'filiere_libre': _filiereLibreController.text.trim(),
        'promotion_libre': _promotionLibreController.text.trim(),
      });

      // Ajouter la photo de profil si sélectionnée (validée avant envoi)
      if (_profileImage != null) {
        final bytesPourTaille = await _profileImage!.readAsBytes();
        final taille = bytesPourTaille.length;
        final nomMin = _profileImage!.name.toLowerCase();
        final extOk = nomMin.endsWith('.jpg') ||
            nomMin.endsWith('.jpeg') ||
            nomMin.endsWith('.png') ||
            nomMin.endsWith('.webp') ||
            nomMin.endsWith('.heic') ||
            nomMin.endsWith('.heif') ||
            !nomMin.contains('.');
        if (!extOk || taille <= 0 || taille > 8 * 1024 * 1024) {
          debugPrint('PROFILE_IMAGE_VALIDATED valid=false name=$nomMin '
              'size=$taille raison=${!extOk ? "extension" : taille <= 0 ? "vide" : "taille"}');
          SnackbarService.showError(taille > 8 * 1024 * 1024
              ? 'Image trop volumineuse (max 8 Mo).'
              : 'Format ou fichier image invalide.');
          if (mounted) setState(() => _isLoading = false);
          return;
        }
        debugPrint(
            'PROFILE_IMAGE_VALIDATED valid=true name=$nomMin size=$taille');
        debugPrint('PROFILE_IMAGE_UPLOAD_START name=$nomMin size=$taille');
        final nom = _profileImage!.name.toLowerCase();
        String nomFichier = 'profile.jpg';
        String mime = 'image/jpeg';
        if (nom.endsWith('.png')) {
          nomFichier = 'profile.png';
          mime = 'image/png';
        } else if (nom.endsWith('.webp')) {
          nomFichier = 'profile.webp';
          mime = 'image/webp';
        } else if (nom.endsWith('.heic')) {
          nomFichier = 'profile.heic';
          mime = 'image/heic';
        }
        if (kIsWeb) {
          final bytes = await _profileImage!.readAsBytes();
          formData.files.add(MapEntry(
            'profile_picture',
            MultipartFile.fromBytes(bytes,
                filename: nomFichier, contentType: DioMediaType.parse(mime)),
          ));
        } else {
          formData.files.add(MapEntry(
            'profile_picture',
            await MultipartFile.fromFile(_profileImage!.path,
                filename: nomFichier, contentType: DioMediaType.parse(mime)),
          ));
        }
      }

      final dio = Dio();
      dio.options.headers['Authorization'] =
          'Bearer ${await _apiService.getAccessToken()}';

      final response = await dio.put(
        '${ApiService.baseUrl}/auth/profile/update/',
        data: formData,
        options: Options(
          headers: {'Accept': 'application/json'},
          sendTimeout: const Duration(minutes: 2),
          receiveTimeout: const Duration(minutes: 2),
        ),
      );
      debugPrint('PROFILE_UPDATE_API_RESPONSE status=${response.statusCode} '
          'photo_url=${response.data is Map ? (response.data['profile']?['profile_picture']) : null}');

      if (response.statusCode == 200) {
        for (final entree in {
          'universite': _universiteLibreController.text.trim(),
          'filiere': _filiereLibreController.text.trim(),
          'promotion': _promotionLibreController.text.trim(),
        }.entries) {
          if (entree.value.isNotEmpty) {
            await PersonalContentStore.saveRef(
                type: entree.key, nom: entree.value);
          }
        }
        // Mettre à jour immédiatement le profil en cache et l'état global
        // (photo comprise) pour que la prochaine ouverture affiche la bonne
        // image sans attendre un redémarrage.
        try {
          final data = response.data;
          if (data is Map) {
            final profil = Map<String, dynamic>.from(data);
            await StorageService().cacheUserProfile(profil);
            final owner = ownerIdFromJwt(await _apiService.getAccessToken());
            if (owner != null) {
              await ProfileCacheStore.save(owner, profil);
            }
          }
          if (mounted) {
            await ProviderScope.containerOf(context, listen: false)
                .read(authProvider.notifier)
                .refreshCurrentUser();
          }
        } catch (_) {}
        imageCache.clear();
        imageCache.clearLiveImages();
        debugPrint(
            'PROFILE_UPDATE_SUCCESS photo_url=${response.data is Map ? (response.data['profile']?['profile_picture']) : null}');
        SnackbarService.showSuccess('Profil mis à jour avec succès');
        if (mounted) Navigator.of(context).pop(true);
      } else {
        SnackbarService.showError(
            'Mise à jour impossible (statut ${response.statusCode}).');
      }
    } on DioException catch (e) {
      debugPrint(
          'PROFILE_UPDATE_FAILURE type=${e.type} status=${e.response?.statusCode} '
          'body=${e.response?.data} message=${e.message}');
      final msg = e.response?.data is Map
          ? (e.response!.data['error'] ?? e.response!.data['detail'])
          : null;
      SnackbarService.showError(
          msg?.toString() ?? 'Erreur lors de la mise à jour du profil.');
    } catch (e) {
      debugPrint('PROFILE_UPDATE_FAILURE exception=$e');
      SnackbarService.showError('Erreur lors de la mise à jour: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Header bleu
            Container(
              width: double.infinity,
              padding: EdgeInsets.only(
                  top: topPadding + 8, left: 20, right: 20, bottom: 24),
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
                crossAxisAlignment: CrossAxisAlignment.start,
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
                  const SizedBox(height: 16),
                  Text(
                    'Modifier le profil',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Mettez à jour vos informations personnelles',
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.8), fontSize: 14),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // Photo de profil
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Column(
                  children: [
                    Stack(
                      children: [
                        CircleAvatar(
                          radius: 60,
                          backgroundColor:
                              AppTheme.primaryBlue.withOpacity(0.1),
                          backgroundImage: _profileImage != null
                              ? (kIsWeb
                                  ? NetworkImage(_profileImage!.path)
                                  : FileImage(File(_profileImage!.path))
                                      as ImageProvider)
                              : (_currentProfileImageUrl != null
                                  ? NetworkImage(_currentProfileImageUrl!)
                                  : null),
                          child: _profileImage == null &&
                                  _currentProfileImageUrl == null
                              ? const Icon(Icons.person,
                                  size: 60, color: AppTheme.primaryBlue)
                              : null,
                        ),
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: GestureDetector(
                            onTap: _pickImage,
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue,
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: Colors.white, width: 3),
                              ),
                              child: const Icon(Icons.camera_alt,
                                  color: Colors.white, size: 20),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Appuyez sur l\'icône pour changer la photo',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Formulaire
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _firstNameController,
                        decoration: const InputDecoration(
                          labelText: 'Prénom *',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Le prénom est obligatoire';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _lastNameController,
                        decoration: const InputDecoration(
                          labelText: 'Nom *',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Le nom est obligatoire';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _emailController,
                        decoration: const InputDecoration(
                          labelText: 'Email *',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'L\'email est obligatoire';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      if (_isLoadingData)
                        const Center(child: CircularProgressIndicator())
                      else ...[
                        // Option « Gérer mes référentiels personnels »
                        // masquée temporairement dans l'interface : l'écran,
                        // sa route et les données locales sont conservés.
                        TextFormField(
                          controller: _universiteLibreController,
                          decoration: const InputDecoration(
                            labelText: 'Université (saisie libre)',
                            prefixIcon: Icon(Icons.school_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _filiereLibreController,
                          decoration: const InputDecoration(
                            labelText: 'Filière (saisie libre)',
                            prefixIcon: Icon(Icons.class_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _promotionLibreController,
                          decoration: const InputDecoration(
                            labelText: 'Promotion (saisie libre)',
                            prefixIcon: Icon(Icons.calendar_today_outlined),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      const SizedBox(height: 24),
                      SizedBox(
                        height: 50,
                        child: ElevatedButton.icon(
                          onPressed: _isLoading ? null : _saveProfile,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryBlue,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: _isLoading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.save),
                          label: Text(
                              _isLoading ? 'Enregistrement...' : 'Enregistrer'),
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

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _universiteLibreController.dispose();
    _filiereLibreController.dispose();
    _promotionLibreController.dispose();
    super.dispose();
  }
}
