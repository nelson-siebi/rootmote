import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../core/transfer_manager.dart';

class TransfersScreen extends StatefulWidget {
  final TransferManager manager;
  const TransfersScreen({super.key, required this.manager});

  @override
  State<TransfersScreen> createState() => _TransfersScreenState();
}

class _TransfersScreenState extends State<TransfersScreen> {
  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _pickAndUpload() async {
    final path = await pickLocalFile();
    if (path == null) return;
    // Send to PC Downloads/RootMote by default via fs.roots lookup
    String targetDir = 'C:\\Users\\Public\\Downloads';
    final rootsRes = await widget.manager.client.callRpc({'cmd': 'fs.roots'});
    if (rootsRes['ok'] == true) {
      final roots =
          ((rootsRes['data'] as Map<String, dynamic>)['roots']
              as List<dynamic>?) ??
          [];
      for (final r in roots) {
        final m = r as Map<String, dynamic>;
        final n = (m['name'] ?? '').toString().toLowerCase();
        if (n.contains('téléchargements') ||
            n.contains('downloads') ||
            n.contains('home')) {
          targetDir = (m['path'] ?? targetDir).toString();
          break;
        }
      }
    }
    await widget.manager.startUpload(localPath: path, remoteDir: targetDir);
  }

  String _fmtBytes(int b) {
    if (b < 1024) return '$b o';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} Ko';
    return '${(b / (1024 * 1024)).toStringAsFixed(2)} Mo';
  }

  String _statusLabel(TransferTask t) => switch (t.status) {
    TransferStatus.queued => 'En file',
    TransferStatus.running =>
      '${(t.speedBps / (1024 * 1024)).toStringAsFixed(2)} Mo/s · ~${t.etaSeconds}s',
    TransferStatus.paused => 'En pause (reprise exacte prête)',
    TransferStatus.verifying => 'Vérification SHA-256...',
    TransferStatus.completed =>
      t.shaVerified ? 'Terminé · SHA-256 vérifié ✓' : 'Terminé',
    TransferStatus.failed => t.error ?? 'Échec',
    TransferStatus.cancelled => 'Annulé',
  };

  @override
  Widget build(BuildContext context) {
    final tasks = widget.manager.tasks;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Gestionnaire de Transferts'),
        actions: [
          IconButton(
            tooltip: 'Envoyer un fichier au PC',
            icon: const Icon(Icons.upload_file_rounded),
            onPressed: _pickAndUpload,
          ),
        ],
      ),
      body: tasks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.swap_vert_circle_outlined,
                      size: 48,
                      color: RootMoteTokens.textMuted,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Aucun transfert en cours',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Téléchargez un fichier depuis l’Explorateur PC ou envoyez un fichier depuis votre téléphone.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: RootMoteTokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _pickAndUpload,
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: const Text('Envoyer un fichier au PC'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: tasks.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, i) {
                final t = tasks[i];
                final isErr = t.status == TransferStatus.failed;
                final isDone = t.status == TransferStatus.completed;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: RootMoteTokens.surface,
                    borderRadius: BorderRadius.circular(
                      RootMoteTokens.radiusSurface,
                    ),
                    border: Border.all(
                      color: isErr
                          ? RootMoteTokens.danger.withValues(alpha: 0.5)
                          : isDone
                          ? RootMoteTokens.signal.withValues(alpha: 0.5)
                          : RootMoteTokens.border,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            t.direction == TransferDirection.downloadFromPc
                                ? Icons.download_rounded
                                : Icons.upload_rounded,
                            color: isErr
                                ? RootMoteTokens.danger
                                : RootMoteTokens.signal,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t.fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${_fmtBytes(t.transferredBytes)} / ${_fmtBytes(t.totalBytes)}',
                            style: RootMoteTokens.tabular.copyWith(
                              fontSize: 11,
                              color: RootMoteTokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: t.status == TransferStatus.verifying
                              ? null
                              : t.progress,
                          minHeight: 6,
                          backgroundColor: RootMoteTokens.bg,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _statusLabel(t),
                              style: TextStyle(
                                fontSize: 12,
                                color: isErr
                                    ? const Color(0xFFFCA5A5)
                                    : isDone
                                    ? RootMoteTokens.signal
                                    : RootMoteTokens.textSecondary,
                              ),
                            ),
                          ),
                          if (t.status == TransferStatus.running)
                            IconButton(
                              tooltip: 'Pause',
                              icon: const Icon(Icons.pause_rounded, size: 20),
                              onPressed: () => widget.manager.pause(t),
                            ),
                          if (t.status == TransferStatus.paused ||
                              t.status == TransferStatus.failed)
                            IconButton(
                              tooltip: 'Reprendre / Relancer',
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 20,
                                color: RootMoteTokens.signal,
                              ),
                              onPressed: () => widget.manager.resumeOrRetry(t),
                            ),
                          if (t.status == TransferStatus.running ||
                              t.status == TransferStatus.paused)
                            IconButton(
                              tooltip: 'Annuler',
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: RootMoteTokens.danger,
                              ),
                              onPressed: () => widget.manager.cancel(t),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
