import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/widgets/tech_block_widget.dart';
import 'package:resume_plus_clean/widgets/math_formula_view.dart';
import 'package:markdown/markdown.dart' as md;

/// Builder Markdown qui intercepte les blocs dont le langage désigne une
/// FORMULE (` ```latex `, ` ```formula `, ` ```math `…) et les rend avec
/// [TechBlockWidget] — c'est-à-dire dans la MÊME zone dédiée que les QCM
/// (bandeau « FORMULE » + corps lisible).
///
/// Renvoie `null` pour tout le reste (blocs de code, code inline) :
/// flutter_markdown applique alors son rendu habituel, strictement inchangé.
///
/// ⚠️ `isBlockElement()` reste à sa valeur par défaut (`false`) : le déclarer
/// comme tag de bloc ferait aussi passer le code INLINE par ce builder.
class _FormulaBlockBuilder extends MarkdownElementBuilder {

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    // Un bloc de code porte `class="language-xxx"` ; le code inline n'en a pas.
    final className = element.attributes['class'] ?? '';
    if (!className.startsWith('language-')) return null;

    final language = className.substring('language-'.length);
    if (!TechBlockWidget.isFormulaLanguage(language)) return null;

    final content = element.textContent;
    if (content.trim().isEmpty) return null;

    // `withFrame: false` : le tag `pre` encadre déjà ce bloc
    // (codeblockDecoration), on n'ajoute que le bandeau et le corps formule.
    return TechBlockWidget(
      codeLanguage: language,
      codeBlock: content,
      withFrame: false,
    );
  }
}

/// Détecte une formule LaTeX INLINE (`$...$` ou `\(...\)`) et produit un nœud
/// `math-inline` que [_InlineMathBuilder] transforme en rendu mathématique.
///
/// Règle de délimitation (celle de KaTeX/MathJax) : pas d'espace juste APRÈS
/// le `$` ouvrant, ni juste AVANT le `$` fermant. C'est ce qui évite de prendre
/// une paire de prix (« 5 $ ... 10 $ ») pour une formule.
///
/// `$$...$$` est exclu : ces formules-là sont déjà converties en blocs par
/// [AiContentView.normalizeMathBlocks] et ne doivent pas repasser ici.
class _InlineMathSyntax extends md.InlineSyntax {
  _InlineMathSyntax()
      : super(r'(?<!\$)\$(?![\s$])([^\$\n]*?)(?<![\s])\$(?!\$)|\\\(([\s\S]*?)\\\)');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final tex = (match.group(1) ?? match.group(2) ?? '').trim();
    if (tex.isEmpty) return false;
    parser.addNode(md.Element.text('math-inline', tex));
    return true;
  }
}

/// Rend les formules inline repérées par [_InlineMathSyntax].
///
/// Implémente [MarkdownElementBuilder] SANS être un élément de bloc : le widget
/// retourné est donc inséré dans le fil du texte sous forme de `WidgetSpan`.
class _InlineMathBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.textContent.trim();
    if (tex.isEmpty) return null;

    // `display: false` → style « text », la formule reste dans la ligne et
    // s'aligne sur le texte environnant.
    return MathFormulaView(
      tex: tex,
      display: false,
      fontSize: preferredStyle?.fontSize ?? 15,
    );
  }
}

/// Widget d'affichage de contenu IA avec rendu Markdown complet.
///
/// Utilise [flutter_markdown] pour interpréter le Markdown produit par DeepSeek.
/// Supporte :
///   - Blocs de code (```lang) avec fond gris + police monospace
///   - Tableaux Markdown
///   - Citations (>)
///   - Listes ordonnées et non ordonnées
///   - Titres ##, ###
///   - Gras et italique
///   - Sélection de texte
///   - Pagination intelligente par sections
class AiContentView extends StatefulWidget {
  final String content;
  final bool isSelectable;

  /// Appelé à chaque changement de page par l'utilisateur (flèches de
  /// pagination). Permet à l'écran de détail de savoir quelle page est
  /// affichée — c'est le point de départ de la lecture audio.
  final ValueChanged<int>? onPageChanged;

