import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/theme.dart';

class SystemScreen extends StatefulWidget {
  final RootMoteClient client;
  const SystemScreen({super.key, required this.client});

  @override
  State<SystemScreen> createState() => _SystemScreenState();
}

class _SystemScreenState extends State<SystemScreen> {
  Map<String, dynamic>? _info;
  String? _error;
  bool _loading = true;
  String _clipboardPreview = '';
  List<Map<String, dynamic>> _processes = [];
  String _procFilter = '';
  bool _loadingProcs = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted && widget.client.isConnected) _refresh(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final res = await widget.client.callRpc({'cmd': 'sys.info'});
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (res['ok'] == true) {
        _info = res['data'] as Map<String, dynamic>;
        _error = null;
      } else {
        _error = (res['error'] ?? 'Erreur système').toString();
      }
    });
    if (!silent) _loadProcesses();
  }

  Future<void> _loadProcesses() async {
    if (_loadingProcs) return;
    setState(() => _loadingProcs = true);
    final res = await widget.client.callRpc({'cmd': 'system.processes'});
    if (!mounted) return;
    setState(() {
      _loadingProcs = false;
      if (res['ok'] == true) {
        final raw =
            ((res['data'] as Map<String, dynamic>)['processes'] as List<dynamic>?) ??
                [];
        _processes = raw.cast<Map<String, dynamic>>();
      }
    });
  }

  Future<void> _killProcess(int pid, String name) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Arrêter $name ?'),
        content: Text('Terminer le processus (PID $pid) sur le PC ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: RootMoteTokens.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Arrêter'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final res = await widget.client.callRpc({
      'cmd': 'system.kill_process',
      'pid': pid,
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res['ok'] == true
              ? 'Processus $name arrêté.'
              : (res['error'] ?? 'Erreur').toString(),
        ),
      ),
    );
    if (res['ok'] == true) _loadProcesses();
  }

  Future<void> _pullClipboard() async {
    final res = await widget.client.callRpc({'cmd': 'clipboard.get'});
    if (!mounted) return;
    if (res['ok'] == true) {
      final txt = ((res['data'] as Map<String, dynamic>)['text'] ?? '')
          .toString();
      await Clipboard.setData(ClipboardData(text: txt));
      setState(() => _clipboardPreview = txt);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Presse-papiers du PC copié sur votre téléphone !'),
          ),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((res['error'] ?? 'Erreur').toString())),
      );
    }
  }

  Future<void> _pushClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final txt = data?.text ?? '';
    if (txt.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Votre presse-papiers téléphone est vide.'),
          ),
        );
      }
      return;
    }
    final res = await widget.client.callRpc({
      'cmd': 'clipboard.set',
      'text': txt,
    });
    if (!mounted) return;
    if (res['ok'] == true) {
      setState(() => _clipboardPreview = txt);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Texte envoyé dans le presse-papiers du PC !'),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((res['error'] ?? 'Erreur').toString())),
      );
    }
  }

  Future<void> _confirmPower(String action, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$label le PC ?'),
        content: Text(
          'Voulez-vous vraiment exécuter « $label » sur ${widget.client.serverName} ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final res = await widget.client.callRpc({
      'cmd': 'sys.power',
      'action': action,
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['ok'] == true
                ? 'Commande « $label » envoyée.'
                : (res['error'] ?? 'Échec').toString(),
          ),
        ),
      );
    }
  }

  String _formatUptime(int secs) {
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    return '${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final cpu = (info?['cpu_usage'] as num?)?.toDouble() ?? 0.0;
    final ramUsed = (info?['ram_used_mb'] as num?)?.toDouble() ?? 0.0;
    final ramTotal = (info?['ram_total_mb'] as num?)?.toDouble() ?? 1.0;
    final ramPct = (ramUsed / (ramTotal > 0 ? ramTotal : 1.0)).clamp(0.0, 1.0);
    final disks = (info?['disks'] as List<dynamic>?) ?? [];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Système & Presse-papiers'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refresh,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            Container(
              padding: const EdgeInsets.all(14),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: RootMoteTokens.dangerDim,
                borderRadius: BorderRadius.circular(
                  RootMoteTokens.radiusControl,
                ),
                border: Border.all(
                  color: RootMoteTokens.danger.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 13, color: Color(0xFFFCA5A5)),
              ),
            ),

          // Live PC Hardware Telemetry
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: _loading && info == null
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: CircularProgressIndicator(),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (info?['hostname'] ?? 'PC').toString(),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            'Uptime ${_formatUptime((info?['uptime_secs'] as num?)?.toInt() ?? 0)}',
                            style: RootMoteTokens.tabular.copyWith(
                              fontSize: 12,
                              color: RootMoteTokens.textSecondaryOf(context),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (info?['os'] ?? '').toString(),
                        style: TextStyle(
                          fontSize: 12,
                          color: RootMoteTokens.textSecondaryOf(context),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _MeterRow(
                        label:
                            'Processeur (${info?['cpu_cores'] ?? '-'} cœurs)',
                        valueLabel: '${cpu.toStringAsFixed(1)} %',
                        progress: (cpu / 100.0).clamp(0.0, 1.0),
                      ),
                      const SizedBox(height: 12),
                      _MeterRow(
                        label: 'Mémoire RAM',
                        valueLabel:
                            '${(ramUsed / 1024).toStringAsFixed(1)} / ${(ramTotal / 1024).toStringAsFixed(1)} Go',
                        progress: ramPct,
                      ),
                      if (disks.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Divider(color: RootMoteTokens.borderOf(context)),
                        const SizedBox(height: 10),
                        Text(
                          'Disques du PC',
                          style: TextStyle(
                            fontSize: 12,
                            color: RootMoteTokens.textSecondaryOf(context),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...disks.map((d) {
                          final m = d as Map<String, dynamic>;
                          final tot =
                              (m['total_gb'] as num?)?.toDouble() ?? 1.0;
                          final free =
                              (m['free_gb'] as num?)?.toDouble() ?? 0.0;
                          final used = (tot - free).clamp(0.0, tot);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _MeterRow(
                              label: (m['mount'] ?? '').toString(),
                              valueLabel:
                                  '${free.toStringAsFixed(1)} Go libres / ${tot.toStringAsFixed(0)} Go',
                              progress: tot > 0
                                  ? (used / tot).clamp(0.0, 1.0)
                                  : 0.0,
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
          ),

          const SizedBox(height: 16),

          // Shared Clipboard PC <-> Mobile
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Presse-papiers partagé',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _pullClipboard,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('PC → Mobile'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _pushClipboard,
                        icon: const Icon(Icons.upload_rounded, size: 18),
                        label: const Text('Mobile → PC'),
                      ),
                    ),
                  ],
                ),
                if (_clipboardPreview.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: RootMoteTokens.bgOf(context),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: RootMoteTokens.borderOf(context),
                      ),
                    ),
                    child: Text(
                      _clipboardPreview,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: RootMoteTokens.textSecondaryOf(context),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Power Controls
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Contrôle d’alimentation PC',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.lock_rounded, size: 16),
                      label: const Text('Verrouiller'),
                      onPressed: () => _confirmPower('lock', 'Verrouiller'),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.bedtime_rounded, size: 16),
                      label: const Text('Mettre en veille'),
                      onPressed: () =>
                          _confirmPower('sleep', 'Mettre en veille'),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('Redémarrer'),
                      onPressed: () => _confirmPower('restart', 'Redémarrer'),
                    ),
                    ActionChip(
                      avatar: const Icon(
                        Icons.power_settings_new_rounded,
                        size: 16,
                        color: RootMoteTokens.danger,
                      ),
                      label: const Text('Éteindre'),
                      onPressed: () => _confirmPower('shutdown', 'Éteindre'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Processus en cours',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Actualiser processus',
                      icon: _loadingProcs
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 20),
                      onPressed: _loadProcesses,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  onChanged: (v) => setState(() => _procFilter = v.trim().toLowerCase()),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Filtrer (ex: chrome, node, code...)',
                    prefixIcon: Icon(Icons.search_rounded, size: 18),
                  ),
                ),
                const SizedBox(height: 10),
                ..._processes
                    .where(
                      (p) =>
                          _procFilter.isEmpty ||
                          (p['name'] ?? '')
                              .toString()
                              .toLowerCase()
                              .contains(_procFilter),
                    )
                    .take(20)
                    .map(
                      (p) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    (p['name'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    'PID ${p['pid']} · ${p['mem_mb']} Mo · CPU ${p['cpu']}%',
                                    style: RootMoteTokens.tabular.copyWith(
                                      fontSize: 11,
                                      color: RootMoteTokens.textSecondaryOf(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Arrêter',
                              icon: const Icon(
                                Icons.stop_circle_outlined,
                                color: RootMoteTokens.danger,
                                size: 20,
                              ),
                              onPressed: () => _killProcess(
                                (p['pid'] as num).toInt(),
                                (p['name'] ?? '').toString(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MeterRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final double progress;

  const _MeterRow({
    required this.label,
    required this.valueLabel,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
            Text(
              valueLabel,
              style: RootMoteTokens.tabular.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: RootMoteTokens.signalOf(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: RootMoteTokens.bgOf(context),
          ),
        ),
      ],
    );
  }
}
