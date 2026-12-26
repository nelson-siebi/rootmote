import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    final paths = await pickLocalFiles();
    if (paths.isEmpty) return;

    String defaultDir = 'C:\\Users\\Public\\Downloads';
    final rootsList = <Map<String, String>>[];
    final rootsRes = await widget.manager.client.callRpc({'cmd': 'fs.roots'});
    if (rootsRes['ok'] == true) {
      final roots =
          ((rootsRes['data'] as Map<String, dynamic>)['roots']
              as List<dynamic>?) ??
          [];
      for (final r in roots) {
        final m = r as Map<String, dynamic>;
        final name = (m['name'] ?? '').toString();
        final p = (m['path'] ?? '').toString();
        if (p.isNotEmpty) rootsList.add({'name': name, 'path': p});
        final n = name.toLowerCase();
        if (n.contains('téléchargements') ||
            n.contains('downloads') ||
            n.contains('home')) {
          defaultDir = p;
        }
      }
    }

    if (!mounted) return;
    final pathCtrl = TextEditingController(text: defaultDir);
    final chosenDir = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dossier de destination sur PC'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: pathCtrl,
                decoration: const InputDecoration(
                  labelText: 'Chemin sur le PC',
                ),
              ),
              if (rootsList.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Accès rapide :',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: rootsList
                      .map(
                        (r) => ActionChip(
                          label: Text(r['name'] ?? '', style: const TextStyle(fontSize: 11.5)),
                          onPressed: () => pathCtrl.text = r['path'] ?? defaultDir,
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, pathCtrl.text.trim()),
            child: const Text('Envoyer ici'),
          ),
        ],
      ),
    );
    if (chosenDir == null || chosenDir.isEmpty) return;
    for (final p in paths) {
      await widget.manager.startUpload(localPath: p, remoteDir: chosenDir);
    }
  }

  Future<void> _configureMobileDownloadDir() async {
    final ctrl = TextEditingController(
      text: widget.manager.customDownloadDir ?? '/storage/emulated/0/Download/RootMote',
    );
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dossier de réception mobile'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                labelText: 'Dossier sur le téléphone',
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Laissez vide pour utiliser Download/RootMote par défaut.',
              style: TextStyle(fontSize: 11.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Par défaut'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    if (saved != null) {
      await widget.manager.setCustomDownloadDir(saved.isEmpty ? null : saved);
    }
  }

  Future<void> _showTaskDetails(TransferTask t) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t.fileName,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (File(t.localPath).existsSync() &&
                RegExp(r'\.(png|jpe?g|webp|gif|bmp)$', caseSensitive: false).hasMatch(t.fileName)) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  File(t.localPath),
                  height: 170,
                  width: double.infinity,
                  fit: BoxFit.contain,
                ),
              ),
            ] else if (File(t.localPath).existsSync() &&
                RegExp(r'\.(txt|log|json|md|csv|xml|ya?ml|ini|conf|dart|rs|py|js|ts|html|css|sh|bat)$', caseSensitive: false)
                    .hasMatch(t.fileName)) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: RootMoteTokens.surfaceRaisedOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: RootMoteTokens.borderOf(context)),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    () {
                      try {
                        final raw = File(t.localPath).readAsStringSync();
                        return raw.length > 4000 ? '${raw.substring(0, 4000)}\n…' : raw;
                      } catch (_) {
                        return '(Aperçu texte indisponible)';
                      }
                    }(),
                    style: RootMoteTokens.tabular.copyWith(fontSize: 11),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (File(t.localPath).existsSync())
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          final ok = await openLocalFile(t.localPath);
                          if (!ok && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Aucune application trouvée pour ouvrir ce fichier.',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.open_in_new_rounded, size: 17),
                        label: const Text('Ouvrir'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          final ok = await shareLocalFile(t.localPath);
                          if (!ok && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Partage impossible pour ce fichier.',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.share_rounded, size: 17),
                        label: const Text('Partager'),
                      ),
                    ),
                  ],
                ),
              ),
            Text(
              'Enregistré sur le téléphone :\n${t.localPath}',
              style: RootMoteTokens.tabular.copyWith(
                fontSize: 12,
                color: RootMoteTokens.textSecondaryOf(ctx),
              ),
            ),
            if (t.remotePath.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Chemin PC :\n${t.remotePath}',
                style: RootMoteTokens.tabular.copyWith(
                  fontSize: 12,
                  color: RootMoteTokens.textSecondaryOf(ctx),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: t.localPath));
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Chemin copié dans le presse-papiers',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('Copier chemin'),
                  ),
                ),
                const SizedBox(width: 10),
                if (t.direction == TransferDirection.downloadFromPc)
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        try {
                          final f = File(t.localPath);
                          if (await f.exists()) await f.delete();
                        } catch (_) {}
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Fichier supprimé du téléphone'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: RootMoteTokens.danger,
                      ),
                      label: const Text('Supprimer'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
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
            tooltip: 'Dossier de réception mobile',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _configureMobileDownloadDir,
          ),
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
                    Icon(
                      Icons.swap_vert_circle_outlined,
                      size: 48,
                      color: RootMoteTokens.textMutedOf(context),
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
                    Text(
                      'Téléchargez un fichier depuis l’Explorateur PC ou envoyez un fichier depuis votre téléphone.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: RootMoteTokens.textSecondaryOf(context),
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
                return InkWell(
                  borderRadius: BorderRadius.circular(
                    RootMoteTokens.radiusSurface,
                  ),
                  onTap: () => _showTaskDetails(t),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: RootMoteTokens.surfaceOf(context),
                      borderRadius: BorderRadius.circular(
                        RootMoteTokens.radiusSurface,
                      ),
                      border: Border.all(
                        color: isErr
                            ? RootMoteTokens.danger.withValues(alpha: 0.5)
                            : isDone
                            ? RootMoteTokens.signalOf(context)
                                  .withValues(alpha: 0.5)
                            : RootMoteTokens.borderOf(context),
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
                                  : RootMoteTokens.signalOf(context),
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
                                color: RootMoteTokens.textSecondaryOf(context),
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
                            backgroundColor: RootMoteTokens.bgOf(context),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                isDone
                                    ? '${_statusLabel(t)} · Appuyer pour détails'
                                    : _statusLabel(t),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isErr
                                      ? RootMoteTokens.danger
                                      : isDone
                                      ? RootMoteTokens.signalOf(context)
                                      : RootMoteTokens.textSecondaryOf(context),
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
                                icon: Icon(
                                  Icons.play_arrow_rounded,
                                  size: 20,
                                  color: RootMoteTokens.signalOf(context),
                                ),
                                onPressed: () =>
                                    widget.manager.resumeOrRetry(t),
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
                  ),
                );
              },
            ),
    );
  }
}
