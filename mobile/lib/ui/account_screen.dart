import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/client.dart';
import '../core/cloud_service.dart';
import '../core/theme.dart';

class AccountScreen extends StatefulWidget {
  final RootMoteClient client;
  final CloudService cloud;

  const AccountScreen({
    super.key,
    required this.client,
    required this.cloud,
  });

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool _isRegister = false;
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  late final TextEditingController _urlCtrl;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.cloud.cloudUrl);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitAuth() async {
    await widget.cloud.setCloudUrl(_urlCtrl.text);
    final ok = _isRegister
        ? await widget.cloud.register(
            email: _emailCtrl.text,
            password: _passCtrl.text,
            displayName: _nameCtrl.text.trim().isEmpty
                ? widget.client.playerName
                : _nameCtrl.text,
          )
        : await widget.cloud.login(
            email: _emailCtrl.text,
            password: _passCtrl.text,
          );
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Bienvenue ${widget.cloud.displayName} !')),
      );
    }
  }

  Future<void> _openServerUrlDialog() async {
    _urlCtrl.text = widget.cloud.cloudUrl;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Adresse du serveur Cloud'),
        content: TextField(
          controller: _urlCtrl,
          decoration: const InputDecoration(
            labelText: 'URL de votre VPS RootMote',
            hintText: 'https://relay.mondomaine.com',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (saved == true) {
      await widget.cloud.setCloudUrl(_urlCtrl.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cloud = widget.cloud;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Compte & Internet',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4),
              ),
            ),
            IconButton(
              tooltip: 'Serveur Cloud (VPS)',
              icon: const Icon(Icons.dns_rounded),
              onPressed: _openServerUrlDialog,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Serveur relais : ${cloud.cloudUrl}',
          style: RootMoteTokens.tabular.copyWith(
            fontSize: 12,
            color: RootMoteTokens.textSecondary,
          ),
        ),

        const SizedBox(height: 18),

        if (!cloud.isLoggedIn) ...[
          // Auth Card (Login / Register)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.surface,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Connexion')),
                      ButtonSegment(value: true, label: Text('Inscription')),
                    ],
                    selected: {_isRegister},
                    onSelectionChanged: (s) => setState(() => _isRegister = s.first),
                  ),
                ),
                const SizedBox(height: 16),
                if (_isRegister) ...[
                  TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nom d’affichage',
                      hintText: 'Ex: Nelson',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Adresse email',
                    hintText: 'vous@exemple.com',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Mot de passe (6+ caractères)',
                  ),
                ),
                if (cloud.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    cloud.error!,
                    style: const TextStyle(fontSize: 12, color: RootMoteTokens.danger),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: cloud.isBusy ? null : _submitAuth,
                    child: cloud.isBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(_isRegister ? 'Créer mon compte' : 'Se connecter'),
                  ),
                ),
              ],
            ),
          ),
        ] else ...[
          // Logged-in Profile Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.surface,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.signal.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: RootMoteTokens.signalDim,
                      child: Text(
                        (cloud.displayName ?? 'U')[0].toUpperCase(),
                        style: const TextStyle(
                          color: RootMoteTokens.signal,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cloud.displayName ?? 'Utilisateur',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            cloud.email ?? '',
                            style: const TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: cloud.logout,
                      child: const Text('Déconnexion'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 42),
                    side: const BorderSide(color: RootMoteTokens.border),
                  ),
                  onPressed: () {
                    final cmd =
                        'rootmote-server --cloud-url ${cloud.cloudUrl} --cloud-token ${cloud.token}';
                    Clipboard.setData(ClipboardData(text: cmd));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Commande de liaison PC copiée dans le presse-papiers !'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text('Copier la commande de liaison PC'),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Cloud Registered PCs (Internet Remote Access)
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Mes PC distants (Internet)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                onPressed: cloud.fetchDevices,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Actualiser'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (cloud.devices.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: RootMoteTokens.surface,
                borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
                border: Border.all(color: RootMoteTokens.border),
              ),
              child: const Text(
                'Aucun PC lié. Copiez la commande ci-dessus et lancez-la sur votre PC Windows, Ubuntu ou Kali pour le contrôler depuis Internet.',
                style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary, height: 1.4),
              ),
            )
          else
            ...cloud.devices.map(
              (dev) => Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: RootMoteTokens.surface,
                  borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
                  border: Border.all(
                    color: dev.online
                        ? RootMoteTokens.signal.withValues(alpha: 0.5)
                        : RootMoteTokens.border,
                  ),
                ),
                child: ListTile(
                  leading: Icon(
                    Icons.computer_rounded,
                    color: dev.online ? RootMoteTokens.signal : RootMoteTokens.textMuted,
                  ),
                  title: Text(dev.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    '${dev.os} · ${dev.online ? "En ligne" : "Hors ligne"}',
                    style: TextStyle(
                      fontSize: 12,
                      color: dev.online ? RootMoteTokens.signal : RootMoteTokens.textSecondary,
                    ),
                  ),
                  trailing: dev.online
                      ? FilledButton(
                          onPressed: widget.client.isConnecting
                              ? null
                              : () => widget.client.connectInternet(
                                    cloudUrl: cloud.cloudUrl,
                                    jwtToken: cloud.token!,
                                    deviceId: dev.id,
                                    serverName: dev.name,
                                  ),
                          child: const Text('Connecter'),
                        )
                      : IconButton(
                          tooltip: 'Supprimer',
                          icon: const Icon(Icons.delete_outline_rounded, size: 20),
                          onPressed: () => cloud.deleteDevice(dev.id),
                        ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
