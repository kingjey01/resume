import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Corrige les dimensions de viewport au démarrage sur iOS (Safari et PWA
/// installée).
///
/// CAUSE RÉELLE : Safari iOS peut annoncer une hauteur erronée au premier
/// chargement puis la corriger silencieusement, sans émettre `resize`. Le
/// moteur Flutter conserve alors l'ancienne taille et convertit les touches
/// avec un décalage : les boutons du bas (Suivant/Commencer) et du haut
/// (Passer) ne reçoivent plus le tap. Une rotation force un `resize` et
/// réaligne l'interface.
///
/// On force donc quelques `resize` après le premier rendu et on relaie les
/// changements réels de `visualViewport` (barre d'outils Safari, clavier,
/// retour depuis l'arrière-plan, bfcache).
bool _installed = false;
Timer? _pending;

void _programmerResize() {
  _pending?.cancel();
  _pending = Timer(const Duration(milliseconds: 60), _forcerResize);
}

void _forcerResize() {
  web.window.dispatchEvent(web.Event('resize'));
}

void _ecouter(web.EventTarget cible, String type) {
  cible.addEventListener(
    type,
    ((web.Event _) => _programmerResize()).toJS,
  );
}

void installWebViewportSync() {
  if (_installed) return;
  _installed = true;

  final viewport = web.window.visualViewport;
  if (viewport != null) {
    _ecouter(viewport, 'resize');
    _ecouter(viewport, 'scroll');
  }
  _ecouter(web.window, 'orientationchange');
  _ecouter(web.window, 'pageshow');
  _ecouter(web.document, 'visibilitychange');

  // Plusieurs tentatives : iOS corrige parfois sa taille seulement après
  // l'installation du service worker et la première interaction.
  for (final delay in const [0, 250, 800, 1600, 3000]) {
    Timer(Duration(milliseconds: delay), _forcerResize);
  }
}