  /// Page imposée par le parent (suivi de la lecture audio Web). `null`
  /// conserve le fonctionnement natif : pagination interne uniquement.
  final int? page;

  const AiContentView({
    super.key,
    required this.content,
    this.isSelectable = true,
    this.onPageChanged,
    this.page,
  });

  /// Nombre de caractères visés par page pour les découpages de repli.
  /// Tant qu'il y a plus de 2000 caractères, il y a AU MOINS 2 pages.
  static const int _charsPerPage = 1800;

  /// Découpe [content] en pages — logique d'affichage PARTAGÉE.
  ///
  /// Exposée en `static` parce que l'écran de détail en a besoin pour connaître
  /// le texte correspondant à la page affichée (lecture audio depuis la page
  /// courante). Elle doit rester la SEULE source du découpage : dupliquer
  /// l'algorithme ferait diverger l'index de page et le texte lu.
  ///
  /// Méthode 1 (propre) : par sections `##` quand elles existent.
  /// Méthode 2 (fallback) : par blocs de ~1800 caractères, en respectant
  /// les sauts de paragraphe pour ne pas couper en milieu de phrase.
  static List<String> splitIntoPages(String rawContent) {
    final pages = <String>[];
    final content = normalizeMathBlocks(rawContent).trim();
    if (content.isEmpty) return pages;

    // ── Méthode 1 : découpage par sections ## ───────────────────
    final sectionPattern = RegExp(r'^##\s+(.*)$', multiLine: true);
    final matches = sectionPattern.allMatches(content).toList();

    if (matches.length >= 2) {
      // Assez de sections → page par section
      for (int i = 0; i < matches.length; i++) {
        final start = matches[i].start;
        final end = (i + 1 < matches.length) ? matches[i + 1].start : content.length;
        final section = content.substring(start, end).trim();

        if (section.length < 300 && pages.isNotEmpty) {
          // Trop petite → fusionner avec la page précédente
          pages.last += '\n\n$section';
        } else {
          pages.add(section);
        }
      }
    }

    // ── Méthode 2 : découpage par caractères (fallback) ─────────
    if (pages.length < 2 && content.length > _charsPerPage) {
      pages.clear();
      final paragraphs = content.split('\n\n');
      String buffer = '';

      for (final para in paragraphs) {
        if (buffer.length + para.length > _charsPerPage && buffer.isNotEmpty) {
          pages.add(buffer.trim());
          buffer = '$para\n\n';
        } else {
          buffer += '$para\n\n';
        }
      }
      if (buffer.trim().isNotEmpty) pages.add(buffer.trim());
    }

    // ── Méthode 3 : découpage par lignes simples ────────────────
    // Contenu sans '##' ni '\n\n' (ex. une liste ou des **pseudo-titres**).
    if (pages.length < 2 && content.length > _charsPerPage) {
      final lines = content.split('\n');
      if (lines.length > 1) {
        pages.clear();
        String buffer = '';
        for (final line in lines) {
          if (buffer.length + line.length > _charsPerPage && buffer.isNotEmpty) {
            pages.add(buffer.trim());
            buffer = '$line\n';
          } else {
            buffer += '$line\n';
          }
        }
        if (buffer.trim().isNotEmpty) pages.add(buffer.trim());
      }
    }

    // ── Méthode 4 : découpage par mots (un seul paragraphe géant) ─
    if (pages.length < 2 && content.length > _charsPerPage) {
      pages.clear();
      String buffer = '';
      for (final word in content.split(' ')) {
        if (buffer.length + word.length > _charsPerPage && buffer.isNotEmpty) {
          pages.add(buffer.trim());
          buffer = '$word ';
        } else {
          buffer += '$word ';
        }
      }
      if (buffer.trim().isNotEmpty) pages.add(buffer.trim());
    }

    // ── Dernier filet : découpage brut par caractères ────────────
    // Garantit qu'aucun contenu long ne reste sur une seule page géante.
    if (pages.length < 2 && content.length > _charsPerPage) {
      pages.clear();
      for (int i = 0; i < content.length; i += _charsPerPage) {
        final end = i + _charsPerPage > content.length ? content.length : i + _charsPerPage;
        pages.add(content.substring(i, end));
      }
    }

    // ── Fallback final : tout en une seule page ─────────────────
    if (pages.isEmpty) pages.add(content);

    return pages;
  }

