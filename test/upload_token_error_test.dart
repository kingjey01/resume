import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/upload_token_error.dart';

void main() {
  test('détecte une expiration ou une erreur de jeton', () {
    expect(erreurJetonUpload("Jeton d'upload expiré."), isTrue);
    expect(erreurJetonUpload('401 Unauthorized'), isTrue);
    expect(erreurJetonUpload('token expired'), isTrue);
    expect(erreurJetonUpload('Authentification requise'), isTrue);
  });

  test('ne rejoue pas une erreur métier ou de clé', () {
    expect(
      erreurJetonUpload(
        "Ce jeton d'upload ne correspond pas à cette transaction.",
      ),
      isFalse,
    );
    expect(erreurJetonUpload('course_id est requis'), isFalse);
    expect(erreurJetonUpload('summary_price invalide'), isFalse);
    expect(erreurJetonUpload(null), isFalse);
  });
}
