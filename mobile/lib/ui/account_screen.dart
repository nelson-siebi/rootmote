import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/cloud_service.dart';
import '../core/theme.dart';
import '../core/update_service.dart';

class AccountScreen extends StatefulWidget {
  final RootMoteClient client;
  final CloudService cloud;
  final ThemeController? themeCtrl;

  const AccountScreen({
    super.key,
    required this.client,
    required this.cloud,
    this.themeCtrl,
  });

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool _isRegister = false;
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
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
    _codeCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _openForgotDialog() async {
    final fEmail = TextEditingController(text: _emailCtrl.text.trim());
    final fCode = TextEditingController();
    final fPass = TextEditingController();
    int step = 1;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Mot de passe oublié'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: fEmail,
                decoration: const InputDecoration(labelText: 'Adresse email'),
              ),
              if (step == 2) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: fCode,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Code reçu (6 chiffres)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: fPass,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nouveau mot de passe',
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () async {
                if (step == 1) {
                  await widget.cloud.forgotPassword(fEmail.text);
                  setDlg(() => step = 2);
                } else {
                  final ok = await widget.cloud.resetPassword(
                    email: fEmail.text,
                    code: fCode.text,
                    newPassword: fPass.text,
                  );
                  if (ok && ctx.mounted) {
                    Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Mot de passe mis à jour !'),
                        ),
                      );
                    }
                  }
                }
              },
              child: Text(step == 1 ? 'Envoyer le code' : 'Valider'),
            ),
          ],
        ),
      ),
    );
    fEmail.dispose();
    fCode.dispose();
    fPass.dispose();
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
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await widget.cloud.setCloudUrl(_urlCtrl.text);
      await widget.cloud.fetchPublicConfigAndPlans();
    }
  }

  Future<void> _openUpgradeSheet() async {
    await widget.cloud.fetchPublicConfigAndPlans();
    if (!mounted) return;
    final promoCtrl = TextEditingController();
    final paidPlans = widget.cloud.plans.where((p) => p.priceXof > 0).toList();
    String selectedPlanId = paidPlans.isNotEmpty
        ? paidPlans.first.id
        : 'pro_monthly';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'RootMote Pro · Nelsius Pay',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'Zéro publicité et priorité de connexion sur le relais Internet.',
                style: TextStyle(
                  fontSize: 12,
                  color: RootMoteTokens.textSecondaryOf(context),
                ),
              ),
              const SizedBox(height: 14),
              if (paidPlans.isEmpty)
                const Text('Pro Mensuel : 2 000 FCFA / 30 jours')
              else
                ...paidPlans.map(
                  (p) => RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: p.id,
                    groupValue: selectedPlanId,
                    title: Text(
                      p.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${p.priceXof} FCFA · ${p.durationDays} jours',
                      style: RootMoteTokens.tabular.copyWith(
                        color: RootMoteTokens.signalOf(context),
                        fontSize: 12,
                      ),
                    ),
                    onChanged: (v) =>
                        setModal(() => selectedPlanId = v ?? selectedPlanId),
                  ),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: promoCtrl,
                decoration: const InputDecoration(
                  labelText: 'Code promo (optionnel)',
                  hintText: 'Ex: LAUNCH25',
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async {
                    final res = await widget.cloud.startNelsiusCheckout(
                      planId: selectedPlanId,
                      promoCode: promoCtrl.text,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (res != null && mounted) {
                      final url = (res['checkout_url'] ?? '').toString();
                      await Clipboard.setData(ClipboardData(text: url));
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Commande ${res['tx_ref']} (${res['amount_xof']} FCFA) créée — lien Nelsius Pay copié !',
                            ),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('Payer avec Nelsius Pay'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    promoCtrl.dispose();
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
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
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
            color: RootMoteTokens.textSecondaryOf(context),
          ),
        ),

        const SizedBox(height: 14),

        if (widget.themeCtrl != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Thème de l’application',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.brightness_auto_rounded, size: 16),
                        label: Text('Système'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.light_mode_rounded, size: 16),
                        label: Text('Clair'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_rounded, size: 16),
                        label: Text('Sombre'),
                      ),
                    ],
                    selected: {widget.themeCtrl!.mode},
                    onSelectionChanged: (s) =>
                        widget.themeCtrl!.setMode(s.first),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        if (!cloud.isLoggedIn && cloud.needsVerification) ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Vérification de votre email',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Code envoyé à ${cloud.pendingEmail ?? ""}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: RootMoteTokens.textSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _codeCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Code de vérification (6 chiffres)',
                    hintText: '123456',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: cloud.isBusy
                            ? null
                            : () =>
                                  widget.cloud.verifyEmailCode(_codeCtrl.text),
                        child: const Text('Valider le code'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: widget.cloud.resendVerificationCode,
                      child: const Text('Renvoyer'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ] else if (!cloud.isLoggedIn) ...[
          // Auth Card (Login / Register)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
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
                    onSelectionChanged: (s) =>
                        setState(() => _isRegister = s.first),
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
                    style: const TextStyle(
                      fontSize: 12,
                      color: RootMoteTokens.danger,
                    ),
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
                        : Text(
                            _isRegister ? 'Créer mon compte' : 'Se connecter',
                          ),
                  ),
                ),
                if (!_isRegister) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _openForgotDialog,
                      child: const Text('Mot de passe oublié ?'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ] else ...[
          // Logged-in Profile Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(
                color: RootMoteTokens.signalOf(context).withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: RootMoteTokens.signalDimOf(context),
                      child: Text(
                        (cloud.displayName ?? 'U')[0].toUpperCase(),
                        style: TextStyle(
                          color: RootMoteTokens.signalOf(context),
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
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            cloud.email ?? '',
                            style: TextStyle(
                              fontSize: 12,
                              color: RootMoteTokens.textSecondaryOf(context),
                            ),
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
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: RootMoteTokens.surfaceRaisedOf(context),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: RootMoteTokens.borderOf(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.cloud_done_rounded,
                            size: 16,
                            color: RootMoteTokens.signalOf(context),
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Lier votre PC par Internet',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Ouvrez RootMote sur votre PC et connectez-vous avec le même email et mot de passe (aucune commande requise). Votre PC apparaîtra ensuite dans l’onglet Appareils.',
                        style: TextStyle(
                          fontSize: 12,
                          color: RootMoteTokens.textSecondaryOf(context),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            final cmd =
                                'rootmote-server --cloud-url ${cloud.cloudUrl} --cloud-token ${cloud.token}';
                            Clipboard.setData(ClipboardData(text: cmd));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Commande CLI avancée copiée !',
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.terminal_rounded, size: 14),
                          label: const Text(
                            'Copier commande CLI (avancé)',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (!cloud.isPro)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _openUpgradeSheet,
                      icon: const Icon(
                        Icons.workspace_premium_rounded,
                        size: 18,
                      ),
                      label: const Text('Passer en Pro (Nelsius Pay)'),
                    ),
                  )
                else
                  Row(
                    children: [
                      Icon(
                        Icons.verified_rounded,
                        size: 16,
                        color: RootMoteTokens.signalOf(context),
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Abonnement Pro actif · Connexion Internet prioritaire',
                        style: TextStyle(
                          fontSize: 12,
                          color: RootMoteTokens.signalOf(context),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),

          if (cloud.adsEnabled) ...[
            const SizedBox(height: 14),
            InkWell(
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              onTap: _openUpgradeSheet,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: RootMoteTokens.surfaceRaisedOf(context),
                  borderRadius: BorderRadius.circular(
                    RootMoteTokens.radiusControl,
                  ),
                  border: Border.all(color: RootMoteTokens.borderOf(context)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.campaign_rounded,
                      size: 18,
                      color: RootMoteTokens.amber,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        cloud.adsBannerText,
                        style: TextStyle(
                          fontSize: 12,
                          color: RootMoteTokens.textSecondaryOf(context),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: RootMoteTokens.textMutedOf(context),
                    ),
                  ],
                ),
              ),
            ),
          ],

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
                color: RootMoteTokens.surfaceOf(context),
                borderRadius: BorderRadius.circular(
                  RootMoteTokens.radiusControl,
                ),
                border: Border.all(color: RootMoteTokens.borderOf(context)),
              ),
              child: Text(
                'Aucun PC lié. Ouvrez simplement l’app RootMote sur votre PC Windows ou Linux et connectez-vous avec le même compte.',
                style: TextStyle(
                  fontSize: 13,
                  color: RootMoteTokens.textSecondaryOf(context),
                  height: 1.4,
                ),
              ),
            )
          else
            ...cloud.devices.map(
              (dev) => Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: RootMoteTokens.surfaceOf(context),
                  borderRadius: BorderRadius.circular(
                    RootMoteTokens.radiusControl,
                  ),
                  border: Border.all(
                    color: dev.online
                        ? RootMoteTokens.signalOf(context).withValues(alpha: 0.5)
                        : RootMoteTokens.borderOf(context),
                  ),
                ),
                child: ListTile(
                  leading: Icon(
                    Icons.computer_rounded,
                    color: dev.online
                        ? RootMoteTokens.signalOf(context)
                        : RootMoteTokens.textMutedOf(context),
                  ),
                  title: Text(
                    dev.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${dev.os} · ${dev.online ? "En ligne" : "Hors ligne"}',
                    style: TextStyle(
                      fontSize: 12,
                      color: dev.online
                          ? RootMoteTokens.signalOf(context)
                          : RootMoteTokens.textSecondaryOf(context),
                    ),
                  ),
                  trailing: Wrap(
                    spacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Code d’accès 4 chiffres',
                        icon: const Icon(Icons.vpn_key_rounded, size: 20),
                        onPressed: () => _openDeviceAccessDialog(dev),
                      ),
                      if (dev.online)
                        FilledButton(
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
                      else
                        IconButton(
                          tooltip: 'Supprimer',
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                          ),
                          onPressed: () => cloud.deleteDevice(dev.id),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        const SizedBox(height: 20),
        ListenableBuilder(
          listenable: UpdateService.instance,
          builder: (context, _) {
            final upd = UpdateService.instance;
            return Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: RootMoteTokens.surfaceOf(context),
                borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
                border: Border.all(color: RootMoteTokens.borderOf(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.system_update_rounded,
                        size: 20,
                        color: RootMoteTokens.signalOf(context),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Mises à jour de RootMote',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              upd.updateAvailable
                                  ? 'Nouvelle version ${upd.remoteVersion} disponible'
                                  : 'Version actuelle : v${upd.localVersion} (build ${upd.localBuild})',
                              style: TextStyle(
                                fontSize: 12,
                                color: RootMoteTokens.textSecondaryOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: upd.checking
                            ? null
                            : () => upd.checkForUpdates(
                                cloudUrl: cloud.cloudUrl,
                                manual: true,
                              ),
                        child: Text(upd.checking ? '...' : 'Vérifier'),
                      ),
                    ],
                  ),
                  if (upd.downloading) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: upd.progress > 0 ? upd.progress : null,
                    ),
                  ] else if (upd.updateAvailable) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: upd.downloadAndInstall,
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const Text('Mettre à jour maintenant'),
                      ),
                    ),
                  ],
                  if (upd.error != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      upd.error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: RootMoteTokens.danger,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: upd.openDownloadInBrowser,
                        icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                        label: const Text('Ouvrir dans le navigateur'),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  Icons.battery_saver_rounded,
                  color: RootMoteTokens.signalOf(context),
                ),
                title: const Text(
                  'Exécution en arrière-plan',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  'Désactiver l’optimisation batterie pour que le partage et la connexion restent actifs écran éteint.',
                  style: TextStyle(
                    fontSize: 12,
                    color: RootMoteTokens.textSecondaryOf(context),
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  await widget.client.requestNotificationPermission();
                  await widget.client.requestIgnoreBatteryOptimizations();
                },
              ),
              Divider(height: 1, color: RootMoteTokens.borderOf(context)),
              ListTile(
                leading: Icon(
                  Icons.gavel_rounded,
                  color: RootMoteTokens.textSecondaryOf(context),
                ),
                title: const Text(
                  'Mentions légales & Confidentialité',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  'Conditions d’utilisation, données locales et permissions',
                  style: TextStyle(
                    fontSize: 12,
                    color: RootMoteTokens.textSecondaryOf(context),
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _openLegalSheet,
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openLegalSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Mentions légales & Confidentialité',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Text(
                '• Connexions locales (Wi-Fi / USB / Bluetooth) : vos flux écran, caméra, clavier, souris et fichiers transitent directement entre votre téléphone et votre PC sans passer par un serveur externe.\n\n'
                '• Connexion à distance (Cloud Relay) : uniquement activée avec votre compte ou votre code d’accès. Les paquets sont relayés en mémoire et ne sont pas stockés.\n\n'
                '• Permissions Android : caméra, capture d’écran (MediaProjection), notifications et arrière-plan ne sont utilisées que lorsque vous activez les fonctions correspondantes.\n\n'
                '• Utilisation responsable : vous devez disposer de l’autorisation explicite du propriétaire de tout PC ou téléphone contrôlé avec RootMote.\n\n'
                '• Licence : projet distribué sous licence MIT.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: RootMoteTokens.textSecondaryOf(ctx),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Fermer'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openDeviceAccessDialog(CloudDevice dev) async {
    final pinCtrl = TextEditingController(text: '0000');
    bool requirePin = true;
    bool allowGuest = true;
    final shareCode = dev.id
        .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
        .toUpperCase();
    final shortId =
        shareCode.length > 8 ? shareCode.substring(0, 8) : shareCode;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Accès Internet · ${dev.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ID de partage : $shortId',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Autoriser d’autres utilisateurs'),
                value: allowGuest,
                onChanged: (v) => setDlg(() => allowGuest = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Exiger un code à 4 chiffres'),
                subtitle: const Text('Désactivé = connexion sans code'),
                value: requirePin,
                onChanged: (v) => setDlg(() => requirePin = v),
              ),
              if (requirePin) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: pinCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  decoration: const InputDecoration(
                    labelText: 'Code à 4 chiffres (défaut 0000)',
                    hintText: '0000',
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      final raw = pinCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
      final pin = raw.length == 4 ? raw : '0000';
      final ok = await widget.cloud.updateDeviceAccess(
        deviceId: dev.id,
        accessPin: pin,
        requirePin: requirePin,
        allowGuest: allowGuest,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ok
                  ? (requirePin
                      ? 'Code d’accès mis à jour ($pin).'
                      : 'Accès sans code activé.')
                  : 'PC hors ligne : modifiez aussi le code dans les paramètres du PC.',
            ),
          ),
        );
      }
    }
    pinCtrl.dispose();
  }
}
