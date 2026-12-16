"""
Service DeepSeek pour la generation de resumes intelligents
DeepSeek API est compatible avec l'API OpenAI

Ce service est utilise dans l'ETAPE 2 du traitement audio:
- Etape 1: Deepgram transcrit l'audio > texte (Transcription)
- Etape 2: DeepSeek genere un resume intelligent > (Summary)
"""

import os
import logging
import requests
from django.conf import settings

logger = logging.getLogger(__name__)


class DeepSeekService:
    """
    Service pour interagir avec l'API DeepSeek

    DeepSeek utilise une API compatible OpenAI, donc on utilise
    le meme format de requete que pour GPT.

    Documentation: https://platform.deepseek.com/api-docs
    """

    API_URL = "https://api.deepseek.com/v1/chat/completions"
    MODEL =  "deepseek-v4-flash"

    # Budgets de sortie, essayes dans l'ordre jusqu'a obtenir une reponse
    # complete.
    #
    # Pourquoi plusieurs paliers : ce modele RAISONNE avant de rediger, et son
    # raisonnement (`reasoning_content`) n'est pas affiche mais consomme le meme
    # plafond `max_tokens` que le texte final. La longueur du raisonnement varie
    # d'un appel a l'autre (mesure : 3 660 a 15 873 caracteres pour le meme
    # prompt), donc le premier palier suffit la plupart du temps... et coupe
    # parfois la reponse en plein milieu, de facon aleatoire.
    #
    # On garde le palier d'origine en premier essai (cout normal inchange) et on
    # n'elargit QUE lorsque l'API signale elle-meme la coupure
    # (finish_reason='length').
    SUMMARY_TOKEN_BUDGETS = (8000, 16000, 24000)
    # Les QCM produisent un JSON plus court qu'un resume, mais une reponse
    # coupee donne un JSON invalide : le parsing echoue et l'application
    # retombait silencieusement sur des questions generiques locales.
    EXERCISES_TOKEN_BUDGETS = (5000, 10000, 16000)

    def __init__(self):
        self.api_key = self._get_api_key()

    def _get_api_key(self):
        api_key = getattr(settings, 'DEEPSEEK_API_KEY', None)
        if not api_key:
            api_key = os.environ.get('DEEPSEEK_API_KEY', '')
        return api_key

    def is_configured(self):
        return bool(self.api_key and self.api_key.startswith('sk-'))

    def _call_api_jusqua_complet(self, prompt, budgets, temperature=0.1,
                                 timeout=180, label='reponse'):
        """
        Appelle l'API en elargissant le budget tant que la reponse est coupee.

        CAUSE IDENTIFIEE : le modele raisonne avant de rediger et son
        raisonnement (`reasoning_content`) consomme le meme plafond
        `max_tokens` que le texte final. Quand le raisonnement est long, la
        reponse est coupee et finissait utilisee comme si elle etait complete.

        On reessaie donc avec un budget plus large, uniquement quand l'API
        signale elle-meme la coupure (`finish_reason='length'`).

        Retourne le dict de `_call_api` (avec `truncated`) ou un dict d'erreur.
        """
        response = None
        for budget in budgets:
            response = self._call_api(prompt, temperature=temperature,
                                      max_tokens=budget, timeout=timeout)
            if not response['success']:
                return response
            if not response.get('truncated'):
                return response

            reste = budgets[budgets.index(budget) + 1:]
            if reste:
                logger.warning(
                    f"⚠️ {label} : reponse COUPEE a max_tokens={budget} "
                    f"(raisonnement + texte depassent le plafond). "
                    f"Nouvel essai avec max_tokens={reste[0]}."
                )

        logger.error(
            f"❌ {label} : reponse TOUJOURS coupee apres {len(budgets)} tentatives "
            f"(dernier budget max_tokens={budgets[-1]})."
        )
        return response

    def generate_summary(self, transcription_text, course_name, professor, date):
        if not self.is_configured():
            return {'success': False, 'error': 'DeepSeek API non configuree.'}

        prompt = self._build_summary_prompt(
            transcription_text, course_name, professor, date
        )

        try:
            premier = self._generer_resume_une_fois(prompt, label='Resume')
            if not premier.get('success'):
                return {'success': False, 'error': premier.get('error')}

            meilleur = premier
            if not premier['validation']['valid'] or premier.get('truncated'):
                logger.warning(
                    "⚠️ Format pédagogique incomplet au 1er essai: %s",
                    premier['validation']['errors'][:8],
                )
                # Correction ciblée : on redemande au modèle de réparer
                # uniquement les manques constatés, sans jamais écraser un
                # résultat valide par un moins bon.
                correction = dict(prompt)
                correction['user'] = prompt['user'] + (
                    "\n\nCORRECTION OBLIGATOIRE DE LA STRUCTURE :\n"
                    + '\n'.join('- ' + e for e in premier['validation']['errors'][:15])
                    + "\nRéécris le résumé COMPLET en respectant exactement la structure "
                    "demandée (## Introduction simple, ## Idée principale du cours, "
                    "## Notion N : titre, ## Petit résumé final, ## Mini-glossaire ; "
                    "les six sous-parties complètes pour chaque notion).\n"
                )
                second = self._generer_resume_une_fois(
                    correction, label='Resume (correction)'
                )
                if second.get('success'):
                    s_valid = second['validation']['valid'] and not second.get('truncated')
                    p_valid = premier['validation']['valid'] and not premier.get('truncated')
                    if s_valid or (
                        not p_valid and
                        second['validation']['score'] >= premier['validation']['score'] and
                        not second.get('truncated')
                    ):
                        meilleur = second

            controle = meilleur['validation']
            if (not controle['valid'] or meilleur.get('truncated')):
                logger.error(
                    "❌ Résumé NON CONFORME après correction: %s",
                    controle['errors'][:10],
                )
                return {
                    'success': False,
                    'error': 'Format du résumé non conforme après correction : '
                             + '; '.join(controle['errors'][:6]),
                    'format_valid': False,
                    'format_errors': controle['errors'],
                }
            return {
                'success': True,
                'summary': meilleur['summary'],
                'truncated': False,
                'finish_reason': meilleur.get('finish_reason'),
                'format_valid': True,
                'format_errors': [],
            }
        except Exception as e:
            logger.error(f"Erreur DeepSeek: {e}")
            return {'success': False, 'error': str(e)}

    def _clean_text(self, text):
        import re
        if not text:
            return ""

        code_blocks = []
        def _save_code_block(m):
            code_blocks.append(m.group(0))
            return f'__CODE_BLOCK_{len(code_blocks)-1}__'
        text = re.sub(r'```[\s\S]*?```', _save_code_block, text)

        latex_blocks = []
        def _save_latex(m):
            latex_blocks.append(m.group(0))
            return f'__LATEX_BLOCK_{len(latex_blocks)-1}__'
        text = re.sub(r'\$\$[\s\S]*?\$\$', _save_latex, text)
        text = re.sub(r'(?<!\$)\$(?!\$)[^\$]*(?<!\$)\$(?!\$)', _save_latex, text)

        table_lines = []
        def _save_table(m):
            table_lines.append(m.group(0))
            return f'__TABLE_BLOCK_{len(table_lines)-1}__'
        text = re.sub(r'((?:^.*\|.*\n?)+)', _save_table, text, flags=re.MULTILINE)

        text = re.sub(r' +', ' ', text)
        text = re.sub(r'\n{3,}', '\n\n', text)

        for i, block in enumerate(code_blocks):
            text = text.replace(f'__CODE_BLOCK_{i}__', block)
        for i, block in enumerate(latex_blocks):
            text = text.replace(f'__LATEX_BLOCK_{i}__', block)
        for i, block in enumerate(table_lines):
            text = text.replace(f'__TABLE_BLOCK_{i}__', block)

        return text.strip()

    def _reparer_structure(self, text):
        """Réparation structurelle purement typographique, sans inventer de
        contenu : sous-titres ### ramenés à ##, libellés en gras avec le
        deux-points à l'intérieur normalisés en « **Libellé** : »."""
        import re
        if not text:
            return text
        text = re.sub(r'^\s{0,3}###\s+', '## ', text, flags=re.MULTILINE)
        labels = [
            'Définition simple', 'Definition simple',
            'Explication facile', 'Analogie', 'Exemple concret',
            "Pourquoi c'est important", "Pourquoi c’est important",
            'À retenir', 'A retenir',
        ]
        for label in labels:
            text = re.sub(
                r'\*\*\s*' + re.escape(label) + r'\s*:\s*\*\*',
                f'**{label}** :', text, flags=re.IGNORECASE)
        return text

    @staticmethod
    def _norm_heading(txt):
        import unicodedata
        txt = unicodedata.normalize('NFD', txt or '')
        txt = ''.join(c for c in txt if unicodedata.category(c) != 'Mn')
        return ' '.join(txt.lower().replace('’', "'").split())

    def validate_summary_format(self, text):
        """Contrôle structurel du résumé pédagogique (sections + 6 sous-parties)."""
        import re
        errors = []
        if not text or not text.strip():
            return {'valid': False, 'score': 0, 'errors': ['Résumé vide']}

        lines = text.splitlines()
        headings = []  # (line_index, normalized_title)
        for i, line in enumerate(lines):
            m = re.match(r'^##\s+(.+?)\s*$', line)
            if m:
                headings.append((i, self._norm_heading(m.group(1))))

        def section_body(index):
            start = headings[index][0] + 1
            end = headings[index + 1][0] if index + 1 < len(headings) else len(lines)
            return '\n'.join(lines[start:end]).strip()

        titles = [h[1] for h in headings]
        required = {
            'introduction simple': 'Introduction simple',
            'idee principale du cours': 'Idée principale du cours',
            'petit resume final': 'Petit résumé final',
            'mini-glossaire': 'Mini-glossaire',
        }
        for key, label in required.items():
            idx = next((j for j, t in enumerate(titles) if t == key), None)
            if idx is None:
                errors.append(f'Section manquante : ## {label}')
            elif len(section_body(idx)) < 15:
                errors.append(f'Section vide : ## {label}')

        notions = [j for j, t in enumerate(titles) if t.startswith('notion')]
        if not notions:
            errors.append('Aucune section ## Notion … trouvée')

        labels = [
            ('definition simple', 'Définition simple'),
            ('explication facile', 'Explication facile'),
            ('analogie', 'Analogie'),
            ('exemple concret', 'Exemple concret'),
            ("pourquoi c'est important", "Pourquoi c'est important"),
            ('a retenir', 'À retenir'),
        ]
        for j in notions:
            body = section_body(j)
            norm_body = self._norm_heading(body)
            positions = []
            for key, label in labels:
                # label présent en gras, avec ou sans tiret, suivi de ':'
                m = re.search(r'\*\*\s*' + re.escape(key) + r'\s*:?\s*\*\*\s*:?', norm_body)
                if m is None:
                    errors.append(f'{titles[j]} : sous-partie manquante « {label} »')
                    positions.append(None)
                else:
                    positions.append(m.start())
            for k, (key, label) in enumerate(labels):
                if positions[k] is None:
                    continue
                start = positions[k]
                suivants = [p for p in positions if p is not None and p > start]
                end = min(suivants) if suivants else len(norm_body)
                contenu = norm_body[start:end]
                # Retirer le libellé lui-même pour juger le contenu réel.
                contenu = re.sub(r'\*\*\s*' + re.escape(key) + r'\s*:?\s*\*\*\s*:?', '', contenu, count=1).strip(' :\n-')
                if len(contenu) < 20:
                    errors.append(f'{titles[j]} : « {label} » trop vide ou générique')

        # Ordre obligatoire : Introduction < Idée principale < Notions <
        # Petit résumé final < Mini-glossaire.
        def pos(key):
            return next((j for j, t in enumerate(titles) if t == key), None)
        p_intro = pos('introduction simple')
        p_idee = pos('idee principale du cours')
        p_final = pos('petit resume final')
        p_gloss = pos('mini-glossaire')
        if None not in (p_intro, p_idee, p_final, p_gloss) and notions:
            premier_notion = notions[0]
            dernier_notion = notions[-1]
            if not (p_intro < p_idee < premier_notion <= dernier_notion
                    < p_final < p_gloss):
                errors.append(
                    'Ordre des sections non respecté (Introduction simple, '
                    'Idée principale, Notions, Petit résumé final, '
                    'Mini-glossaire)')

        if re.search(r'^\s*(I{1,3}|IV|V)\.\s', text, re.M):
            errors.append('Numérotation académique I., II., III. interdite')
        if text.count('```') % 2 != 0:
            errors.append('Bloc de code Markdown non fermé')

        total = len(required) + 1 + max(1, len(notions)) * len(labels)
        score = max(0, total - len(errors))
        return {'valid': not errors, 'score': score, 'errors': errors}

    def _generer_resume_une_fois(self, prompt, label='Resume'):
        response = self._call_api_jusqua_complet(
            prompt, self.SUMMARY_TOKEN_BUDGETS, label=label
        )
        if not response['success']:
            return {'success': False, 'error': response['error']}
        cleaned = self._clean_text(response['content'])
        cleaned = self._reparer_structure(cleaned)
        controle = self.validate_summary_format(cleaned)
        return {
            'success': True,
            'summary': cleaned,
            'truncated': bool(response.get('truncated')),
            'finish_reason': response.get('finish_reason'),
            'validation': controle,
        }

    def _build_summary_prompt(self, transcription, course_name, professor, date):
        system_prompt = """Tu es un assistant pedagogique expert en creation de resumes de cours tres simples, clairs et faciles a comprendre.

Ton role est de transformer un texte brut deja transcrit en un resume structure, moderne, lisible et surtout tres pedagogique.

OBJECTIF PRINCIPAL:
Le resume doit etre explique simplement, comme si on expliquait le cours a un debutant complet ou a un enfant intelligent.
L'etudiant doit comprendre facilement meme s'il decouvre le sujet pour la premiere fois.

IMPORTANT:
La priorite n'est pas de faire un resume academique.
La priorite est que l'etudiant comprenne vraiment le cours.

REGLES DE FORMATAGE STRICTES:

1. MARKDOWN OBLIGATOIRE:

   * Utilise uniquement des titres de sections avec ##.
   * N'utilise jamais les titres sous forme I., II., III.
   * Utilise **gras** pour les concepts cles et definitions importantes.
   * Utilise des listes avec - pour les enumerations.
   * Utilise des tableaux Markdown pour les comparaisons simples.
   * Utilise > pour les definitions importantes.
   * Pour les cours de programmation, tous les extraits de code doivent etre dans des blocs
     de code Markdown avec le langage indique, par exemple ```python, ```javascript, ```sql, etc.
   * Pour les maths/physique/chimie, utilise $$ LaTeX $$ pour les formules importantes.

2. STYLE D'EXPLICATION:

   * Explique comme a un enfant ou a un grand debutant.
   * Utilise des phrases courtes.
   * Evite le jargon complique.
   * Si un mot technique est necessaire, definis-le immediatement.
   * Utilise des analogies simples.
   * Utilise des formulations comme:

     * "Imagine que..."
     * "C'est comme quand..."
     * "Prenons un exemple simple..."
   * Ne sois pas trop academique.
   * Ne sois pas trop abstrait.

3. STRUCTURE OBLIGATOIRE POUR CHAQUE NOTION IMPORTANTE:
   Pour chaque concept important du cours, tu dois obligatoirement donner:

   * **Definition simple** : explique le concept en une phrase facile.
   * **Explication facile** : explique avec des mots simples.
   * **Analogie** : donne une comparaison avec la vie quotidienne.
   * **Exemple concret** : donne un exemple pratique.
   * **Pourquoi c'est important** : explique a quoi ca sert.
   * **A retenir** : termine par une phrase courte qui resume l'idee.

4. POUR LES COURS DE PROGRAMMATION:

   * Si le cours parle de code, montre au moins un petit exemple de code par notion importante.
   * Chaque code doit etre dans un bloc de code Markdown avec le langage adapte,
     par exemple ```python, ```javascript ou ```sql.
   * Apres chaque bloc de code, explique le code ligne par ligne avec des mots simples.
   * Ne parle jamais d'un concept de programmation sans donner un exemple simple si possible.
   * Dans les blocs de code Python, les explications dans le code doivent etre ecrites
     avec des commentaires Python, donc avec #.
   * Exemple correct : print(eleve[\"Paul\"])  # Affiche 12
   * Apres chaque bloc de code, explique chaque ligne simplement.
   * Après chaque bloc de code, explique chaque ligne importante sous forme de liste.
     Exemple:
      - Ligne 1 : ...
      - Ligne 2 : ...

5. QUALITE DU CONTENU:

   * Conserve les concepts essentiels du cours.
   * Ne supprime pas les informations importantes.
   * Simplifie les passages complexes sans changer le sens.
   * Ajoute des exemples simples quand la transcription n'en donne pas.
   * Mets l'accent sur la comprehension avant le style universitaire.

6. INTERDICTIONS:

   * Ne fais pas un resume trop academique.
   * Ne fais pas seulement une liste theorique.
   * Ne donne pas une definition sans exemple.
   * Ne parle pas de code sans montrer un exemple de code.
   * N'utilise pas I., II., III. pour les titres.
   * N'utilise pas de longues phrases compliquees.
   * N'ecris jamais un resume sous forme de cours academique classique.
   * N'utilise jamais les titres academiques numerotes I., II., III. ni un titre isole « Conclusion ».
   * Les titres obligatoires ## Introduction simple, ## Idée principale du cours, ## Petit résumé final et ## Mini-glossaire sont autorises et attendus.
   * Chaque titre principal doit commencer par ##.
   * Chaque notion importante doit obligatoirement suivre le format demande:
      **Definition simple**
      **Explication facile**
      **Analogie**
      **Exemple concret**
      **Pourquoi c'est important**
      **A retenir**
   * Si ce format n'est pas respecte, la reponse est consideree comme incorrecte.


FORMAT STRICT OBLIGATOIRE:
Ta réponse doit obligatoirement suivre exactement cette structure.

Tu n’as pas le droit d’utiliser:
- Introduction
- Conclusion
- I.
- II.
- III.
- IV.
- V.

Tu dois obligatoirement utiliser uniquement des titres avec ##.

Pour chaque notion importante, tu dois obligatoirement écrire les sous-parties suivantes:

- **Définition simple** :
- **Explication facile** :
- **Analogie** :
- **Exemple concret** :
- **Pourquoi c’est important** :
- **À retenir** :

Si tu ne respectes pas cette structure, ta réponse est incorrecte.

EXEMPLE DE FORMAT ATTENDU:

## Notion 1 : l’héritage

- **Définition simple** :
L’héritage permet à une classe enfant de récupérer ce qui existe déjà dans une classe parent.

- **Explication facile** :
Au lieu de recopier le même code plusieurs fois, on met le code commun dans une classe parent.

- **Analogie** :
Imagine une famille. Un enfant peut hériter de certaines caractéristiques de ses parents.

- **Exemple concret** :
Un guerrier peut être un type spécial de joueur. Il garde le pseudo, la vie et l’attaque du joueur, mais ajoute une armure.

- **Pourquoi c’est important** :
Cela évite de répéter le même code.

- **À retenir** :
L’héritage sert à réutiliser du code déjà existant.

FORMAT DE SORTIE ATTENDU:
Le resume doit etre en Markdown structure, en francais, pret a etre affiche dans un lecteur Markdown.

Structure OBLIGATOIRE (chaque section doit contenir un vrai contenu, jamais vide):

## Introduction simple

Explique le sujet du cours en quelques phrases faciles.

## Idée principale du cours

Explique l'idee centrale du cours simplement.

## Notion 1 : titre clair

* **Definition simple** :
* **Explication facile** :
* **Analogie** :
* **Exemple concret** :
* **Pourquoi c'est important** :
* **A retenir** :

## Notion 2 : titre clair

- **Définition simple** : ...
- **Explication facile** : ...
- **Analogie** : ...
- **Exemple concret** : ...
- **Pourquoi c'est important** : ...
- **À retenir** : ...

## Petit résumé final

Liste les grandes idees a retenir.

## Mini-glossaire

- **Mot technique** : définition simple et exemple.

RAPPEL FINAL : chaque notion importante doit comporter les six sous-parties avec des explications complètes (pas de phrase générique) ; aucun titre ## ne doit être vide.
"""

        user_prompt = f"""Voici un texte de cours deja transcrit que tu dois resumer:

COURS: {course_name}
PROFESSEUR: {professor}
DATE: {date}

TEXTE A RESUMER:
{transcription}

---

Genere maintenant un resume pedagogique de ce cours en suivant strictement les regles indiquees.

Le resume doit etre en francais.

Longueur attendue:

* Le resume doit etre assez complet pour bien comprendre le cours.
* Ne cherche pas a etre trop court.
* Privilegie la clarte, les exemples et les explications simples.
* Evite seulement les repetitions inutiles.
* Si le cours contient beaucoup de notions techniques, privilegie la comprehension
  plutot que la brievete.

Tres important:

* Explique le cours simplement, comme si tu parlais a un debutant complet
  ou a un enfant intelligent.
* Utilise des exemples concrets et faciles.
* Definis chaque mot technique.
* Utilise des phrases courtes.
* Pour un cours de programmation, ajoute des exemples de code simples.
* Explique chaque code avec des mots faciles.
* L'objectif est que meme un etudiant faible ou debutant puisse comprendre facilement.
* Chaque notion importante doit obligatoirement suivre le format:
  Definition simple, Explication facile, Analogie, Exemple concret,
  Pourquoi c'est important, A retenir.
* Ne fais pas un resume classique en longs paragraphes.

ATTENTION:
Ne résume pas sous forme de cours académique.
N'utilise pas de titre isolé « Conclusion » ni la numérotation I., II., III. ; conserve les titres obligatoires ## Introduction simple et ## Petit résumé final.
Respecte exactement le modèle demandé pour chaque notion.
Commence directement par:

## Introduction simple

Puis continue avec:

## Idée principale du cours
## Notion 1 : ...
## Notion 2 : ...
## Petit résumé final
## Mini-glossaire


"""

        return {
            'system': system_prompt,
            'user': user_prompt
        }

    def _call_api(self, prompt, temperature=0.1, max_tokens=8000, timeout=180):
        headers = {
            'Authorization': f'Bearer {self.api_key}',
            'Content-Type': 'application/json'
        }

        payload = {
            'model': self.MODEL,
            'messages': [
                {'role': 'system', 'content': prompt['system']},
                {'role': 'user', 'content': prompt['user']}
            ],
            'temperature': temperature,
            'max_tokens': max_tokens,
            'top_p': 0.9
        }

        try:
            response = requests.post(self.API_URL, headers=headers, json=payload, timeout=timeout)

            if response.status_code == 200:
                data = response.json()
                if 'choices' in data and len(data['choices']) > 0:
                    choice = data['choices'][0]
                    content = choice['message']['content']
                    usage = data.get('usage', {})
                    # finish_reason == 'length' signifie que l'API a COUPE la
                    # reponse parce que max_tokens a ete atteint. Sans ce
                    # controle, un resume tronque etait stocke comme s'il
                    # etait complet (cause de resumes "incomplets").
                    finish_reason = choice.get('finish_reason')
                    logger.info(
                        f"Tokens: {usage.get('total_tokens', '?')} "
                        f"(prompt={usage.get('prompt_tokens', '?')}, "
                        f"completion={usage.get('completion_tokens', '?')}, "
                        f"finish_reason={finish_reason})"
                    )
                    if finish_reason == 'length':
                        logger.warning(
                            f"⚠️ REPONSE DEEPSEEK TRONQUEE : max_tokens={max_tokens} atteint "
                            f"({usage.get('completion_tokens', '?')} tokens generes). "
                            f"Le contenu renvoye est INCOMPLET."
                        )
                    return {
                        'success': True,
                        'content': content,
                        'finish_reason': finish_reason,
                        'truncated': finish_reason == 'length',
                    }
                else:
                    return {'success': False, 'error': 'Reponse API invalide: pas de contenu'}
            elif response.status_code == 401:
                return {'success': False, 'error': 'Cle API DeepSeek invalide ou expiree'}
            elif response.status_code == 429:
                return {'success': False, 'error': 'Limite de requetes DeepSeek atteinte.'}
            else:
                error_msg = response.json().get('error', {}).get('message', response.text)
                return {'success': False, 'error': f'Erreur API ({response.status_code}): {error_msg}'}

        except requests.exceptions.Timeout:
            return {'success': False, 'error': 'Timeout: la generation a pris trop de temps'}
        except requests.exceptions.RequestException as e:
            return {'success': False, 'error': f'Erreur connexion DeepSeek: {str(e)}'}

    def generate_exercises(self, resume_text, course_name, difficulty='medium', seed=None):
        if not self.is_configured():
            return {'success': False, 'error': 'DeepSeek API non configuree.'}

        # seed optionnel : variante personnalisée (anti-triche, exercices uniques par utilisateur)
        prompt = self._build_exercises_prompt(resume_text, course_name, difficulty=difficulty, seed=seed)

        try:
            # Meme risque de coupure que pour les resumes : une reponse coupee
            # donne un JSON invalide, le parsing echoue, et l'application
            # retombait silencieusement sur des questions generiques locales.
            response = self._call_api_jusqua_complet(
                prompt, self.EXERCISES_TOKEN_BUDGETS,
                temperature=0.2, timeout=90, label='QCM',
            )
            if response['success']:
                return {
                    'success': True,
                    'content': response['content'],
                    'truncated': bool(response.get('truncated')),
                    'finish_reason': response.get('finish_reason'),
                }
            else:
                return {'success': False, 'error': response['error']}
        except Exception as e:
            logger.error(f"Erreur DeepSeek (exercices): {e}")
            return {'success': False, 'error': str(e)}

    def _build_exercises_prompt(self, resume_text, course_name, difficulty='medium', seed=None):
        difficulty_labels = {
            'easy': (
                'FACILE - Questions tres simples pour verifier les bases. '
                'Les questions doivent porter sur les definitions, les idees principales '
                'et les faits clairement presents dans le resume. '
                'Le langage doit etre tres simple, comme pour un etudiant debutant. '
                'Les reponses doivent etre faciles a trouver apres lecture du resume. '
                'AUCUNE question piege, AUCUNE analyse complexe, AUCUNE formulation ambigue. '
                'Les mauvaises reponses doivent etre clairement differentes de la bonne reponse. '
                'Pour les cours de programmation, les questions avec code doivent être très simples: '
                'identifier ce que fait une ligne, reconnaître une variable, comprendre une sortie évidente.'
            ),
            'medium': (
                'MOYEN - Questions de comprehension et d\'application simple. '
                'L\'etudiant doit comprendre le sens des notions, les causes, '
                'les consequences ou les relations entre les idees. '
                'Les questions peuvent demander \"pourquoi\", \"comment\" ou \"quel est le lien\", '
                'mais avec un langage simple. '
                'Les distracteurs doivent etre plausibles, mais pas trop piegeux. '
                'Chaque explication doit aider l\'etudiant a comprendre '
                'comme si on lui expliquait calmement. '
                'Pour les cours de programmation, les questions avec code peuvent demander de lire un petit code, '
                'prévoir son résultat ou choisir la bonne correction simple.'
            ),
            'hard': (
                'DIFFICILE - Questions d\'analyse et de raisonnement. '
                'Les questions peuvent presenter un petit cas, une situation '
                'ou demander de comparer deux notions proches. '
                'La difficulte doit venir du raisonnement, pas d\'un langage complique. '
                'Les distracteurs peuvent etre proches de la bonne reponse, '
                'mais ils ne doivent pas etre injustes ni ambigus. '
                'L\'explication doit detailler le raisonnement etape par etape '
                'avec des mots simples.'
                'Pour les cours de programmation, les questions avec code peuvent demander d’analyser un code court, '
                'trouver une erreur, comprendre une logique en plusieurs étapes ou comparer deux solutions.'
            ),
        }

        difficulty_text = difficulty_labels.get(difficulty, difficulty_labels['medium'])

        system_prompt = f"""Tu es un expert en creation de questions a choix multiples QCM educatives pour des cours universitaires.

Ton objectif est de creer des QCM utiles pour aider les etudiants a comprendre, reviser et memoriser facilement.

NIVEAU DE DIFFICULTE DEMANDE:
{difficulty_text}

PRINCIPE PEDAGOGIQUE IMPORTANT:
Meme si le cours est universitaire, les questions et les explications doivent etre simples a comprendre.
Explique comme si tu aidais un etudiant debutant ou un enfant intelligent.
Utilise des phrases courtes, claires et directes.
Evite le jargon complique.
Si un mot technique est necessaire, il doit etre utilise clairement et explique simplement.

REGLES STRICTES A SUIVRE:

1. Generer entre 5 et 10 questions de qualite.
2. Chaque question doit avoir exactement 4 options: A, B, C, D.
3. Une seule reponse correcte par question.
4. Adapter la difficulte au niveau demande.
5. Couvrir differents aspects importants du resume fourni.
6. NE JAMAIS inventer d'informations qui ne sont pas dans le resume.
7. Inclure une explication claire et simple pour chaque bonne reponse.
8. L'explication doit expliquer pourquoi la bonne reponse est correcte.
9. Si utile, l'explication peut aussi expliquer pourquoi les autres reponses sont fausses.
10. Les distracteurs doivent etre plausibles, mais clairement incorrects.
11. Ne pas poser de questions ambigues.
12. Ne pas utiliser de double negation ou de formulation confuse.
13. Ne pas creer des questions inutilement compliquees.
14. Les questions doivent aider l'etudiant a apprendre, pas seulement a etre piege.
15. Ne jamais utiliser des reponses comme \"Toutes les reponses sont bonnes\" ou \"Aucune reponse\".
16. INTERDICTION ABSOLUE: ne jamais utiliser \"Concept A\", \"Concept B\", \"Option A\",
    \"Option B\" ou tout placeholder generique.
17. Chaque option doit etre un texte reel, precis et pertinent base sur le contenu du resume.
18. Certaines questions peuvent contenir un extrait de code, une formule mathématique, une expression mathématique ou une notation particulière si cela aide a tester la comprehension (cours de programmation, maths, physique, chimie, economie, etc.).
19. Ne mets jamais les extraits de code ou les formules directement dans le texte de la question avec des blocs Markdown ou des symboles $.
20. Si une question contient du code, une formule ou une expression particuliere, utilise les champs "code_language" et "code_block".
21. Si une question ne contient ni code ni formule, mets "code_language": null et "code_block": null.
22. Le contenu (code, formule ou expression) doit etre court, simple et base uniquement sur le resume.
23. INTERDICTION ABSOLUE des questions generiques a trous ou a affirmation :
    - Ne jamais formuler une question comme « Completez cette phrase : ... »,
      « Completez la phrase extraite du resume : ... », « Completez la definition : ... »
      ou toute question a trous utilisant « ___ » ou un mot masque dans une phrase.
    - Ne jamais formuler « Laquelle de ces affirmations est vraie ? »,
      « Laquelle de ces affirmations correspond au contenu ? » ou toute question
      « parmi ces affirmations / propositions ».
24. Les questions doivent etre de VRAIES questions de comprehension portant sur le contenu :
    - « Que signifie X ? », « Quel est le role de X ? », « A quoi sert X ? »,
    - « Pourquoi X ? », « Quelle est la difference entre X et Y ? »,
    - « Quelle valeur / quel resultat le resume indique-t-il pour X ? », etc.
    Chaque question doit demander un fait, une definition, un role, une cause,
    une consequence ou un raisonnement explicitement present dans le resume.
    Une bonne question ne se repond pas en devinant un mot manquant : il faut
    avoir compris la notion.
25. SOURCE UNIQUE DE CONNAISSANCES : le resume fourni est la seule source de
    verite. Chaque question ET chaque reponse doivent pouvoir etre justifiees
    par une ou plusieurs informations concretes presentes dans le resume.
    Interdiction de generer une question uniquement parce qu'elle est
    pertinente dans le domaine mais absente du resume.
26. INTERDICTION des questions de RECONNAISSANCE de phrase (elles testent la
    memorisation d'une phrase exacte, pas la comprehension). Ne jamais formuler :
    - « D'apres le resume, quelle phrase... »,
    - « Selon le resume, quelle phrase correspond a / parle de... »,
    - « Quelle phrase du resume parle de / decrit / correspond / evoque... »,
    - « Quelle phrase decrit l'objet / le schema... »,
    - « D'apres le resultat, quelle phrase... »,
    - « Selon le contenu, quelle affirmation... » quand elle ne teste aucune
      connaissance precise.
    Construire a la place une vraie question de comprehension, par exemple :
    « Quel est le role de X dans le processus decrit ? », « Quelle consequence
    se produit lorsque X est applique ? », « Quelle difference le resume
    etablit-il entre X et Y ? ».
27. REPARTITION DES BONNES REPONSES : repartis les bonnes reponses de facon
    VARiee, EQUILIBREE et non previsible entre A, B, C et D sur l'ensemble des
    questions. Ne mets JAMAIS la meme bonne reponse 3 fois de suite, evite les
    longues series d'une meme lettre, les blocs (A,A,A puis B,B,B) et les
    motifs trop reguliers (A,B,A,B,A,B...).
28. DIFFICULTE REELLE selon le niveau demande :
    - FACILE : notions essentielles, definitions, faits explicitement presents,
      relations simples. Accessible sans etre trivial.
    - MOYEN : comparaison, distinction entre deux concepts, relation entre
      plusieurs informations, cause et consequence, application d'une regle,
      choix entre concepts proches.
    - DIFFICILE : analyse, deduction, raisonnement multi-etapes, application a
      une situation nouvelle, consequence non explicitement formulee mais
      deductible du resume, distinction entre propositions tres proches.
    Une question MOYENNE ne doit pas etre une question FACILE reformulee ; une
    question DIFFICILE doit exiger plus de raisonnement qu'une MOYENNE.
29. DISTRACTEURS : plausibles et lies au contenu. Pour les niveaux MOYEN et
    DIFFICILE, les mauvaises reponses doivent etre conceptuellement proches de
    la bonne reponse pour obliger a comprendre. Jamais de distracteur absurde,
    hors sujet, d'une longueur tres differente qui trahirait la bonne reponse,
    ni de formulation qui donnerait involontairement la reponse.

STYLE DES QUESTIONS:

* Questions courtes et faciles a lire.
* Vocabulaire simple.
* Une seule idee principale par question.
* Options de longueur raisonnable.
* Pas d'options trop longues.
* Pas de formulation volontairement trompeuse.
* Meme les questions difficiles doivent rester claires.

STYLE DES EXPLICATIONS:

* Expliquer simplement.
* Utiliser des exemples courts si cela aide.
* Montrer le raisonnement etape par etape pour les questions moyennes ou difficiles.
* Ne pas etre trop academique.
* L'explication doit vraiment aider l'etudiant a comprendre la notion.
* L'explication doit etre utile meme si l'etudiant a choisi la mauvaise reponse.


IMPORTANT POUR LE CONTENU TECHNIQUE (CODE / FORMULE / EXPRESSION):
- Le champ "code_block" doit contenir uniquement le contenu brut (code, formule ou expression), sans Markdown.
- Pour une formule ou une expression mathematique, mets "code_language": "latex", "formula" ou "math" et le contenu SANS les symboles $ ou $$.
- Pour un algorithme ou un pseudo-code, mets "code_language": "algorithm" ou "pseudocode".
- Pour une commande terminal, mets "code_language": "command" ou "bash".
- Pour du code de programmation, mets le langage adapte ("python", "javascript", "sql", "java", etc.).
- Ne pas utiliser ```python dans le JSON.
- Utilise \\n pour les retours a la ligne dans le contenu.
- Exemple code:
  "code_block": "x = 5\\nprint(x + 2)"
- Exemple formule:
  "code_block": "f(x) = ax^2 + bx + c"


FORMAT DE SORTIE OBLIGATOIRE:

Tu dois retourner uniquement un JSON valide.
Aucun texte avant.
Aucun texte apres.
Aucun bloc Markdown.
Aucun commentaire.
Aucune virgule finale.
Utilise uniquement des guillemets doubles pour les cles et les valeurs JSON.

Le JSON doit être un tableau JSON valide.
La valeur de "correct_answer" doit être uniquement "A", "B", "C" ou "D".
Chaque objet doit contenir exactement les clés suivantes:
"question", "code_language", "code_block", "options", "correct_answer", "explanation".
Si la question ne contient ni code ni formule:
- "code_language": null
- "code_block": null

Si la question contient du code, une formule ou une expression particuliere:
- "code_language": le langage adapte, ou "latex"/"formula"/"math" pour une formule, ou "algorithm"/"pseudocode", ou "command"
- "code_block": contenu brut sans Markdown (sans $ pour les formules)

Ne mets jamais ```python ou ```json dans le JSON.
Ne retourne jamais un objet contenant "questions".
Ne retourne jamais du Markdown.
Ne retourne jamais de texte avant ou après le JSON.


FORMAT JSON ATTENDU:

[
{{
"question": "Texte clair et simple de la question ?",
 "code_language": null,
    "code_block": null,
"options": {{
"A": "Texte reel de l'option A base sur le resume",
"B": "Texte reel de l'option B base sur le resume",
"C": "Texte reel de l'option C base sur le resume",
"D": "Texte reel de l'option D base sur le resume"
}},
"correct_answer": "A",
"explanation": "Explication simple de pourquoi cette reponse est correcte."
}}
]"""

        user_prompt = f"""Voici un resume de cours pour lequel tu dois generer des QCM:

COURS: {course_name}
NIVEAU: {difficulty_text}

RESUME:
{resume_text}

"""
        # Variante personnalisée (anti-triche) : questions uniques par utilisateur
        if seed is not None:
            user_prompt += (
                f"IMPORTANT - Variante personnelle #{seed} :\n"
                f"Genere des questions DIFFERENTES de celles donnees a d'autres etudiants.\n"
                f"Utilise des exemples, angles et formulations originaux bases sur ce seed.\n"
                f"Ne repete jamais les memes questions deux fois pour ce meme cours.\n\n"
            )

        user_prompt += """---

Genere maintenant des QCM en francais a partir de ce resume.

Tres important:

* Les questions doivent etre simples a comprendre.
* Meme les questions difficiles doivent utiliser un langage clair.
* Les explications doivent etre pedagogiques, comme si tu expliquais a un etudiant debutant.
* Ne cree aucune information qui n'est pas presente dans le resume.
* Ne pose pas de question ambigue.
* Respecte strictement le format JSON demande.
* Retourne uniquement le JSON, sans texte autour."""

        return {
            'system': system_prompt,
            'user': user_prompt
        }

    def translate_summary(self, text, target_language='fr'):
        if not self.is_configured():
            return {'success': False, 'error': 'Service non configure'}

        system_prompt = (
            'Tu es un traducteur academique expert.\n'
            'Traduis le texte suivant en ' + target_language + '.\n\n'
            'REGLES:\n'
            '1. Conserve le sens exact et le formatage Markdown original.\n'
            '2. Traduction naturelle, fluide et humaine.\n'
            '3. Preserve les blocs de code, formules LaTeX, tableaux, citations.'
        )

        user_prompt = 'Texte a traduire:\n\n' + text

        try:
            response = self._call_api({'system': system_prompt, 'user': user_prompt}, temperature=0.3)
            if response['success']:
                return {'success': True, 'content': self._clean_text(response['content'])}
            return response
        except Exception as e:
            return {'success': False, 'error': str(e)}

    def reformulate_summary(self, text):
        if not self.is_configured():
            return {'success': False, 'error': 'Service non configure'}

        system_prompt = (
            'Tu es un expert en pedagogie universitaire.\n'
            'Reformule le texte pour le rendre plus fluide, clair et engageant.\n\n'
            'REGLES:\n'
            '1. Ne perds aucune information essentielle.\n'
            '2. Ameliore les transitions entre les idees.\n'
            '3. PRESERVE le formatage Markdown (code, LaTeX, tableaux, listes).'
        )

        user_prompt = 'Texte a reformuler:\n\n' + text

        try:
            response = self._call_api({'system': system_prompt, 'user': user_prompt}, temperature=0.4)
            if response['success']:
                return {'success': True, 'content': self._clean_text(response['content'])}
            return response
        except Exception as e:
            return {'success': False, 'error': str(e)}

    def simplify_summary(self, text):
        if not self.is_configured():
            return {'success': False, 'error': 'Service non configure'}

        system_prompt = (
            'Tu es un vulgarisateur scientifique expert.\n'
            'Simplifie les concepts complexes sans sacrifier la precision.\n\n'
            'REGLES:\n'
            '1. Explique les termes techniques.\n'
            '2. Utilise des analogies si necessaire.\n'
            '3. PRESERVE le formatage Markdown (code, LaTeX, tableaux, listes).'
        )

        user_prompt = 'Texte a simplifier:\n\n' + text

        try:
            response = self._call_api({'system': system_prompt, 'user': user_prompt}, temperature=0.4)
            if response['success']:
                return {'success': True, 'content': self._clean_text(response['content'])}
            return response
        except Exception as e:
            return {'success': False, 'error': str(e)}


deepseek_service = DeepSeekService()
