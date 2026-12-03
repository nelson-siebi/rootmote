import 'package:flutter/material.dart';
import '../core/client.dart';
import '../core/theme.dart';

/// Hub Outils V2 : chaque fonctionnalité avancée ouvrira sa propre page dédiée.
class ToolsHubScreen extends StatelessWidget {
  final RootMoteClient client;
  const ToolsHubScreen({super.key, required this.client});

  void _showPhaseInfo(BuildContext context, String title, String detail) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: RootMoteTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              detail,
              style: const TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary, height: 1.45),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Compris'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        const Text(
          'Outils avancés',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
        const SizedBox(height: 4),
        const Text(
          'Chaque outil dispose de sa propre interface complète et de ses réglages dédiés.',
          style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary),
        ),
        const SizedBox(height: 20),
        _ToolTile(
          icon: Icons.folder_open_rounded,
          title: 'Explorateur de fichiers PC',
          subtitle: 'Parcourir disques et dossiers, détails, télécharger & envoyer',
          badge: 'Phase 2',
          onTap: () => _showPhaseInfo(
            context,
            'Explorateur de fichiers PC (Phase 2)',
            'Parcourez vos disques Windows/Linux, consultez la taille et les détails de chaque fichier, et lancez des téléchargements ou envois directement depuis votre téléphone.',
          ),
        ),
        _ToolTile(
          icon: Icons.monitor_heart_rounded,
          title: 'Système & Presse-papiers',
          subtitle: 'CPU, RAM, disques en direct, presse-papiers PC ↔ Mobile, Veille/Arrêt',
          badge: 'Phase 2',
          onTap: () => _showPhaseInfo(
            context,
            'Système & Presse-papiers (Phase 2)',
            'Consultez l’état matériel du PC en direct, synchronisez votre presse-papiers en 1 clic et verrouillez ou mettez en veille votre PC à distance.',
          ),
        ),
        _ToolTile(
          icon: Icons.swap_vert_circle_rounded,
          title: 'Gestionnaire de Transferts',
          subtitle: 'Reprise automatique après coupure, pause, relance & SHA-256',
          badge: 'Phase 3',
          onTap: () => _showPhaseInfo(
            context,
            'Transferts Ultra-Robustes (Phase 3)',
            'Transferts découpés en morceaux de 64 Ko avec vérification d’intégrité SHA-256, pause/reprise manuelle et reprise automatique exacte après coupure réseau.',
          ),
        ),
        _ToolTile(
          icon: Icons.screen_share_rounded,
          title: 'Partage d’écran bidirectionnel',
          subtitle: 'Écran PC sur mobile avec contrôle tactile direct & Mobile → PC',
          badge: 'Phase 4',
          onTap: () => _showPhaseInfo(
            context,
            'Partage d’écran (Phase 4)',
            'Affichez l’écran de votre PC sur votre téléphone, déplacez et cliquez directement sur l’image, ou projetez l’écran de votre téléphone sur votre PC.',
          ),
        ),
        _ToolTile(
          icon: Icons.videocam_rounded,
          title: 'Caméra Live bidirectionnelle',
          subtitle: 'Téléphone en webcam HD pour PC & Webcam PC sur mobile',
          badge: 'Phase 5',
          onTap: () => _showPhaseInfo(
            context,
            'Caméra Live (Phase 5)',
            'Utilisez la caméra de votre téléphone comme webcam sans fil pour le PC, ou visualisez la webcam de votre PC en direct sur votre mobile.',
          ),
        ),
      ],
    );
  }
}

class _ToolTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String badge;
  final VoidCallback onTap;

  const _ToolTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: RootMoteTokens.surface,
        borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
        border: Border.all(color: RootMoteTokens.border),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceRaised,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: RootMoteTokens.signal, size: 22),
        ),
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            subtitle,
            style: const TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary),
          ),
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceRaised,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: RootMoteTokens.border),
          ),
          child: Text(
            badge,
            style: const TextStyle(fontSize: 11, color: RootMoteTokens.textSecondary),
          ),
        ),
        onTap: onTap,
      ),
    );
  }
}
