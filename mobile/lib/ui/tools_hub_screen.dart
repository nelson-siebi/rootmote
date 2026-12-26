import 'package:flutter/material.dart';

import '../core/client.dart';
import '../core/theme.dart';
import '../core/transfer_manager.dart';
import 'camera_screen.dart';
import 'file_explorer_screen.dart';
import 'remote_desktop_screen.dart';
import 'screen_share_screen.dart';
import 'system_screen.dart';
import 'transfers_screen.dart';

/// Hub Outils V2 : chaque fonctionnalité avancée ouvrira sa propre page dédiée.
class ToolsHubScreen extends StatelessWidget {
  final RootMoteClient client;
  final TransferManager transfers;
  const ToolsHubScreen({
    super.key,
    required this.client,
    required this.transfers,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        const Text(
          'Outils avancés',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Chaque outil dispose de sa propre interface complète et de ses réglages dédiés.',
          style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondaryOf(context)),
        ),
        const SizedBox(height: 20),
        _ToolTile(
          icon: Icons.folder_open_rounded,
          title: 'Explorateur de fichiers PC',
          subtitle: 'Parcourir disques et dossiers, télécharger & envoyer des fichiers',
          badge: 'Actif',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  FileExplorerScreen(client: client, transfers: transfers),
            ),
          ),
        ),
        _ToolTile(
          icon: Icons.monitor_heart_rounded,
          title: 'Système & Presse-papiers',
          subtitle: 'CPU, RAM, disques en direct, presse-papiers PC ↔ Mobile, Veille/Arrêt',
          badge: 'Actif',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => SystemScreen(client: client)),
          ),
        ),
        _ToolTile(
          icon: Icons.swap_vert_circle_rounded,
          title: 'Gestionnaire de Transferts',
          subtitle:
              'Reprise automatique après coupure, pause, relance & SHA-256',
          badge: 'Actif',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TransfersScreen(manager: transfers),
            ),
          ),
        ),
        _ToolTile(
          icon: Icons.dashboard_customize_rounded,
          title: 'Bureau Complet (Écran + Clavier + Souris)',
          subtitle:
              'Voir l’écran PC avec curseur + pavé souris (Clic G/D/Scroll), clavier & raccourcis',
          badge: 'Nouveau',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RemoteDesktopScreen(client: client),
            ),
          ),
        ),
        _ToolTile(
          icon: Icons.screen_share_rounded,
          title: 'Partage d’écran bidirectionnel',
          subtitle:
              'Écran PC sur mobile avec contrôle tactile direct & Mobile → PC',
          badge: 'Actif',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ScreenShareScreen(client: client),
            ),
          ),
        ),
        _ToolTile(
          icon: Icons.videocam_rounded,
          title: 'Caméra Live bidirectionnelle',
          subtitle: 'Téléphone en webcam HD pour PC/OBS & Webcam PC sur mobile',
          badge: 'Actif',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => CameraScreen(client: client)),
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
        color: RootMoteTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
        border: Border.all(color: RootMoteTokens.borderOf(context)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: RootMoteTokens.raisedOf(context),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: RootMoteTokens.signalOf(context), size: 22),
        ),
        title: Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: RootMoteTokens.textSecondaryOf(context),
            ),
          ),
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceRaisedOf(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Text(
            badge,
            style: TextStyle(
              fontSize: 11,
              color: RootMoteTokens.textSecondaryOf(context),
            ),
          ),
        ),
        onTap: onTap,
      ),
    );
  }
}