  /// Style sheet Markdown complet (clair/sombre) utilisable par
  /// AiContentView ET TechBlockWidget pour un rendu identique.
  static MarkdownStyleSheet sharedStyleSheet(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return MarkdownStyleSheet(
      p: GoogleFonts.poppins(
        fontSize: 15, height: 1.7,
        color: theme.colorScheme.onSurface, fontWeight: FontWeight.w400,
      ),
      pPadding: const EdgeInsets.symmetric(vertical: 2),
      h2: GoogleFonts.poppins(
        fontSize: 18, fontWeight: FontWeight.w700,
        color: theme.colorScheme.primary, height: 1.3,
      ),
      h2Padding: const EdgeInsets.only(top: 20, bottom: 8),
      h3: GoogleFonts.poppins(
        fontSize: 16, fontWeight: FontWeight.w600,
        color: theme.colorScheme.onSurface, height: 1.3,
      ),
      h3Padding: const EdgeInsets.only(top: 16, bottom: 6),
      listBullet: GoogleFonts.poppins(
        fontSize: 15, color: theme.colorScheme.primary, fontWeight: FontWeight.w700,
      ),
      listBulletPadding: const EdgeInsets.only(right: 8),
      listIndent: 24,
      strong: GoogleFonts.poppins(
        fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface,
      ),
      em: GoogleFonts.poppins(
        fontStyle: FontStyle.italic, color: theme.colorScheme.onSurface,
      ),
      blockquoteDecoration: BoxDecoration(
        color: theme.colorScheme.primary.withOpacity(0.06),
        border: Border(left: BorderSide(color: theme.colorScheme.primary.withOpacity(0.4), width: 3)),
        borderRadius: BorderRadius.circular(4),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      code: GoogleFonts.jetBrainsMono(
        fontSize: 13,
        color: isDark ? const Color(0xFFE8E8E8) : const Color(0xFF1A1A2E),
        backgroundColor: isDark ? const Color(0xFF2A2A3E) : const Color(0xFFF0F0F5),
      ),
      codeblockDecoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E2E) : const Color(0xFFF5F5FA),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isDark ? const Color(0xFF3A3A4E) : const Color(0xFFE0E0E8), width: 1),
      ),
      codeblockPadding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      tableHead: GoogleFonts.poppins(fontWeight: FontWeight.w600, fontSize: 13, color: theme.colorScheme.onSurface),
      tableBody: GoogleFonts.poppins(fontSize: 13, color: theme.colorScheme.onSurface.withOpacity(0.85)),
      tableBorder: TableBorder.all(color: theme.dividerTheme.color ?? (isDark ? Colors.grey.shade700 : Colors.grey.shade300), width: 1),
      tableColumnWidth: const FlexColumnWidth(),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.dividerTheme.color ?? Colors.grey.shade300, width: 1)),
      ),
      a: GoogleFonts.poppins(color: theme.colorScheme.primary, decoration: TextDecoration.underline),
    );
  }

  /// Transforme les formules LaTeX de bloc (`$$...$$`, `\[...\]`) en blocs de
  /// code clôturés de langage `formula`.
  ///
  /// C'est ce qui fait emprunter aux formules EXACTEMENT le chemin des blocs de
  /// code : le builder `_FormulaBlockBuilder` les intercepte alors pour les
  /// rendre dans une zone dédiée. Sans cette normalisation, flutter_markdown
  /// afficherait les `$$` littéralement.
  ///
  /// Le `$...$` inline est laissé intact : le convertir en bloc couperait le fil
  /// du texte.
  static String normalizeMathBlocks(String content) {
    return content
        .replaceAllMapped(
          RegExp(r'\$\$([\s\S]*?)\$\$'),
          (m) => '\n```formula\n${m.group(1)!.trim()}\n```\n',
        )
        .replaceAllMapped(
          RegExp(r'\\\[([\s\S]*?)\\\]'),
          (m) => '\n```formula\n${m.group(1)!.trim()}\n```\n',
        );
  }

  @override
  State<AiContentView> createState() => _AiContentViewState();
}

