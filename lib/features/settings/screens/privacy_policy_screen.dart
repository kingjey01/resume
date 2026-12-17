import 'package:flutter/material.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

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
                'Politique de Confidentialité',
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
                  title: '1. Données conservées sur votre appareil',
                  content: '''
Vos cours personnels, universités/filières/promotions personnelles, résumés, transcriptions, QCM, réponses et résultats de tentatives sont conçus pour être conservés durablement dans le stockage local de l'application (base SQLite sur mobile). Les fichiers audio sont conservés dans le stockage privé de l'application ; seules leurs références et métadonnées figurent dans la base locale. Ces contenus restent accessibles hors connexion sur l'appareil qui les détient.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title:
                      '2. Avertissement — changement, perte ou réinitialisation du téléphone',
                  content: '''
IMPORTANT : les données personnelles conservées uniquement sur votre téléphone ne sont pas transférées automatiquement vers un nouvel appareil. En cas de changement, de perte, de réinitialisation ou de remplacement du téléphone, vos cours, résumés, QCM et tentatives sont perdus pour l'instant : aucune restauration n'est disponible actuellement. Notre équipe technique travaille sur une solution de récupération prévue dans une prochaine mise à jour. Se connecter avec le même numéro de téléphone ne garantit pas la récupération automatique des contenus locaux.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '3. Traitement temporaire des fichiers audio',
                  content: '''
Pour transcrire un audio et générer un résumé ou un QCM, le fichier est transmis à nos serveurs puis aux prestataires techniques nécessaires : Deepgram pour la transcription automatique et des services d'intelligence artificielle (DeepSeek) pour la génération des résumés et QCM. Ces traitements sont temporaires. Les résultats intermédiaires (session, transcription, résumé, QCM) peuvent être conservés temporairement sur le serveur jusqu'à ce que leur enregistrement local soit confirmé ; l'application déclenche alors l'archivage local et la suppression des contenus personnels temporaires côté serveur, tout en conservant l'historique des mouvements de crédits d'heures et les données techniques nécessaires. N'envoyez pas d'audio contenant des informations que vous n'êtes pas autorisé à traiter.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '4. Données conservées sur les serveurs',
                  content: '''
Le serveur conserve uniquement les éléments nécessaires au fonctionnement centralisé : compte et authentification (nom, identifiant public, numéro de téléphone et mécanismes OTP), abonnements et paiements, portefeuille de crédits d'heures (soldes d'essai, bonus et achetés), historique des mouvements (achats, réservations, consommations, remboursements, ajustements), historique des bonus de parrainage, notifications et leur historique, journaux et données techniques de sécurité. Le parrain voit le lien de parrainage nécessaire à l'attribution de son bonus. Les cours, résumés et QCM personnels ne sont pas destinés à rester durablement dans les tables centrales après confirmation de leur archivage local.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '5. Partage avec les prestataires',
                  content: '''
Nous ne partageons vos données qu'avec les prestataires nécessaires au service : hébergement et infrastructure, prestataires de paiement (Mobile Money, plateformes d'achat intégré), Deepgram et services d'intelligence artificielle pour le traitement demandé, service de notifications push, et autorités légales si la loi l'exige. Ces prestataires n'utilisent les données que pour fournir le service concerné.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '6. Sécurité',
                  content: '''
Nous mettons en œuvre des mesures raisonnables : accès restreint aux données serveur, connexions chiffrées (HTTPS) et contrôle des accès applicatifs. Aucun système n'est infaillible ; vous devez protéger votre téléphone et votre compte.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '7. Vos droits',
                  content: '''
Vous pouvez accéder à vos données, modifier vos informations depuis l'application, demander la suppression de votre compte, vous opposer à certains traitements ou contacter le support pour toute question sur vos données personnelles. Les contenus locaux sont supprimés lorsque vous désinstallez l'application ou effacez ses données ; les données serveur sont traitées selon les délais ci-dessous.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '8. Conservation et suppression',
                  content: '''
Les données de compte sont conservées pendant la durée d'activité du compte, puis selon les délais légaux applicables. Les données financières et justificatifs de paiement peuvent être conservés plus longtemps pour obligations légales et ne sont pas supprimés avec les contenus pédagogiques. Les résultats de traitement temporaires côté serveur sont supprimés après confirmation de l'archivage local ou par les procédures de nettoyage prévues. Une suppression immédiate automatique de toutes les copies serveur n'est pas garantie avant ces confirmations et délais techniques.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '9. Cookies et technologies similaires',
                  content: '''
L'application utilise des mécanismes techniques de session et de mémorisation de préférences (jetons d'authentification, stockage local). Le site vitrine peut utiliser des technologies similaires pour son fonctionnement et la mesure d'audience. Vous pouvez gérer les cookies dans les paramètres de votre navigateur.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '10. Modifications de cette Politique',
                  content: '''
Nous pouvons modifier cette politique pour refléter l'évolution réelle du service. Les modifications sont notifiées par e-mail, notification dans l'application ou publication sur notre site. Elles prennent effet 30 jours après notification, sauf obligation légale contraire.
                  ''',
                ),

                _buildSection(
                  textColor: theme.colorScheme.onSurface,
                  title: '11. Contact',
                  content: '''
Pour toute question concernant cette politique de confidentialité :
• E-mail : jeyyeta01@gmail.com
• Téléphone : 0996816806
• Site web : muhtasari.com
Nous répondrons à votre demande dans un délai de 30 jours.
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
