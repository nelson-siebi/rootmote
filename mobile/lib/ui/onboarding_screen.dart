import 'package:flutter/material.dart';

import '../core/theme.dart';

class OnboardingScreen extends StatefulWidget {
  final VoidCallback onComplete;
  const OnboardingScreen({super.key, required this.onComplete});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _ctrl = PageController();
  int _page = 0;

  static const _slides = [
    _SlideData(
      icon: Icons.hub_rounded,
      title: 'Connectez votre PC en 1 clic',
      body: 'Détection automatique sur Wi-Fi, câble USB (< 1 ms), Bluetooth sans Wi-Fi ou accès à distance via Internet.',
      accent: RootMoteTokens.signal,
    ),
    _SlideData(
      icon: Icons.sports_esports_rounded,
      title: 'Souris, Clavier & 4 Manettes',
      body: 'Touchpad 0 ms, frappe directe avec votre clavier téléphone, raccourcis personnalisés et manettes Xbox, DualSense ou Volant jusqu’à 4 joueurs.',
      accent: Color(0xFF38BDF8),
    ),
    _SlideData(
      icon: Icons.devices_other_rounded,
      title: 'Écran, Fichiers & Caméra Live',
      body: 'Pilotez l’écran du PC au doigt, transférez vos fichiers avec reprise après coupure et transformez votre téléphone en webcam sans fil.',
      accent: RootMoteTokens.amber,
    ),
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _next() {
    if (_page < _slides.length - 1) {
      _ctrl.nextPage(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      widget.onComplete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _page == _slides.length - 1;

    return Scaffold(
      backgroundColor: RootMoteTokens.bgOf(context),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: Column(
            children: [
              // Top bar: Brand + Skip
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: RootMoteTokens.signalOf(context),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'RootMote',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: RootMoteTokens.textPrimaryOf(context),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: widget.onComplete,
                    child: Text(
                      'Passer',
                      style: TextStyle(
                        color: RootMoteTokens.textSecondaryOf(context),
                      ),
                    ),
                  ),
                ],
              ),

              // Pages
              Expanded(
                child: PageView.builder(
                  controller: _ctrl,
                  itemCount: _slides.length,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (ctx, i) {
                    final s = _slides[i];
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                s.accent.withValues(alpha: 0.22),
                                RootMoteTokens.surfaceOf(context),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: s.accent.withValues(alpha: 0.5),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: s.accent.withValues(alpha: 0.18),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Icon(s.icon, size: 38, color: s.accent),
                        ),
                        const SizedBox(height: 28),
                        Text(
                          s.title,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                            height: 1.15,
                            color: RootMoteTokens.textPrimaryOf(context),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          s.body,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: RootMoteTokens.textSecondaryOf(context),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),

              // Progress dots + Primary CTA
              Row(
                children: [
                  Row(
                    children: List.generate(
                      _slides.length,
                      (i) => AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.only(right: 8),
                        width: _page == i ? 24 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(99),
                          color: _page == i
                              ? RootMoteTokens.signalOf(context)
                              : RootMoteTokens.borderOf(context),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _next,
                    child: Text(isLast ? 'Commencer' : 'Suivant'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SlideData {
  final IconData icon;
  final String title;
  final String body;
  final Color accent;
  const _SlideData({
    required this.icon,
    required this.title,
    required this.body,
    required this.accent,
  });
}
