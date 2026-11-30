import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme/app_theme.dart';
import '../features/ads/ads_controller.dart';
import '../models/ad.dart';

/// The admin-managed ads, as a swipeable banner that rotates on its own.
///
/// Takes no space at all while loading, on error, or when there are no ads, so
/// a screen looks exactly as before until an admin publishes one. [compact] is a
/// shorter single-line strip for the chat screen, where vertical space matters.
class AdBanner extends ConsumerStatefulWidget {
  const AdBanner({super.key, this.compact = false, this.padding = EdgeInsets.zero});

  final bool compact;
  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<AdBanner> createState() => _AdBannerState();
}

class _AdBannerState extends ConsumerState<AdBanner> {
  static const _rotateEvery = Duration(seconds: 6);

  final _pageController = PageController();
  Timer? _timer;
  int _page = 0;
  int _count = 0;

  @override
  void dispose() {
    _timer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _syncTimer(int count) {
    if (count == _count && (_timer != null || count < 2)) return;
    _count = count;
    _timer?.cancel();
    _timer = null;
    if (count < 2) return;
    _timer = Timer.periodic(_rotateEvery, (_) {
      if (!mounted || !_pageController.hasClients) return;
      final next = (_page + 1) % _count;
      _pageController.animateToPage(next, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut);
    });
  }

  Future<void> _open(Ad ad) async {
    final uri = Uri.tryParse(ad.linkUrl ?? '');
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final ads = ref.watch(activeAdsProvider).valueOrNull ?? const <Ad>[];
    _syncTimer(ads.length);
    if (ads.isEmpty) return const SizedBox.shrink();
    if (_page >= ads.length) _page = 0;

    // Clamped so the fixed-height banner keeps its shape with large system
    // text; titles and bodies ellipsize rather than overflow.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Padding(
        padding: widget.padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: widget.compact ? 64 : 148,
              child: PageView.builder(
                controller: _pageController,
                itemCount: ads.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) => _AdCard(
                  ad: ads[i],
                  compact: widget.compact,
                  onTap: ads[i].linkUrl == null ? null : () => _open(ads[i]),
                ),
              ),
            ),
            if (ads.length > 1 && !widget.compact) ...[
              const SizedBox(height: 8),
              _Dots(count: ads.length, index: _page),
            ],
          ],
        ),
      ),
    );
  }
}

class _AdCard extends StatelessWidget {
  const _AdCard({required this.ad, required this.compact, this.onTap});

  final Ad ad;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = ad.imageUrl;
    final hasImage = imageUrl != null;
    const onImage = Colors.white;

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: compact ? MainAxisAlignment.center : MainAxisAlignment.end,
      children: [
        if (!compact) ...[
          const _SponsoredTag(),
          const Spacer(),
        ],
        Text(
          ad.title,
          maxLines: compact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: (compact ? theme.textTheme.titleSmall : theme.textTheme.titleMedium)
              ?.copyWith(color: onImage, fontWeight: FontWeight.w700),
        ),
        if ((ad.body ?? '').isNotEmpty) ...[
          const SizedBox(height: 2),
          Flexible(
            child: Text(
              ad.body!,
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: onImage.withValues(alpha: 0.88)),
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        label: 'Sponsored: ${ad.title}',
        button: onTap != null,
        child: Material(
          color: AppTheme.navy,
          borderRadius: BorderRadius.circular(compact ? AppTheme.radiusMd : AppTheme.radiusLg),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (imageUrl != null) ...[
                  Image.network(
                    imageUrl,
                    fit: BoxFit.cover,
                    // A broken image falls back to the plain navy card.
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                  // Keeps white text readable on any photo.
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x33000000), Color(0xCC000000)],
                      ),
                    ),
                  ),
                ],
                Padding(
                  padding: compact
                      ? const EdgeInsets.symmetric(horizontal: 14, vertical: 8)
                      : const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Row(
                    children: [
                      if (!hasImage) ...[
                        Container(
                          width: compact ? 36 : 48,
                          height: compact ? 36 : 48,
                          decoration: BoxDecoration(
                            color: AppTheme.orange,
                            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                          ),
                          child: Icon(Icons.medication_outlined, color: Colors.white, size: compact ? 20 : 26),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(child: text),
                      if (compact) ...[
                        const SizedBox(width: 8),
                        const _SponsoredTag(),
                      ],
                      if (onTap != null && !compact) ...[
                        const SizedBox(width: 8),
                        const Icon(Icons.chevron_right_rounded, color: onImage),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ads must be clearly marked as such - especially next to clinical advice.
class _SponsoredTag extends StatelessWidget {
  const _SponsoredTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Ad',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(count, (i) {
        final active = i == index;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: active ? 18 : 6,
          height: 6,
          decoration: BoxDecoration(
            color: active ? scheme.primary : scheme.outlineVariant,
            borderRadius: BorderRadius.circular(3),
          ),
        );
      }),
    );
  }
}
