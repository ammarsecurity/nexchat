import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/i18n/i18n.dart';
import '../../core/network/api_client.dart';
import '../../shared/video_poster.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import 'stories_controller.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/app_colors.dart';

/// components/StoriesStrip.vue (variant="hero", inside the blue conversations card).
class StoriesStrip extends ConsumerStatefulWidget {
  const StoriesStrip({super.key, this.plain = false});

  /// Instagram-style rings on a light page (dark labels, brand rings, bigger faces).
  /// Default false keeps the white-on-blue look for coloured cards.
  final bool plain;

  @override
  ConsumerState<StoriesStrip> createState() => _StoriesStripState();
}

class _StoriesStripState extends ConsumerState<StoriesStrip> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(storiesProvider.notifier).fetchFeed());
  }

  void _openCreate() => context.push('/stories/create');

  void _openMine(StoriesState st) {
    final uid = ref.read(authProvider).user?.id;
    final mine = st.feed.where((r) => r.isMine).firstOrNull;
    if (uid != null && (mine?.slideCount ?? 0) > 0) {
      context.push('/stories/view/$uid');
      return;
    }
    _openCreate();
  }

  void _openRing(StoryRing ring) {
    if (ring.isMine && ring.slideCount == 0) {
      _openCreate();
      return;
    }
    context.push('/stories/view/${ring.userId}');
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(storiesProvider);
    final auth = ref.watch(authProvider);
    final plain = widget.plain;
    return SizedBox(
      height: plain ? 92 : 70,
      child: st.loading
          ? _Skeleton(plain: plain)
          : ListView(
              scrollDirection: Axis.horizontal,
              padding: plain ? const EdgeInsets.symmetric(horizontal: 14, vertical: 2) : const EdgeInsets.fromLTRB(2, 2, 2, 2),
              children: [
                _Ring(
                  plain: plain,
                  mine: true,
                  unseen: st.feed.any((r) => r.isMine && r.hasUnseen),
                  label: t('stories.yourStory'),
                  onTap: () => _openMine(st),
                  onPlus: _openCreate,
                  child: _mineThumb(st, auth.user?.name, auth.avatar),
                ),
                for (final ring in othersStoryRings(st.feed))
                  _Ring(
                    plain: plain,
                    unseen: ring.hasUnseen,
                    official: ring.isOfficial,
                    label: ring.name,
                    onTap: () => _openRing(ring),
                    child: _ringThumb(ring),
                  ),
              ],
            ),
    );
  }

  Widget _face(String? url, String? name) =>
      UserAvatar(url: url, name: (name != null && name.isNotEmpty && name != '—') ? name : '?', size: _ringSize);

  Widget _mineThumb(StoriesState st, String? name, String? avatarUrl) {
    final avatar = _face(avatarUrl, name);
    final thumb = st.feed.where((r) => r.isMine).firstOrNull?.latestThumbUrl;
    if (thumb == null || thumb.isEmpty) return avatar;
    if (isVideoUrl(thumb)) return _fillCircle(VideoFramePoster(url: thumb, placeholder: avatar));
    return _coverThumb(Api.absoluteUrl(thumb)!, avatar);
  }

  Widget _ringThumb(StoryRing ring) {
    final avatar = _face(ring.avatar, ring.name);
    final thumb = ring.latestThumbUrl;
    if (thumb == null || thumb.isEmpty) return avatar;
    if (isVideoUrl(thumb)) return _fillCircle(VideoFramePoster(url: thumb, placeholder: avatar));
    return _coverThumb(Api.absoluteUrl(thumb)!, avatar);
  }

  /// Force the thumb to paint edge-to-edge inside the ring (avoids letterbox gaps).
  Widget _coverThumb(String url, Widget fallback) => _fillCircle(
        CachedNetworkImage(
          imageUrl: url,
          width: _ringSize,
          height: _ringSize,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          memCacheWidth: _thumbPx,
          memCacheHeight: _thumbPx,
          errorWidget: (_, _, _) => fallback,
          placeholder: (_, _) => fallback,
          imageBuilder: (_, provider) => DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(image: provider, fit: BoxFit.cover, alignment: Alignment.center),
            ),
          ),
        ),
      );

  Widget _fillCircle(Widget child) => SizedBox(
        width: _ringSize,
        height: _ringSize,
        child: ClipOval(child: child),
      );

  double get _ringSize => widget.plain ? _Ring.plainInnerSize : _Ring.innerSize;
  static const _thumbPx = 240;
}

