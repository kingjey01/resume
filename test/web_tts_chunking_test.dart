import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/web_tts_chunking.dart';

void main() {
  test('0.5 FlutterTts correspond à la vitesse normale Web (1.0)', () {
    expect(toWebSpeechRate(0.5), 1.0);
  });

  test('la vitesse est convertie dans l’échelle SpeechSynthesis', () {
    expect(toWebSpeechRate(0.8), closeTo(1.6, 0.0001));
    expect(toWebSpeechRate(1.0), closeTo(2.0, 0.0001));
    expect(toWebSpeechRate(2.0), closeTo(4.0, 0.0001));
    // Bornes de sécurité.
    expect(toWebSpeechRate(0.0), 0.1);
    expect(toWebSpeechRate(100.0), 10.0);
  });

  test('le texte est découpé en segments courts, dans l’ordre', () {
    final paragraphe =
        'Le premier paragraphe explique la notion principale. '
        'Il donne un exemple concret et une définition précise. '
        'Le deuxième paragraphe approfondit le raisonnement. '
        'Il ajoute une démonstration et conclut clairement.';
    final chunks = splitTextForWebSpeech(paragraphe, maxChars: 90);

    expect(chunks.length, greaterThan(1));
    expect(chunks.every((c) => c.length <= 90), isTrue);
    expect(
      chunks.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
      paragraphe.replaceAll(RegExp(r'\s+'), ' ').trim(),
    );
  });

  test('aucun segment n’est dupliqué et aucun mot n’est perdu', () {
    final texte = List.generate(
      12,
      (i) => 'Paragraphe $i avec un contenu pédagogique suffisamment long '
          'pour être découpé proprement en plusieurs segments.',
    ).join(' ');
    final chunks = splitTextForWebSpeech(texte, maxChars: 120);

    expect(chunks.length, greaterThan(2));
    expect(chunks.toSet().length, chunks.length);
    expect(
      chunks.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
      texte.replaceAll(RegExp(r'\s+'), ' ').trim(),
    );
  });

  test('un texte vide ne produit aucun segment', () {
    expect(splitTextForWebSpeech('   '), isEmpty);
  });
}
