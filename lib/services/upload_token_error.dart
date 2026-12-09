/// Tâche 78 — reconnaît une erreur de jeton d'upload (et non une erreur
/// métier) dans une réponse du moteur d'arrière-plan.
///
/// Seules les erreurs d'authentification/expiration justifient une nouvelle
/// tentative avec un jeton neuf. Une clé d'idempotence incohérente ou une
/// erreur métier ne doit pas être rejouée.
bool erreurJetonUpload(String? message) {
  if (message == null) return false;
  final texte = message.toLowerCase();
  if (texte.contains('ne correspond pas') ||
      texte.contains('transaction') ||
      texte.contains('idempotence')) {
    return false;
  }
  return texte.contains('jeton') ||
      texte.contains('token') ||
      texte.contains('expir') ||
      texte.contains('401') ||
      texte.contains('authentif');
}
