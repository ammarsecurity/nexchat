import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lottie/lottie.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/i18n/i18n.dart';
import '../../core/network/hubs.dart';
import '../../core/network/network_status.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/layout.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../notifications/notifications_controller.dart';
import 'home_tab_accent.dart';
import 'instant_theme.dart';
import 'matching_controller.dart';
import '../../core/theme/tokens.dart';

/// Instant random match only — no NX codes / saved codes.
class InstantChatScreen extends ConsumerStatefulWidget {
  const InstantChatScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<InstantChatScreen> createState() => _InstantChatScreenState();
}

class _InstantChatScreenState extends ConsumerState<InstantChatScreen> {
  bool _loading = false;
  final List<void Function()> _offs = [];

  MatchingController get _matching => ref.read(matchingProvider.notifier);

  @override
  void initState() {
    super.initState();
    [Permission.camera, Permission.microphone].request().catchError((_) => <Permission, PermissionStatus>{});
    _bindHub();
    if (!widget.embedded) {
      Future.microtask(() {
        if (mounted) ref.read(homeTabAccentProvider.notifier).set(HomeTabAccent.instant);
      });
    }
  }

  Future<void> _bindHub() async {
    Hubs.matching.start().catchError((_) {});
    final h = Hubs.matching;
    _offs.addAll([
      h.on('MatchFound', (_) {
        if (mounted) setState(() => _loading = false);
      }),
      h.on('SearchCancelled', (_) => _matching.setIdle()),
    ]);
  }

  @override
  void dispose() {
    for (final off in _offs) {
      off();
    }
    super.dispose();
  }

