import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/theme.dart';
import '../core/transfer_manager.dart';
import 'transfers_screen.dart';

class FileExplorerScreen extends StatefulWidget {
  final RootMoteClient client;
  final TransferManager transfers;
  const FileExplorerScreen({
    super.key,
    required this.client,
    required this.transfers,
  });

  @override
  State<FileExplorerScreen> createState() => _FileExplorerScreenState();
}

class _FileExplorerScreenState extends State<FileExplorerScreen> {
  List<Map<String, dynamic>> _roots = [];
  List<Map<String, dynamic>> _entries = [];
  String _currentPath = '';
  String? _parentPath;
  String _filter = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRoots();
  }

  Future<void> _loadRoots() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.client.callRpc({'cmd': 'fs.roots'});
    if (!mounted) return;
    if (res['ok'] == true) {
      final raw =
          ((res['data'] as Map<String, dynamic>)['roots'] as List<dynamic>?) ??
          [];
      setState(() {
        _roots = raw.cast<Map<String, dynamic>>();
        _currentPath = '';
        _parentPath = null;
        _entries = [];
        _loading = false;
      });
    } else {
      setState(() {
        _error = (res['error'] ?? 'Erreur explorateur').toString();
        _loading = false;
      });
    }
  }

  Future<void> _openDir(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.client.callRpc({'cmd': 'fs.list', 'path': path});
    if (!mounted) return;
    if (res['ok'] == true) {
      final data = res['data'] as Map<String, dynamic>;
      final raw = (data['entries'] as List<dynamic>?) ?? [];
      setState(() {
        _currentPath = (data['path'] ?? path).toString();
        _parentPath = data['parent']?.toString();
        _entries = raw.cast<Map<String, dynamic>>();
        _loading = false;
      });
    } else {
      setState(() {
        _error = (res['error'] ?? 'Accès refusé').toString();
        _loading = false;
      });
    }
  }

  void _goUp() {
    if (_parentPath != null && _parentPath!.isNotEmpty) {
      _openDir(_parentPath!);
    } else {
      _loadRoots();
    }
  }

  Future<void> _downloadFolder(String remoteDir, String folderName) async {
    int count = 0;
    Future<void> walk(String dir, int depth) async {
      if (depth > 3) return;
      final res = await widget.client.callRpc({'cmd': 'fs.list', 'path': dir});
      if (res['ok'] != true) return;
      final entries =
          ((res['data'] as Map<String, dynamic>)['entries']
              as List<dynamic>?) ??
          [];
      for (final raw in entries) {
        final e = raw as Map<String, dynamic>;
        final p = (e['path'] ?? '').toString();
        final n = (e['name'] ?? '').toString();
        if (e['is_dir'] == true) {
          await walk(p, depth + 1);
        } else {
          final sz = (e['size'] as num?)?.toInt() ?? 0;
          await widget.transfers.startDownload(
            remotePath: p,
            fileName: '${folderName}_$n',
            knownSize: sz,
          );
          count++;
        }
      }
    }

    await walk(remoteDir, 0);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$count fichier(s) du dossier « $folderName » mis en file de téléchargement.',
          ),
        ),
      );
      if (count > 0) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TransfersScreen(manager: widget.transfers),
          ),
        );
      }
    }
  }

  Future<void> _uploadToCurrentDir() async {
    if (_currentPath.isEmpty) return;
    final paths = await pickLocalFiles();
    if (paths.isEmpty) return;
    for (final localPath in paths) {
      await widget.transfers.startUpload(
        localPath: localPath,
        remoteDir: _currentPath,
      );
    }
    if (mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TransfersScreen(manager: widget.transfers),
        ),
      );
    }
  }

  Future<void> _createFolderDialog() async {
    if (_currentPath.isEmpty) return;
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau dossier'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Nom du dossier'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Créer'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    final sep = _currentPath.contains('\\') ? '\\' : '/';
    final full = _currentPath.endsWith(sep)
        ? '$_currentPath$name'
        : '$_currentPath$sep$name';
    final res = await widget.client.callRpc({'cmd': 'fs.mkdir', 'path': full});
    if (res['ok'] == true) {
      _openDir(_currentPath);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((res['error'] ?? 'Erreur').toString())),
      );
    }
  }

  Future<void> _showEntryDetails(Map<String, dynamic> entry) async {
    final path = (entry['path'] ?? '').toString();
    final name = (entry['name'] ?? '').toString();
    final isDir = entry['is_dir'] == true;
    final size = (entry['size'] as num?)?.toInt() ?? 0;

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
              name,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              path,
              style: RootMoteTokens.tabular.copyWith(
                fontSize: 12,
                color: RootMoteTokens.textSecondaryOf(context),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              isDir ? 'Type : Dossier' : 'Taille : ${_formatBytes(size)}',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 18),
            if (isDir) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _downloadFolder(path, name);
                  },
                  icon: const Icon(Icons.folder_copy_rounded, size: 18),
                  label: const Text('Télécharger tout le dossier'),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (!isDir) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await widget.transfers.startDownload(
                      remotePath: path,
                      fileName: name,
                      knownSize: size,
                    );
                    if (mounted) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              TransfersScreen(manager: widget.transfers),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Télécharger sur mon téléphone'),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: path));
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Chemin copié !')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('Copier chemin'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      final res = await widget.client.callRpc({
                        'cmd': 'fs.delete',
                        'path': path,
                      });
                      if (res['ok'] == true && _currentPath.isNotEmpty) {
                        _openDir(_currentPath);
                      } else if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              (res['error'] ?? 'Erreur').toString(),
                            ),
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

  IconData _iconFor(Map<String, dynamic> e) {
    if (e['is_dir'] == true) return Icons.folder_rounded;
    final name = (e['name'] ?? '').toString().toLowerCase();
    if (name.endsWith('.png') ||
        name.endsWith('.jpg') ||
        name.endsWith('.jpeg') ||
        name.endsWith('.webp')) {
      return Icons.image_rounded;
    }
    if (name.endsWith('.mp4') ||
        name.endsWith('.mkv') ||
        name.endsWith('.mov')) {
      return Icons.movie_rounded;
    }
    if (name.endsWith('.mp3') ||
        name.endsWith('.wav') ||
        name.endsWith('.flac')) {
      return Icons.audiotrack_rounded;
    }
    if (name.endsWith('.pdf')) return Icons.picture_as_pdf_rounded;
    if (name.endsWith('.zip') ||
        name.endsWith('.rar') ||
        name.endsWith('.7z') ||
        name.endsWith('.tar.gz')) {
      return Icons.folder_zip_rounded;
    }
    return Icons.insert_drive_file_rounded;
  }

  String _formatBytes(int b) {
    if (b < 1024) return '$b o';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} Ko';
    if (b < 1024 * 1024 * 1024)
      return '${(b / (1024 * 1024)).toStringAsFixed(1)} Mo';
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} Go';
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filter.isEmpty
        ? _entries
        : _entries
              .where(
                (e) => (e['name'] ?? '').toString().toLowerCase().contains(
                  _filter.toLowerCase(),
                ),
              )
              .toList();

    return PopScope(
      canPop: _currentPath.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goUp();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _currentPath.isEmpty ? 'Explorateur PC' : _currentPath,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (_currentPath.isNotEmpty) ...[
              IconButton(
                tooltip: 'Envoyer un fichier dans ce dossier',
                icon: const Icon(Icons.upload_file_rounded),
                onPressed: _uploadToCurrentDir,
              ),
              IconButton(
                tooltip: 'Nouveau dossier',
                icon: const Icon(Icons.create_new_folder_rounded),
                onPressed: _createFolderDialog,
              ),
              IconButton(
                tooltip: 'Dossier parent',
                icon: const Icon(Icons.arrow_upward_rounded),
                onPressed: _goUp,
              ),
            ],
            IconButton(
              tooltip: 'Racines & Disques',
              icon: const Icon(Icons.storage_rounded),
              onPressed: _loadRoots,
            ),
          ],
        ),
        body: Column(
          children: [
            if (_currentPath.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Filtrer dans ce dossier...',
                    prefixIcon: Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _filter = v),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: RootMoteTokens.danger,
                    fontSize: 13,
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _currentPath.isEmpty
                  ? ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _roots.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (ctx, i) {
                        final r = _roots[i];
                        return Container(
                          decoration: BoxDecoration(
                            color: RootMoteTokens.surfaceOf(context),
                            borderRadius: BorderRadius.circular(
                              RootMoteTokens.radiusControl,
                            ),
                            border: Border.all(
                              color: RootMoteTokens.borderOf(context),
                            ),
                          ),
                          child: ListTile(
                            leading: Icon(
                              r['kind'] == 'drive'
                                  ? Icons.storage_rounded
                                  : Icons.folder_special_rounded,
                              color: RootMoteTokens.signalOf(context),
                            ),
                            title: Text(
                              (r['name'] ?? '').toString(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              (r['path'] ?? '').toString(),
                              style: RootMoteTokens.tabular.copyWith(
                                fontSize: 12,
                                color: RootMoteTokens.textSecondaryOf(context),
                              ),
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _openDir((r['path'] ?? '').toString()),
                          ),
                        );
                      },
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        color: RootMoteTokens.borderOf(context),
                      ),
                      itemBuilder: (ctx, i) {
                        final e = filtered[i];
                        final isDir = e['is_dir'] == true;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 6,
                          ),
                          leading: Icon(
                            _iconFor(e),
                            color: isDir
                                ? RootMoteTokens.signalOf(context)
                                : RootMoteTokens.textSecondaryOf(context),
                          ),
                          title: Text(
                            (e['name'] ?? '').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                          subtitle: isDir
                              ? null
                              : Text(
                                  _formatBytes(
                                    (e['size'] as num?)?.toInt() ?? 0,
                                  ),
                                  style: RootMoteTokens.tabular.copyWith(
                                    fontSize: 11,
                                    color: RootMoteTokens.textSecondaryOf(context),
                                  ),
                                ),
                          trailing: IconButton(
                            icon: const Icon(Icons.more_vert_rounded, size: 18),
                            onPressed: () => _showEntryDetails(e),
                          ),
                          onTap: () {
                            if (isDir) {
                              _openDir((e['path'] ?? '').toString());
                            } else {
                              _showEntryDetails(e);
                            }
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
