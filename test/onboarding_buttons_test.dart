import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:resume_plus_clean/features/onboarding/general_onboarding_screen.dart';
import 'package:resume_plus_clean/features/onboarding/onboarding_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpPhoneSize(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(390, 844),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: child));
    await tester.pumpAndSettle();
  }

  testWidgets('onboarding : Suivant avance à chaque étape', (tester) async {
    await pumpPhoneSize(tester, const OnboardingScreen());

    expect(find.text('Créez vos cours'), findsOneWidget);
    expect(find.text('Suivant'), findsOneWidget);

    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();
    expect(find.text('Enregistrez ou importez'), findsOneWidget);

    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();
    expect(find.text('Transcription et résumé intelligent'), findsOneWidget);

    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();
    expect(find.text('Révisez et progressez'), findsOneWidget);
    expect(find.text('Commencer'), findsOneWidget);
  });

  testWidgets('onboarding : Commencer termine le parcours', (tester) async {
    // Surface large : l'écran de connexion utilise des polices de test plus
    // larges que sur un vrai iPhone et déborderait à 390 px.
    await pumpPhoneSize(
      tester,
      const OnboardingScreen(),
      size: const Size(500, 1000),
    );

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Suivant'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Commencer'));
    await tester.pumpAndSettle();

    expect(find.text('Connexion par SMS'), findsOneWidget);
  });

  testWidgets('onboarding : Passer termine le parcours', (tester) async {
    await pumpPhoneSize(
      tester,
      const OnboardingScreen(),
      size: const Size(500, 1000),
    );

    await tester.tap(find.text('Passer'));
    await tester.pumpAndSettle();

    expect(find.text('Connexion par SMS'), findsOneWidget);
  });

  testWidgets('onboarding général : Suivant affiche la seconde page',
      (tester) async {
    await pumpPhoneSize(tester, const GeneralOnboardingScreen());

    expect(find.text('Votre espace d\'apprentissage personnel'), findsOneWidget);
    expect(find.text('Suivant'), findsOneWidget);

    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();

    expect(find.text('Créez votre premier cours'), findsOneWidget);
    expect(find.text('Continuer'), findsOneWidget);
  });
}