class _AiContentViewState extends State<AiContentView> {
  int _currentPage = 0;
  final List<String> _pages = [];

  @override
  void initState() {
    super.initState();
    _splitContent();
  }

  @override
  void didUpdateWidget(AiContentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _splitContent();
    }

    // Page pilotée par la lecture audio : on l'applique uniquement quand le
    // parent la change. Un changement local (flèches) ne sera donc pas écrasé.
    final requested = widget.page;
    if (requested != null &&
        requested != oldWidget.page &&
        requested >= 0 &&
        requested < _pages.length &&
        requested != _currentPage) {
      setState(() => _currentPage = requested);
    }
  }

  /// Recalcule les pages à partir du contenu courant.
  /// Le découpage lui-même vit dans [AiContentView.splitIntoPages] : il est
  /// partagé avec l'écran de détail (lecture audio depuis la page affichée).
  void _splitContent() {
    _pages
      ..clear()
      ..addAll(AiContentView.splitIntoPages(widget.content));
    if (_currentPage >= _pages.length) _currentPage = 0;
  }

  /// Change de page et prévient le parent — c'est ce qui permet à la lecture
  /// audio de démarrer à la page affichée.
  void _goToPage(int page) {
    if (page < 0 || page >= _pages.length || page == _currentPage) return;
    setState(() => _currentPage = page);
    widget.onPageChanged?.call(_currentPage);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.content.isEmpty) return const SizedBox.shrink();
    if (_pages.isEmpty) return const SizedBox.shrink();

    final pageContent = _pages[_currentPage];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Rendu Markdown de la page courante
        Theme(
          data: Theme.of(context).copyWith(
            textTheme: Theme.of(context).textTheme.apply(fontFamily: 'Poppins'),
          ),
          child: MarkdownBody(
            data: pageContent,
            selectable: widget.isSelectable,
            styleSheet: AiContentView.sharedStyleSheet(context),
            extensionSet: md.ExtensionSet.gitHubFlavored,
            // Formules INLINE (`$...$`, `\(...\)`) : sans cette syntaxe,
            // flutter_markdown affichait `$` et les commandes LaTeX brutes.
            inlineSyntaxes: <md.InlineSyntax>[_InlineMathSyntax()],
            builders: <String, MarkdownElementBuilder>{
              // Les formules (` ```latex `, ` ```formula `…) sont rendues dans
              // une zone dédiée ; les blocs de code gardent le rendu par défaut.
              'code': _FormulaBlockBuilder(),
              // Formules inline repérées par `_InlineMathSyntax`.
              'math-inline': _InlineMathBuilder(),
            },
          ),
        ),

        // Pagination (si plus d'une page)
        if (_pages.length > 1) ...[
          const SizedBox(height: 24),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildNavButton(
                icon: Icons.arrow_back_ios_new_rounded,
                onPressed: _currentPage > 0
                    ? () => _goToPage(_currentPage - 1)
                    : null,
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${_currentPage + 1} / ${_pages.length}',
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              _buildNavButton(
                icon: Icons.arrow_forward_ios_rounded,
                onPressed: _currentPage < _pages.length - 1
                    ? () => _goToPage(_currentPage + 1)
                    : null,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildNavButton({
    required IconData icon,
    VoidCallback? onPressed,
  }) {
    final theme = Theme.of(context);
    final bool isDisabled = onPressed == null;
    final color = isDisabled
        ? theme.colorScheme.onSurface.withOpacity(0.3)
        : theme.colorScheme.primary;

    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(
            color: color.withOpacity(0.2),
            width: 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}
