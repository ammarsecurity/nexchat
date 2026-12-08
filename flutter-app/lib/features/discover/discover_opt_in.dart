import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/feature_flags.dart';
import '../../core/i18n/i18n.dart';
import '../../core/json.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/prefs.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import 'discover_theme.dart';
import '../../core/theme/tokens.dart';

/// Local “already asked” flag — per account. Server `discoverEnabled` is authoritative for feed.
String _askedKey(String userId) => 'nexchat_discover_optin_asked_$userId';
String _enabledCacheKey(String userId) => 'nexchat_discover_enabled_$userId';

class DiscoverOptInState {
  const DiscoverOptInState({
    this.enabled = false,
    this.loaded = false,
    this.asked = false,
  });

  final bool enabled;
  final bool loaded;
  final bool asked;

  DiscoverOptInState copyWith({bool? enabled, bool? loaded, bool? asked}) => DiscoverOptInState(
        enabled: enabled ?? this.enabled,
        loaded: loaded ?? this.loaded,
        asked: asked ?? this.asked,
      );
}

class DiscoverOptInNotifier extends Notifier<DiscoverOptInState> {
  DiscoverOptInState _cachedFor(String? userId) {
    if (userId == null) return const DiscoverOptInState();
    final asked = Prefs.instance.getString(_askedKey(userId)) == '1';
    final enabled = Prefs.instance.getString(_enabledCacheKey(userId)) == '1';
    return DiscoverOptInState(enabled: enabled, asked: asked || enabled);
  }

  Future<void> _persistEnabled(String userId, bool enabled) async {
    await Prefs.instance.setString(_enabledCacheKey(userId), enabled ? '1' : '0');
  }

  @override
  DiscoverOptInState build() {
    ref.listen(authProvider.select((s) => s.user?.id), (prev, next) {
      if (next == null) {
        state = const DiscoverOptInState();
      } else if (next != prev) {
        state = _cachedFor(next);
        unawaited(refresh());
      }
    });
    final initial = _cachedFor(ref.read(authProvider).user?.id);
    Future.microtask(refresh);
    return initial;
  }

  Future<void> refresh() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId == null) {
      state = const DiscoverOptInState();
      return;
    }
    final asked = Prefs.instance.getString(_askedKey(userId)) == '1';
    try {
      final data = await Api.get('/user/me');
      if (data is! Map) {
        state = DiscoverOptInState(
          enabled: state.enabled,
          loaded: true,
          asked: asked || state.enabled,
        );
        return;
      }
      final j = Json.from(data);
      final enabled = j.v('discoverEnabled') == true;
      await _persistEnabled(userId, enabled);
      state = DiscoverOptInState(
        enabled: enabled,
        loaded: true,
        asked: asked || enabled,
      );
    } catch (_) {
      state = DiscoverOptInState(
        enabled: state.enabled,
        loaded: true,
        asked: asked || state.enabled,
      );
    }
  }

  Future<void> markAsked() async {
    final userId = ref.read(authProvider).user?.id;
    if (userId != null) await Prefs.instance.setString(_askedKey(userId), '1');
    state = state.copyWith(asked: true);
  }

  Future<bool> setEnabled(bool value) async {
    try {
      await Api.put('/user/discover-enabled', {'discoverEnabled': value});
      final userId = ref.read(authProvider).user?.id;
      if (userId != null) {
        await Prefs.instance.setString(_askedKey(userId), '1');
        await _persistEnabled(userId, value);
      }
      state = DiscoverOptInState(enabled: value, loaded: true, asked: true);
      return true;
    } catch (_) {
      return false;
    }
  }
}

final discoverOptInProvider = NotifierProvider<DiscoverOptInNotifier, DiscoverOptInState>(DiscoverOptInNotifier.new);

bool showPeopleOrConnectTab(FeatureFlags flags, bool discoverEnabled) =>
    (flags.discoverSwipe && discoverEnabled) || flags.randomChat || flags.codeConnect;

bool useDiscoverHomeTab(FeatureFlags flags, bool discoverEnabled) => flags.discoverSwipe && discoverEnabled;

/// First-run consent: enable Discover or skip (can re-enable in Settings).
class DiscoverOptInOverlay extends ConsumerWidget {
  const DiscoverOptInOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureFlagsProvider).value ?? FeatureFlags.hiddenUntilLoaded;
    final opt = ref.watch(discoverOptInProvider);
    final loggedIn = ref.watch(authProvider.select((s) => s.isLoggedIn));

    final shouldAsk = loggedIn &&
        flags.discoverSwipe &&
        opt.loaded &&
        !opt.enabled &&
        !opt.asked;

    if (!shouldAsk) return const SizedBox.shrink();

    return Material(
      color: Colors.black.withValues(alpha: 0.48),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: context.colors.bgCard,
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                  boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 28, offset: Offset(0, 12))],
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: DiscoverTheme.ctaGradient,
                          boxShadow: DiscoverTheme.likeShadow,
                        ),
                        child: const Icon(LucideIcons.heartHandshake, color: Colors.white, size: 34),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        t('discover.optInTitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppFontSize.headline,
                          fontWeight: FontWeight.w800,
                          color: context.colors.textPrimary,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        t('discover.optInBody'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppFontSize.body,
                          height: 1.45,
                          color: context.colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: DiscoverTheme.ctaGradient,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              onTap: () async {
                                final ok = await ref.read(discoverOptInProvider.notifier).setEnabled(true);
                                if (!context.mounted) return;
                                if (!ok) {
                                  showToast(context, t('common.error'), error: true);
                                  return;
                                }
                                context.go('/home');
                              },
                              child: Center(
                                child: Text(
                                  t('discover.optInEnable'),
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: AppFontSize.bodyLg),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: () => ref.read(discoverOptInProvider.notifier).markAsked(),
                        child: Text(
                          t('discover.optInLater'),
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
