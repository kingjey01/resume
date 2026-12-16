"""Validation du format pédagogique des résumés DeepSeek."""
from unittest.mock import patch
from django.test import SimpleTestCase, override_settings

from courses.deepseek_service import DeepSeekService


def resume_valide():
    notion = """## Notion 1 : L'héritage

- **Définition simple** : L'héritage permet à une classe enfant de réutiliser le code d'une classe parent.
- **Explication facile** : On écrit le code commun une seule fois dans la classe parent, puis l'enfant en profite.
- **Analogie** : C'est comme un enfant qui hérite des traits de ses parents sans les recopier.
- **Exemple concret** : Un guerrier reprend le pseudo et la vie du joueur et ajoute une armure.
- **Pourquoi c'est important** : Cela évite de dupliquer le même code dans plusieurs classes.
- **À retenir** : L'héritage sert à réutiliser du code déjà existant proprement.
"""
    return """## Introduction simple

Ce cours présente l'héritage en programmation orientée objet, une notion simple à comprendre.

## Idée principale du cours

L'héritage permet de réutiliser du code existant entre une classe parent et une classe enfant.

""" + notion + """

## Petit résumé final

- L'héritage réutilise le code d'une classe parent.
- La classe enfant ajoute ses propres fonctionnalités.

## Mini-glossaire

- **Classe parent** : classe de base dont on réutilise les attributs et méthodes.
- **Classe enfant** : classe qui hérite de la classe parent et la complète.
"""


class DeepSeekFormatTests(SimpleTestCase):
    def setUp(self):
        self.service = DeepSeekService()

    def test_resume_valide_accepte(self):
        r = self.service.validate_summary_format(resume_valide())
        self.assertTrue(r['valid'], r['errors'])

    def test_section_manquante_detectee(self):
        texte = resume_valide().replace('## Mini-glossaire', '## Glossaire')
        r = self.service.validate_summary_format(texte)
        self.assertFalse(r['valid'])
        self.assertTrue(any('Mini-glossaire' in e for e in r['errors']))

    def test_sous_partie_vide_detectee(self):
        texte = resume_valide().replace(
            "- **Analogie** : C'est comme un enfant qui hérite des traits de ses parents sans les recopier.",
            "- **Analogie** :")
        r = self.service.validate_summary_format(texte)
        self.assertFalse(r['valid'])
        self.assertTrue(any('Analogie' in e for e in r['errors']))

    def test_prompt_sans_contradiction_et_structure_complete(self):
        prompt = self.service._build_summary_prompt(
            'transcription du cours', 'POO', 'M. Test', '15/12/2026')
        system = prompt['system']
        self.assertIn('## Introduction simple', system)
        self.assertIn('## Idée principale du cours', system)
        self.assertIn('## Petit résumé final', system)
        self.assertIn('## Mini-glossaire', system)
        self.assertNotIn("N'utilise jamais des titres comme Introduction", system)
        for label in ('Définition simple', 'Explication facile', 'Analogie',
                      'Exemple concret', "Pourquoi c'est important", 'À retenir'):
            self.assertIn(label, system)
        # La transcription complète est bien dans le prompt utilisateur.
        self.assertIn('transcription du cours', prompt['user'])

    @override_settings(DEEPSEEK_API_KEY='sk-test')
    def test_retry_correction_quand_premier_format_incomplet(self):
        self.service.api_key = 'sk-test'
        incomplet = resume_valide().replace('## Mini-glossaire', '## Autre')
        premier = {
            'success': True, 'summary': incomplet, 'truncated': False,
            'validation': self.service.validate_summary_format(incomplet),
        }
        second = {
            'success': True, 'summary': resume_valide(), 'truncated': False,
            'validation': self.service.validate_summary_format(resume_valide()),
        }
        with patch.object(self.service, '_generer_resume_une_fois',
                          side_effect=[premier, second]) as mock:
            resultat = self.service.generate_summary('texte', 'POO', 'M. Test', '15/12')
        self.assertTrue(resultat['success'])
        self.assertTrue(resultat['format_valid'])
        self.assertEqual(mock.call_count, 2)
        self.assertIn('CORRECTION OBLIGATOIRE', mock.call_args_list[1][0][0]['user'])

    @override_settings(DEEPSEEK_API_KEY='sk-test')
    def test_un_resultat_valide_n_est_pas_ecrase(self):
        self.service.api_key = 'sk-test'
        valide = {
            'success': True, 'summary': resume_valide(), 'truncated': False,
            'validation': self.service.validate_summary_format(resume_valide()),
        }
        with patch.object(self.service, '_generer_resume_une_fois',
                          return_value=valide) as mock:
            resultat = self.service.generate_summary('texte', 'POO', 'M. Test', '15/12')
        self.assertTrue(resultat['format_valid'])
        self.assertEqual(mock.call_count, 1)


    def test_ordre_des_sections_verifie(self):
        valide = resume_valide()
        # Déplacer le mini-glossaire avant le petit résumé final.
        debut = valide.index('## Petit résumé final')
        gloss = valide.index('## Mini-glossaire')
        desordre = valide[:debut] + valide[gloss:].rstrip() + '\n\n' + valide[debut:gloss]
        r = self.service.validate_summary_format(desordre)
        self.assertFalse(r['valid'])
        self.assertTrue(any('Ordre' in e for e in r['errors']))

    def test_clean_text_preserve_markdown(self):
        brut = """## Notion 1 : test

- **Définition simple** : **important**.
> citation utile

```python
# commentaire
print("ok")  # affiche ok
```

$$ E = mc^2 $$

| A | B |
|---|---|
| 1 | 2 |
"""
        nettoye = self.service._clean_text(brut)
        self.assertIn('## Notion 1 : test', nettoye)
        self.assertIn('**Définition simple**', nettoye)
        self.assertIn('> citation utile', nettoye)
        self.assertIn('```python', nettoye)
        self.assertIn("print(\"ok\")  # affiche ok", nettoye)
        self.assertIn('$$ E = mc^2 $$', nettoye)
        self.assertIn('| A | B |', nettoye)
