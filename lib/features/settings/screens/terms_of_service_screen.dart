import 'package:flutter/material.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

class TermsOfServiceScreen extends StatelessWidget {
  const TermsOfServiceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: CustomScrollView(
        slivers: [
          // Header
          SliverAppBar(
            expandedHeight: 120,
            pinned: true,
            backgroundColor: AppTheme.primaryBlue,
            foregroundColor: Colors.white,
            flexibleSpace: FlexibleSpaceBar(
              title: const Text(
                "Conditions d'Utilisation",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              titlePadding:
                  const EdgeInsets.only(left: 72, bottom: 16, right: 16),
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppTheme.primaryBlueDark,
                      AppTheme.primaryBlue,
                      AppTheme.primaryBlueLight,
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Contenu
          SliverPadding(
            padding: const EdgeInsets.all(20),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '1. Acceptation des Conditions',
                  content: '''
En utilisant Muhtasari+, vous acceptez les présentes conditions d'utilisation. Si vous ne les acceptez pas, n'utilisez pas l'application. Ces conditions s'appliquent à tous les utilisateurs.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '2. Description du Service',
                  content: '''
Muhtasari+ est un espace personnel d'apprentissage. Chaque utilisateur peut créer librement ses propres cours, enregistrer ou importer des fichiers audio, lancer leur transcription automatique, générer des résumés et des QCM, puis consulter et organiser ses contenus. Aucune autorisation d'un Chef de Promotion ni appartenance à une université partenaire n'est requise pour créer ses cours personnels.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '3. Compte Utilisateur',
                  content: '''
Pour utiliser Muhtasari+, vous devez créer un compte avec des informations exactes, maintenir vos informations à jour et ne pas partager votre compte. Vous êtes responsable des activités effectuées depuis votre compte.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '4. Crédits d\'heures, Forfaits, Abonnements et Essai',
                  content: '''
Le traitement des enregistrements personnels (transcription et génération du résumé) fonctionne avec des crédits d'heures prépayés, gérés dans un portefeuille personnel. Vous pouvez acheter des forfaits d'heures (30 minutes, 1 h, 2 h, 3 h, 5 h, 10 h, 20 h ou tout autre volume défini dans l'administration). Les forfaits disponibles, leurs volumes et leurs prix sont définis exclusivement par l'administration et affichés dans l'application avant l'achat ; ils peuvent être modifiés par l'éditeur. Les crédits achetés, les crédits d'essai et les bonus de parrainage sont conservés séparément dans votre portefeuille. La consommation correspond à la durée réelle de la session audio traitée ; la transcription et la génération du résumé d'une même session ne donnent lieu qu'à une seule consommation de crédits. Une réservation est effectuée avant traitement ; en cas d'échec technique ou d'annulation, les crédits réservés sont remboursés. Chaque fichier audio envoyé pour transcription est limité à 3 heures maximum, indépendamment du solde disponible. Chaque nouveau compte reçoit un crédit d'essai unique (30 minutes par défaut, paramétrable dans l'administration). Le parrain reçoit un bonus d'une heure (paramétrable) uniquement après le premier achat éligible de son filleul d'au moins 3 heures (paramétrable), une seule fois et après validation du paiement. Les abonnements existants restent soumis à leurs propres conditions, durées et avantages. Les paiements sont traités par les prestataires affichés dans l'application (Mobile Money, plateformes d'achat intégré).
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '5. Contenus et Responsabilités',
                  content: '''
Vous restez responsable des cours, enregistrements, fichiers importés et contenus que vous créez ou transmettez. Vous devez disposer des droits nécessaires et respecter la confidentialité des personnes enregistrées. Les transcriptions, résumés et QCM sont produits automatiquement par des services d'intelligence artificielle : ils peuvent contenir des erreurs ou des omissions et doivent être vérifiés avant toute utilisation académique. L'enregistrement ou l'import de contenus illicites, offensants ou portant atteinte aux droits d'autrui est interdit.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '6. Stockage Local des Données',
                  content: '''
Les cours personnels, résumés, QCM, tentatives, transcriptions et fichiers audio sont conservés sur votre appareil. En cas de changement de téléphone, de perte, de réinitialisation ou de remplacement de l'appareil, ces données personnelles sont perdues pour l'instant : aucune restauration n'est disponible actuellement. Notre équipe technique travaille sur une solution de récupération qui sera proposée dans une prochaine mise à jour. La simple reconnexion avec le même numéro de téléphone ne permet pas de récupérer automatiquement les contenus locaux.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '7. Comportement de l\'Utilisateur',
                  content: '''
Vous vous engagez à ne pas tenter de pirater ou perturber le service, à ne pas utiliser l'application à des fins illégales, à ne pas contourner les quotas ou les protections, et à ne pas porter atteinte aux droits d'autrui. Tout non-respect peut entraîner la suspension du compte.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '8. Confidentialité et Données Personnelles',
                  content: '''
Le traitement de vos données est décrit dans notre politique de confidentialité. Les fichiers audio peuvent être transmis temporairement à nos serveurs et à nos prestataires techniques (transcription et intelligence artificielle) pour produire les résultats demandés. Les données de compte, abonnements, paiements, portefeuille de crédits d'heures (soldes et historique des mouvements), parrainage et notifications sont conservées sur nos serveurs pour le fonctionnement du service.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '9. Disponibilité et Limites Techniques',
                  content: '''
Le service dépend de prestataires tiers (transcription, intelligence artificielle, hébergement, paiements) et peut être interrompu pour maintenance ou pour des raisons techniques. La durée maximale d'un audio (3 heures par fichier), les forfaits d'heures et les formats acceptés peuvent évoluer et sont indiqués dans l'application. Nous ne garantissons pas une disponibilité permanente ni l'absence d'erreurs.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '10. Limitation de Responsabilité',
                  content: '''
Muhtasari+ est fourni en l'état. Nous ne garantissons pas l'exactitude de tous les contenus générés, l'absence d'erreurs ni la compatibilité avec tous les appareils. Dans les limites permises par la loi, notre responsabilité est limitée au montant payé pour le service concerné.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '11. Résiliation',
                  content: '''
Vous pouvez supprimer votre compte à tout moment depuis les paramètres. Nous pouvons suspendre ou résilier un compte en cas de violation de ces conditions, de fraude ou d'usage nuisible au service ou à des tiers.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '12. Modifications des Conditions',
                  content: '''
Nous pouvons modifier ces conditions pour refléter l'évolution du service. Les modifications sont notifiées par e-mail, notification dans l'application ou publication sur notre site. Elles prennent effet 7 jours après notification, sauf obligation légale contraire.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '13. Droit Applicable',
                  content: '''
Ces conditions sont régies par le droit congolais. Tout litige sera soumis aux tribunaux compétents de la République Démocratique du Congo, après tentative de résolution amiable.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '14. Contact',
                  content: '''
Pour toute question concernant ces conditions :
• E-mail : jeyyeta01@gmail.com
• Téléphone : 0996816806
• Site web : muhtasari.com
                  ''',
                ),

                const SizedBox(height: 40),

                // Date de mise à jour
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: theme.colorScheme.outline.withOpacity(0.2)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline,
                          color: theme.colorScheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Dernière mise à jour : 14 décembre 2026',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface.withOpacity(0.7),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 40),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required String content,
    required Color textColor,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppTheme.primaryBlue,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            content.trim(),
            style: TextStyle(
              fontSize: 15,
              height: 1.6,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
