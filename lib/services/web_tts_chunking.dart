/// Utilitaires purs du lecteur TTS Web (testables sans navigateur).

/// Convertit une vitesse exprimée dans l'échelle FlutterTts vers l'échelle
/// `SpeechSynthesisUtterance.rate`.
///
/// FlutterTts normalise les plateformes : 0.5 = vitesse normale (Android
/// multiplie par 2 en interne, iOS utilise 0.5 comme défaut). L'API Web, elle,
/// utilise 1.0 comme vitesse normale. Sans conversion, la valeur 0.5 envoyée
/// par l'écran de détail était lue à moitié vitesse sur la PWA.
double toWebSpeechRate(double flutterRate) {
  final converted = flutterRate * 2.0;
  if (converted.isNaN) return 1.0;
  return converted.clamp(0.1, 10.0).toDouble();
}

/// Découpe un texte en segments courts pour `SpeechSynthesis`.
///
/// Safari/iOS tronque ou n'émet plus `onend` sur les longues utterances. On
/// découpe donc aux espaces et, dès qu'un segment est assez long, après une
/// ponctuation de fin de phrase. L'ordre et le contenu sont préservés : la
/// concaténation des segments redonne exactement le texte normalisé.
List<String> splitTextForWebSpeech(
  String text, {
  int maxChars = 220,
  int sentenceMinChars = 120,
}) {
  final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return const [];

  final chunks = <String>[];
  final current = StringBuffer();
  var length = 0;

  void flush() {
    if (length == 0) return;
    chunks.add(current.toString().trim());
    current.clear();
    length = 0;
  }

  for (final word in normalized.split(' ')) {
    if (word.isEmpty) continue;
    final extra = length == 0 ? word.length : word.length + 1;
    if (length > 0 && length + extra > maxChars) {
      flush();
    }
    if (length > 0) {
      current.write(' ');
      length++;
    }
    current.write(word);
    length += word.length;

    if (RegExp(r'[.!?…]$').hasMatch(word) && length >= sentenceMinChars) {
      flush();
    }
  }
  flush();
  return chunks;
}
