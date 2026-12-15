import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';

void main() {
  test('403 serveur conserve le message métier au lieu du réseau', () {
    final options = RequestOptions(path: '/courses/sessions/upload-audio/');
    final error = DioException(
      requestOptions: options,
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: options,
        statusCode: 403,
        data: {'error': "Vous n'avez pas accès à ce cours."},
      ),
    );
    final exception = ApiException.fromDioException(error);
    expect(exception.type, ApiExceptionType.forbidden);
    expect(exception.message, "Vous n'avez pas accès à ce cours.");
    expect(exception.message.contains('connexion réseau'), isFalse);
  });

  test('erreur de connexion réelle reste réseau', () {
    final options = RequestOptions(path: '/courses/sessions/upload-audio/');
    final error = DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
    );
    final exception = ApiException.fromDioException(error);
    expect(exception.type, ApiExceptionType.network);
  });
}