  Future<void> _startRandom() async {
    if (!ref.read(networkProvider)) {
      if (mounted) showToast(context, t('noConnection.actionFailed'), error: true);
      return;
    }
    setState(() => _loading = true);
    _matching.setSearching();
    try {
      await Hubs.matching.ensureConnected();
      await Hubs.matching.invoke('StartSearching', [_matching.current.genderFilter]);
      if (mounted && _matching.current.status != MatchStatus.matched) context.push('/matching');
    } catch (_) {
      _matching.setIdle();
      if (mounted) showToast(context, t('home.connectionError'), error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(localeProvider);
    final auth = ref.watch(authProvider);
    final user = auth.user;
    final gender = ref.watch(matchingProvider.select((s) => s.genderFilter));
    final unread = ref.watch(unreadNotificationsProvider);
    final bottomPad = tabScrollPadding(context, extra: 20);

    final filters = [
      ('all', t('home.filterAll'), LucideIcons.globe),
      ('male', t('home.filterMale'), LucideIcons.circleUser),
      ('female', t('home.filterFemale'), LucideIcons.usersRound),
    ];

    final body = Stack(
      children: [
        DecoratedBox(
          decoration: const BoxDecoration(gradient: InstantTheme.pageGradient),
          child: SafeArea(
            top: !widget.embedded,
            bottom: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                if (!widget.embedded)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 16, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              t('home.hubInstant'),
                              style: const TextStyle(
                                fontSize: AppFontSize.displayLg,
                                fontWeight: FontWeight.w800,
                                color: InstantTheme.ink,
                                letterSpacing: -0.4,
                                height: 1.15,
                              ),
                            ),
                          ),
                          Material(
                            color: InstantTheme.violetSoft,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                context.push('/notifications');
                              },
                              child: SizedBox(
                                width: 42,
                                height: 42,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    const Icon(LucideIcons.bell, size: 20, color: InstantTheme.violet),
                                    if (unread > 0)
                                      PositionedDirectional(
                                        top: 10,
                                        end: 11,
                                        child: Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: InstantTheme.violet,
                                            shape: BoxShape.circle,
                                            border: Border.all(color: InstantTheme.mist, width: 1.5),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Hero in the middle, controls in the thumb zone at the bottom.
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(AppSpacing.xl, widget.embedded ? AppSpacing.sm : AppSpacing.lg, AppSpacing.xl, bottomPad),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (user != null)
                          Text(
                            '${t('home.greeting')}${I18n.current == 'ar' ? '،' : ','} ${user.name.trim().split(RegExp(r'\s+')).first} 👋',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: AppFontSize.bodyLg,
                              fontWeight: FontWeight.w600,
                              color: InstantTheme.ink.withValues(alpha: 0.6),
                            ),
                          ),
                        const Spacer(),
                        const Center(child: _PulseOrb()),
                        const SizedBox(height: AppSpacing.xxl),
                        Text(
                          t('home.instantTitle'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: AppFontSize.headlineLg,
                            fontWeight: FontWeight.w800,
                            color: InstantTheme.ink,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          child: Text(
                            t('home.instantSubtitle'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: AppFontSize.bodyLg,
                              height: 1.5,
                              fontWeight: FontWeight.w500,
                              color: InstantTheme.ink.withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                        const Spacer(),
                        _GenderSegment(
                          value: gender,
                          options: filters,
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            _matching.setGenderFilter(v);
                          },
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        _StartButton(loading: _loading, label: t('home.startNow'), onTap: _startRandom),
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(LucideIcons.shieldCheck, size: AppIconSize.xs, color: InstantTheme.violet.withValues(alpha: 0.75)),
                            const SizedBox(width: AppSpacing.xs + 2),
                            Text(
                              t('matching.secureSearch'),
                              style: TextStyle(
                                fontSize: AppFontSize.label,
                                fontWeight: FontWeight.w600,
                                color: InstantTheme.ink.withValues(alpha: 0.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        LoaderOverlay(show: _loading, text: t('home.connecting')),
      ],
    );

    if (widget.embedded) return body;
    return Scaffold(backgroundColor: InstantTheme.mist, body: body);
  }
}

/// Trims Cairo's extra top/bottom space so labels sit centred next to icons.
const _tightText = TextHeightBehavior(applyHeightToFirstAscent: false, applyHeightToLastDescent: false);

/// The bot orb with radar rings pulsing out of it.
class _PulseOrb extends StatefulWidget {
  const _PulseOrb();

  @override
  State<_PulseOrb> createState() => _PulseOrbState();
}

class _PulseOrbState extends State<_PulseOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const box = 240.0;
    const orb = 132.0;
    return SizedBox(
      width: box,
      height: box,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _ctrl,
            builder: (_, _) => CustomPaint(
              size: const Size.square(box),
              painter: _RingsPainter(progress: _ctrl.value, minRadius: orb / 2, maxRadius: box / 2),
            ),
          ),
          // Soft halo behind the orb.
          Container(
            width: orb + 36,
            height: orb + 36,
            decoration: BoxDecoration(shape: BoxShape.circle, color: InstantTheme.violet.withValues(alpha: 0.10)),
          ),
          Container(
            width: orb,
            height: orb,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: InstantTheme.ctaGradient,
              border: Border.all(color: Colors.white, width: 4),
              boxShadow: InstantTheme.ctaShadow,
            ),
            clipBehavior: Clip.antiAlias,
            alignment: Alignment.center,
            child: Lottie.asset('assets/lottie/chat.json', width: 96, height: 96, frameRate: FrameRate.max),
          ),
        ],
      ),
    );
  }
}

class _RingsPainter extends CustomPainter {
  const _RingsPainter({required this.progress, required this.minRadius, required this.maxRadius});
  final double progress;
  final double minRadius;
  final double maxRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const rings = 3;
    for (var i = 0; i < rings; i++) {
      final t = (progress + i / rings) % 1.0;
      final radius = minRadius + (maxRadius - minRadius) * Curves.easeOut.transform(t);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = InstantTheme.violet.withValues(alpha: 0.35 * (1 - t));
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) => old.progress != progress;
}

/// Who to meet: one pill track with a sliding white thumb.
class _GenderSegment extends StatelessWidget {
  const _GenderSegment({required this.value, required this.options, required this.onChanged});
  final String value;
  final List<(String, String, IconData)> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = options.indexWhere((o) => o.$1 == value).clamp(0, options.length - 1);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Container(
      height: 52,
      padding: const EdgeInsets.all(AppSpacing.xs),
      decoration: BoxDecoration(color: InstantTheme.violet.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / options.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                top: 0,
                bottom: 0,
                left: rtl ? null : w * index,
                right: rtl ? w * index : null,
                width: w,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    boxShadow: const [BoxShadow(color: Color(0x1F5B21B6), blurRadius: 12, offset: Offset(0, 4))],
                  ),
                ),
              ),
              // Fill the track so labels are centred vertically, like the thumb.
              Positioned.fill(
                child: Row(
                  children: [
                    for (final o in options)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onChanged(o.$1),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                o.$3,
                                size: AppIconSize.sm - 2,
                                color: o.$1 == value ? InstantTheme.violet : InstantTheme.ink.withValues(alpha: 0.45),
                              ),
                              const SizedBox(width: AppSpacing.xs + 2),
                              AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 200),
                                style: TextStyle(
                                  fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
                                  fontSize: AppFontSize.body,
                                  fontWeight: FontWeight.w700,
                                  // Cairo has tall ascenders: centre the line box on the glyphs.
                                  height: 1.2,
                                  leadingDistribution: TextLeadingDistribution.even,
                                  color: o.$1 == value ? InstantTheme.violet : InstantTheme.ink.withValues(alpha: 0.45),
                                ),
                                child: Text(o.$2, textHeightBehavior: _tightText),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Big pill CTA with a press-down scale.
class _StartButton extends StatefulWidget {
  const _StartButton({required this.loading, required this.label, required this.onTap});
  final bool loading;
  final String label;
  final VoidCallback onTap;

  @override
  State<_StartButton> createState() => _StartButtonState();
}

class _StartButtonState extends State<_StartButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = !widget.loading;
    return GestureDetector(
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapCancel: () => setState(() => _down = false),
      onTapUp: enabled
          ? (_) {
              setState(() => _down = false);
              HapticFeedback.mediumImpact();
              widget.onTap();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 110),
        child: Container(
          height: AppControlSize.buttonLg + 6,
          decoration: BoxDecoration(
            gradient: InstantTheme.ctaGradient,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            boxShadow: InstantTheme.ctaShadow,
          ),
          alignment: Alignment.center,
          child: widget.loading
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(LucideIcons.zap, color: Colors.white, size: AppIconSize.sm, fill: 1),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      widget.label,
                      textHeightBehavior: _tightText,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: AppFontSize.titleSm,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        leadingDistribution: TextLeadingDistribution.even,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