class _Ring extends StatelessWidget {
  const _Ring({
    required this.label,
    required this.onTap,
    required this.child,
    this.unseen = false,
    this.mine = false,
    this.official = false,
    this.onPlus,
    this.plain = false,
  });
  static const innerSize = 42.0;
  static const plainInnerSize = 58.0;
  final bool plain;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onPlus;
  final Widget child;
  final bool unseen;
  final bool mine;
  final bool official;

  @override
  Widget build(BuildContext context) {
    final ringGradient = official
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFFD700), Color(0xFF2E86FB), Color(0xFF60A5FA)],
            stops: [0, 0.45, 1],
          )
        : unseen
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFFFFFF), Color(0xFFBFDBFE), Color(0xFF60A5FA)],
                stops: [0, 0.55, 1],
              )
            : null;
    final c = context.colors;
    final size = plain ? plainInnerSize : innerSize;
    // On light pages unseen rings use the brand gradient, like Instagram.
    final ring = plain && unseen && !official
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF60A5FA), Color(0xFF6C63FF), Color(0xFFFF6584)],
          )
        : ringGradient;
    final inner = Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: plain ? c.bgSecondary : const Color(0xFF0F172A),
        border: mine
            ? null
            : Border.all(color: plain ? c.bgPrimary : Colors.white.withValues(alpha: 0.92), width: plain ? 2.5 : 2),
      ),
      child: mine
          ? (plain ? child : CustomPaint(foregroundPainter: _DashedCircle(), child: child))
          : child,
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 10),
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: plain ? 68 : 54,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Stack(clipBehavior: Clip.none, children: [
              Container(
                padding: EdgeInsets.all(plain ? 2.5 : 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ring == null ? (plain ? c.border : Colors.white.withValues(alpha: 0.28)) : null,
                  gradient: ring,
                ),
                child: inner,
              ),
              if (mine)
                PositionedDirectional(
                  bottom: 0,
                  end: 0,
                  child: GestureDetector(
                    onTap: onPlus ?? onTap,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      width: plain ? 22 : 18,
                      height: plain ? 22 : 18,
                      decoration: BoxDecoration(
                        color: plain ? c.primary : Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: plain ? c.bgPrimary : Colors.white.withValues(alpha: 0.95), width: 2),
                        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1))],
                      ),
                      child: Icon(LucideIcons.plus, size: plain ? 12 : 10, color: plain ? Colors.white : const Color(0xFF2563EB)),
                    ),
                  ),
                ),
              if (official)
                PositionedDirectional(
                  bottom: -1,
                  end: -1,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: const Color(0xFF2E86FB),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: const Icon(Icons.verified, size: 10, color: Colors.white),
                  ),
                ),
            ]),
            SizedBox(height: plain ? 5 : 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: plain ? AppFontSize.caption : AppFontSize.micro,
                fontWeight: plain && unseen ? FontWeight.w700 : FontWeight.w600,
                color: plain ? (unseen ? c.textPrimary : c.textSecondary) : Colors.white.withValues(alpha: 0.95),
                height: 1.2,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _DashedCircle extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final rect = Offset.zero & size;
    const dashes = 14;
    const sweep = 6.283185307179586 / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect.deflate(1), i * sweep, sweep * 0.6, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Skeleton extends StatefulWidget {
  const _Skeleton({this.plain = false});
  final bool plain;

  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton> with SingleTickerProviderStateMixin {
  late final _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shade = widget.plain ? context.colors.bgSecondary : Colors.white.withValues(alpha: 0.24);
    final face = widget.plain ? 62.0 : 46.0;
    return FadeTransition(
      opacity: Tween(begin: 0.5, end: 1.0).animate(_ctrl),
      child: Row(children: [
        for (var i = 0; i < 5; i++)
          Padding(
            padding: EdgeInsetsDirectional.only(start: widget.plain ? 14 : 2, end: 10),
            child: SizedBox(
              width: face + 6,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(width: face, height: face, decoration: BoxDecoration(color: shade, shape: BoxShape.circle)),
                const SizedBox(height: 4),
                Container(width: 40, height: 8, decoration: BoxDecoration(color: shade, borderRadius: BorderRadius.circular(AppRadius.xs))),
              ]),
            ),
          ),
      ]),
    );
  }
}
