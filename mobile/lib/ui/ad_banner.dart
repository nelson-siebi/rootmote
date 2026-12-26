import 'package:flutter/material.dart';

import '../core/cloud_service.dart';
import '../core/theme.dart';

class AdBannerCard extends StatefulWidget {
  final CloudService cloud;
  final VoidCallback onUpgradeTap;

  const AdBannerCard({
    super.key,
    required this.cloud,
    required this.onUpgradeTap,
  });

  @override
  State<AdBannerCard> createState() => _AdBannerCardState();
}

class _AdBannerCardState extends State<AdBannerCard> {
  String? _trackedAdId;

  @override
  Widget build(BuildContext context) {
    if (!widget.cloud.adsEnabled || widget.cloud.isPro) {
      return const SizedBox.shrink();
    }

    final ad = widget.cloud.activeAd;
    final title = ad?.title ?? 'Passez à RootMote Pro';
    final subtitle = ad?.subtitle ?? widget.cloud.adsBannerText;
    final cta = ad?.ctaLabel ?? 'Passer Pro';

    if (ad != null && _trackedAdId != ad.id) {
      _trackedAdId = ad.id;
      widget.cloud.trackAdEvent(ad.id, 'impression');
    }

    final signal = RootMoteTokens.signalOf(context);
    final border = RootMoteTokens.borderOf(context);
    final surface = RootMoteTokens.surfaceOf(context);

    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
          border: Border.all(color: signal.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: signal.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: border),
              ),
              child: Text(
                'PUB',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: signal,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: RootMoteTokens.textSecondaryOf(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: signal.withValues(alpha: 0.15),
                foregroundColor: signal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                if (ad != null) {
                  widget.cloud.trackAdEvent(ad.id, 'click');
                }
                widget.onUpgradeTap();
              },
              child: Text(
                cta,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
