import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/feature_flags.dart';
import '../../core/i18n/i18n.dart';
import '../../core/json.dart';
import '../../core/network/api_client.dart';
import '../../core/network/network_status.dart';
import '../../core/share_links.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/layout.dart';
import '../../services/media.dart';
import '../../services/push_service.dart';
import '../../services/update_check.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_widgets.dart';
import '../discover/discover_opt_in.dart';
import 'avatar_picker_sheet.dart';
import 'bio_sheet.dart';
import 'birth_date_sheet.dart';
import 'profile_photos_sheet.dart';
import '../../core/theme/tokens.dart';

/// views/SettingsView.vue — profile & preferences, aligned with app chrome.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Json? _profile;
  bool _coverError = false;
  bool _uploadingCover = false;
  bool _deleting = false;
  bool _supportLoading = false;
  bool _copied = false;
  bool _showOnline = true;
  bool _showOnlineSaving = false;
  bool _notificationsEnabled = true;
  bool _mediaPermLoading = false;
  String _mediaPermMessage = '';
  bool _mediaPermSuccess = true;
  String _version = '';

  @override
  void initState() {
    super.initState();
    _notificationsEnabled = PushService.instance.enabled;
    _loadProfile();
    unawaited(ref.read(appUpdateProvider.notifier).refresh());
    PackageInfo.fromPlatform().then((p) {
      if (mounted) setState(() => _version = p.version);
    });
    unawaited(ref.read(featureFlagsProvider.notifier).refresh());
  }

  Future<void> _loadProfile() async {
    try {
      final data = await Api.get('/user/me');
      if (!mounted || data is! Map) return;
      final j = Json.from(data);
      setState(() {
        _profile = j;
        _coverError = false;
        _showOnline = j.v('showOnlineStatusToOthers') != false;
      });
    } catch (_) {}
  }

  Future<void> _uploadCover() async {
    if (!_requireOnline()) return;
    final file = await pickImage();
    if (file == null) return;
    setState(() => _uploadingCover = true);
    try {
      final url = await uploadFile('/media/upload', file.path, filename: file.name);
      await Api.put('/user/cover', {'coverImageUrl': url});
      if (!mounted) return;
      setState(() {
        _profile = {...?_profile, 'coverImageUrl': url};
        _coverError = false;
      });
    } catch (_) {
      if (mounted) showToast(context, t('common.error'), error: true);
    } finally {
      if (mounted) setState(() => _uploadingCover = false);
    }
  }

  Future<void> _requestMediaPerms() async {
    setState(() {
      _mediaPermLoading = true;
      _mediaPermMessage = '';
    });
    try {
      final statuses = await [Permission.camera, Permission.microphone].request();
      final ok = statuses.values.every((s) => s.isGranted || s.isLimited);
      _mediaPermMessage = t(ok ? 'settings.permissionsVerified' : 'settings.permissionsFailed');
      _mediaPermSuccess = ok;
    } catch (_) {
      _mediaPermMessage = t('settings.permissionsFailed');
      _mediaPermSuccess = false;
    }
    if (!mounted) return;
    setState(() => _mediaPermLoading = false);
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) setState(() => _mediaPermMessage = '');
    });
  }

  Future<void> _enableNotifications() async {
    final user = ref.read(authProvider).user;
    if (user != null) await PushService.instance.init(user.id);
    await PushService.instance.optIn();
    if (mounted) setState(() => _notificationsEnabled = true);
  }

  void _disableNotifications() {
    PushService.instance.optOut();
    setState(() => _notificationsEnabled = false);
  }

  Future<void> _setShowOnline(bool value) async {
    if (_showOnlineSaving || _showOnline == value) return;
    setState(() => _showOnlineSaving = true);
    try {
      await Api.put('/user/privacy', {'showOnlineStatusToOthers': value});
      if (!mounted) return;
      setState(() {
        _showOnline = value;
        _profile = {...?_profile, 'showOnlineStatusToOthers': value};
      });
    } catch (e) {
      if (mounted) showToast(context, Api.errorMessage(e, t('common.error')), error: true);
    } finally {
      if (mounted) setState(() => _showOnlineSaving = false);
    }
  }

  Future<void> _setDiscoverEnabled(bool value) async {
    final ok = await ref.read(discoverOptInProvider.notifier).setEnabled(value);
    if (!mounted) return;
    if (!ok) {
      showToast(context, t('common.error'), error: true);
      return;
    }
    final flags = ref.read(featureFlagsProvider).value ?? FeatureFlags.hiddenUntilLoaded;
    if (!value && !flags.randomChat && !flags.codeConnect && GoRouter.of(context).state.uri.path == '/home') {
      context.go('/conversations');
    }
  }

  void _copyCode() {
    final code = ref.read(authProvider).user?.uniqueCode;
    if (code == null) return;
    Clipboard.setData(ClipboardData(text: code));
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _shareInvite() async {
    final user = ref.read(authProvider).user;
    final msg = await shareInviteCode(user?.uniqueCode, inviterName: user?.name);
    if (msg != null && mounted) showToast(context, msg);
  }

  bool _requireOnline() {
    if (NetworkStatus.online.value) return true;
    if (mounted) showToast(context, t('noConnection.actionFailed'), error: true);
    return false;
  }

  Future<void> _openSupport() async {
    if (!_requireOnline()) return;
    setState(() => _supportLoading = true);
    try {
      final data = Json.from(await Api.get('/support/conversation') as Map);
      if (!mounted) return;
      final cid = data.s('conversationId');
      if (cid == null || cid.isEmpty) {
        showToast(context, t('common.error'), error: true);
        return;
      }
      context.push('/conversation/$cid');
    } catch (e) {
      if (mounted) showToast(context, Api.errorMessage(e, t('common.error')), error: true);
    } finally {
      if (mounted) setState(() => _supportLoading = false);
    }
  }

  Future<void> _confirmLogout() async {
    final c = context.colors;
    final ok = await _dialog<bool>(
      (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(LucideIcons.logOut, size: 48, color: c.primary),
        const SizedBox(height: 8),
        _dialogTitle(t('home.logoutConfirm')),
        _dialogText(t('home.logoutConfirmText')),
        _dialogActions(ctx, confirm: t('home.logout'), onConfirm: () => Navigator.pop(ctx, true)),
      ]),
    );
    if (ok != true || !mounted) return;
    await ref.read(authProvider.notifier).logout();
    if (mounted) context.go('/login');
  }

  Future<void> _openDelete() async {
    final c = context.colors;
    final proceed = await _dialog<bool>(
      (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Center(child: Text('⚠️', style: TextStyle(fontSize: 48))),
        const SizedBox(height: 8),
        Center(child: _dialogTitle(t('settings.deleteAccountWarning'))),
        _dialogText(t('settings.deleteAccountText')),
        for (final k in ['deleteAccountList1', 'deleteAccountList2', 'deleteAccountList3'])
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, bottom: 4),
            child: Text('•  ${t('settings.$k')}', style: TextStyle(color: c.textMuted, fontSize: AppFontSize.bodySm)),
          ),
        const SizedBox(height: 12),
        Center(
          child: Text(t('settings.deleteAccountConfirm'),
              textAlign: TextAlign.center, style: TextStyle(fontSize: AppFontSize.body, fontWeight: FontWeight.w600, color: c.danger)),
        ),
        const SizedBox(height: 16),
        _dialogActions(ctx, confirm: t('settings.yesDelete'), onConfirm: () => Navigator.pop(ctx, true)),
      ]),
    );
    if (proceed != true || !mounted) return;
    await _dialog<void>((ctx) => _DeletePasswordDialog(onDeleting: (v) {
          if (mounted) setState(() => _deleting = v);
        }));
  }

  Future<void> _openBirthDate() async {
    final saved = await showBirthDateSheet(context, initial: _profile?.s('birthDate'));
    if (saved != null && mounted) setState(() => _profile = {...?_profile, 'birthDate': saved});
  }

  Future<void> _openBio() async {
    final saved = await showBioSheet(context, initial: _profile?.s('bio'));
    if (saved != null && mounted) setState(() => _profile = {...?_profile, 'bio': saved});
  }

  Future<void> _openUpdateUrl() async {
    final url = ref.read(appUpdateProvider)?.downloadUrl;
    if (url == null) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<T?> _dialog<T>(WidgetBuilder builder) => showDialog<T>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: ctx.colors.bgCard,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: ctx.colors.border)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(padding: const EdgeInsets.all(16), child: builder(ctx)),
          ),
        ),
      );

  Widget _dialogTitle(String s) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(s, textAlign: TextAlign.center, style: const TextStyle(fontSize: AppFontSize.title, fontWeight: FontWeight.w700)),
      );

  Widget _dialogText(String s) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(s, style: TextStyle(fontSize: AppFontSize.body, height: 1.5, color: context.colors.textSecondary)),
      );

  Widget _dialogActions(BuildContext ctx, {required String confirm, required VoidCallback? onConfirm, bool busy = false}) =>
      _DialogActions(confirm: confirm, onConfirm: onConfirm, busy: busy);

  String? get _formattedBirthDate {
    final b = _profile?.s('birthDate');
    if (b == null || b.isEmpty) return null;
    final p = b.split('T').first.split('-').map(int.tryParse).toList();
    if (p.length < 3) return null;
    return '${p[2]}/${p[1]}/${p[0]}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final auth = ref.watch(authProvider);
    final user = auth.user;
    final light = ref.watch(lightThemeProvider);
    final locale = ref.watch(localeProvider);
    final flags = ref.watch(featureFlagsProvider).value;
    final discoverOpt = ref.watch(discoverOptInProvider);
    final update = ref.watch(appUpdateProvider);
    final cc = flags?.codeConnect == true;
    final discoverAdmin = flags?.discoverSwipe == true;
    final phone = _profile?.s('phoneNumber');
    final coverUrl = _profile?.s('coverImageUrl');
    final gender = user?.gender;
    final genderLabel = switch (gender) {
      'male' => t('gender.male'),
      'female' => t('gender.female'),
      'other' => t('gender.other'),
      _ => gender ?? '',
    };

    final avatarUrl = () {
      final a = auth.avatar;
      if (a != null && (a.startsWith('http') || a.startsWith('/'))) return a;
      final raw = _profile?['profilePhotos'] ?? _profile?['ProfilePhotos'];
      if (raw is List) {
        for (final e in raw) {
          final s = '$e'.trim();
          if (s.startsWith('http') || s.startsWith('/')) return s;
        }
      }
      return a;
    }();
    final bio = (_profile?.s('bio') ?? '').trim();
    final bioPreview = bio.isEmpty
        ? t('settings.bioNotSet')
        : (bio.length > 56 ? '${bio.substring(0, 56)}…' : bio);
    final featuredAccent = light ? const Color(0xFFFF7300) : const Color(0xFFFFD700);

    // iOS-style tinted icon squares.
    const blue = Color(0xFF3B82F6);
    const green = Color(0xFF22C55E);
    const red = Color(0xFFEF4444);
    const orange = Color(0xFFF97316);
    const purple = Color(0xFF8B5CF6);
    const pink = Color(0xFFEC4899);
    const teal = Color(0xFF14B8A6);
    const indigo = Color(0xFF6366F1);
    const slate = Color(0xFF64748B);

    Future<void> editPhotos() async {
      final saved = await showProfilePhotosSheet(context);
      if (saved && mounted) await _loadProfile();
    }

    return Stack(children: [
      ModernPage(
        title: t('settings.title'),
        showBack: false,
        padding: EdgeInsets.fromLTRB(16, 0, 16, tabScrollPadding(context, extra: 20)),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // —— Profile header: cover, centred avatar, name ——
          SizedBox(
            height: 150 + 56,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 150,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(color: c.bgSecondary),
                    if (!_coverError && coverUrl != null && isImageAvatar(coverUrl))
                      CachedNetworkImage(
                        imageUrl: Api.absoluteUrl(coverUrl)!,
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => Image.asset('assets/images/cover.jpg', fit: BoxFit.cover),
                      )
                    else
                      Image.asset('assets/images/cover.jpg', fit: BoxFit.cover),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00000000), Color(0x59000000)],
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      end: 10,
                      top: 10,
                      child: _GlassButton(icon: LucideIcons.imagePlus, tooltip: t('settings.changeCover'), onTap: _uploadCover),
                    ),
                  ]),
                ),
              ),
              Positioned(
                top: 150 - 52,
                left: 0,
                right: 0,
                child: Center(
                  child: GestureDetector(
                    onTap: editPhotos,
                    child: SizedBox(
                      width: 104,
                      height: 104,
                      child: Stack(clipBehavior: Clip.none, children: [
                        Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: user?.isFeatured == true ? featuredAccent : c.bgPrimary,
                              width: 4,
                            ),
                            boxShadow: [BoxShadow(color: c.shadow, blurRadius: 18, offset: const Offset(0, 6))],
                          ),
                          child: UserAvatar(url: avatarUrl, name: user?.name ?? '', size: 96),
                        ),
                        if (user?.isFeatured == true)
                          Positioned(
                            top: -6,
                            left: 0,
                            right: 0,
                            child: Center(child: Icon(LucideIcons.crown, size: 22, color: featuredAccent, fill: 1)),
                          ),
                        PositionedDirectional(
                          bottom: 4,
                          end: 4,
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: c.primary,
                              shape: BoxShape.circle,
                              border: Border.all(color: c.bgPrimary, width: 3),
                            ),
                            child: const Icon(LucideIcons.camera, size: 13, color: Colors.white),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            user?.name ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppFontSize.headlineLg, fontWeight: FontWeight.w800, height: 1.25, color: c.textPrimary),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            [
              if (genderLabel.isNotEmpty) genderLabel,
              if (phone?.isNotEmpty ?? false) '\u2066+$phone\u2069',
            ].join('  ·  '),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppFontSize.body, color: c.textMuted, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: AppSpacing.md),
          Center(
            child: Material(
              color: c.primarySoft,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                onTap: editPhotos,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(LucideIcons.pencil, size: AppIconSize.xs, color: c.primary),
                    const SizedBox(width: 6),
                    Text(t('settings.editProfile'),
                        style: TextStyle(color: c.primary, fontSize: AppFontSize.bodySm, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
            ),
          ),

          // —— Profile ——
          _section(t('settings.profile')),
          _Surface(
            padding: EdgeInsets.zero,
            child: Column(children: [
              if (cc) ...[
                _InfoRow(
                  icon: LucideIcons.hash,
                  tint: purple,
                  title: t('settings.contactCode'),
                  value: user?.uniqueCode ?? '',
                  onTap: _copyCode,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    _IconChip(
                      onTap: _copyCode,
                      child: _copied
                          ? Icon(LucideIcons.check, size: 16, color: c.success)
                          : Icon(LucideIcons.copy, size: 16, color: c.primary),
                    ),
                    const SizedBox(width: 8),
                    _IconChip(onTap: _shareInvite, child: Icon(LucideIcons.share2, size: 16, color: c.primary)),
                  ]),
                ),
                _hairline(c),
              ],
              _InfoRow(
                icon: LucideIcons.phone,
                tint: green,
                title: '${t('completeProfile.country')} & ${t('completeProfile.phone')}',
                value: (phone?.isNotEmpty ?? false) ? '+$phone' : t('completeProfile.selectCountry'),
                ltrValue: phone?.isNotEmpty ?? false,
                onTap: () async {
                  await context.push('/complete-profile?from=settings');
                  if (mounted) _loadProfile();
                },
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.cake,
                tint: pink,
                title: t('settings.birthDate'),
                value: _formattedBirthDate ?? t('settings.birthDateNotSet'),
                onTap: _openBirthDate,
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.quote,
                tint: purple,
                title: t('settings.bio'),
                value: bioPreview,
                onTap: _openBio,
              ),
            ]),
          ),

          // —— Preferences ——
          _section(t('settings.general')),
          _Surface(
            padding: EdgeInsets.zero,
            child: Column(children: [
              _InfoRow(
                icon: LucideIcons.languages,
                tint: blue,
                title: t('settings.language'),
                onTap: () => ref.read(localeProvider.notifier).toggle(),
                trailingText: locale.languageCode == 'ar' ? 'العربية' : 'English',
              ),
              _hairline(c),
              _InfoRow(
                icon: light ? LucideIcons.sun : LucideIcons.moon,
                tint: indigo,
                title: light ? t('settings.lightMode') : t('settings.darkMode'),
                trailing: _Switch(value: !light, onChanged: (_) => ref.read(lightThemeProvider.notifier).toggle()),
                onTap: () => ref.read(lightThemeProvider.notifier).toggle(),
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.bell,
                tint: red,
                title: t('settings.notifications'),
                value: _notificationsEnabled ? t('settings.notificationsStatusOn') : t('settings.notificationsStatusOff'),
                trailing: _Switch(
                  value: _notificationsEnabled,
                  onChanged: (v) => v ? _enableNotifications() : _disableNotifications(),
                ),
                onTap: () => _notificationsEnabled ? _disableNotifications() : _enableNotifications(),
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.bellRing,
                tint: orange,
                title: t('settings.notificationCenter'),
                onTap: () => context.push('/notifications'),
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.camera,
                tint: slate,
                title: t('settings.cameraMicPermissions'),
                value: _mediaPermMessage.isNotEmpty ? _mediaPermMessage : null,
                valueColor: _mediaPermMessage.isNotEmpty ? (_mediaPermSuccess ? c.success : c.danger) : null,
                onTap: _mediaPermLoading ? null : _requestMediaPerms,
              ),
            ]),
          ),

          // —— Privacy ——
          _section(t('settings.privacy')),
          _Surface(
            padding: EdgeInsets.zero,
            child: Column(children: [
              _InfoRow(
                icon: LucideIcons.eye,
                tint: teal,
                title: t('settings.showOnlineStatus'),
                value: _showOnline ? t('settings.onlineStatusVisible') : t('settings.onlineStatusHidden'),
                trailing: _Switch(value: _showOnline, onChanged: _showOnlineSaving ? null : _setShowOnline),
                onTap: _showOnlineSaving ? null : () => _setShowOnline(!_showOnline),
              ),
              if (discoverAdmin) ...[
                _hairline(c),
                _InfoRow(
                  icon: LucideIcons.heartHandshake,
                  tint: pink,
                  title: t('settings.discoverEnabled'),
                  value: discoverOpt.enabled ? t('settings.discoverEnabledHintOn') : t('settings.discoverEnabledHintOff'),
                  trailing: _Switch(value: discoverOpt.enabled, onChanged: _setDiscoverEnabled),
                  onTap: () => _setDiscoverEnabled(!discoverOpt.enabled),
                ),
              ],
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.ban,
                tint: red,
                title: t('blocked.title'),
                onTap: () => context.push('/blocked'),
              ),
            ]),
          ),

          // —— Activity ——
          _section(t('settings.activity')),
          _Surface(
            padding: EdgeInsets.zero,
            child: Column(children: [
              _InfoRow(
                icon: LucideIcons.phone,
                tint: green,
                title: t('calls.title'),
                onTap: () => context.push('/calls'),
              ),
              if (cc) ...[
                _hairline(c),
                _InfoRow(
                  icon: LucideIcons.send,
                  tint: blue,
                  title: t('connectionHistory.title'),
                  onTap: () => context.push('/connection-history'),
                ),
                _hairline(c),
                _InfoRow(
                  icon: LucideIcons.bookmarkPlus,
                  tint: orange,
                  title: t('home.savedCodes'),
                  onTap: () => context.push('/saved-codes'),
                ),
              ],
            ]),
          ),

          // —— Help & about ——
          _section(t('settings.help')),
          _Surface(
            padding: EdgeInsets.zero,
            child: Column(children: [
              if (update?.hasUpdate == true && update?.downloadUrl != null) ...[
                _InfoRow(
                  icon: LucideIcons.download,
                  tint: const Color(0xFF06B6D4),
                  title: t('settings.updateAvailable'),
                  value: t('settings.updateAvailableDesc'),
                  onTap: _openUpdateUrl,
                ),
                _hairline(c),
              ],
              _InfoRow(
                icon: LucideIcons.headphones,
                tint: green,
                title: t('settings.supportChat'),
                value: t('settings.supportDesc'),
                onTap: _supportLoading ? null : _openSupport,
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.shield,
                tint: teal,
                title: t('settings.privacyPolicy'),
                onTap: () => context.push('/privacy'),
              ),
              _hairline(c),
              _InfoRow(
                icon: LucideIcons.scrollText,
                tint: slate,
                title: t('settings.termsOfService'),
                onTap: () => context.push('/terms'),
              ),
            ]),
          ),

          // —— Account ——
          const SizedBox(height: AppSpacing.xxl),
          _Surface(
            padding: EdgeInsets.zero,
            child: Column(children: [
              _DangerRow(icon: LucideIcons.logOut, label: t('home.logout'), onTap: _confirmLogout),
              _hairline(c),
              _DangerRow(icon: LucideIcons.trash2, label: t('settings.deleteAccount'), onTap: _openDelete),
            ]),
          ),

          // —— Footer ——
          const SizedBox(height: AppSpacing.xxl),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Image.asset(light ? 'assets/images/logo-light.png' : 'assets/images/logo.png', height: 36, width: 36, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'NexChat · v$_version',
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: TextStyle(fontSize: AppFontSize.label, fontWeight: FontWeight.w600, color: c.textMuted),
          ),
          const SizedBox(height: 2),
          Text(
            t('settings.tagline'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppFontSize.caption, color: c.textMuted),
          ),
        ]),
      ),
      LoaderOverlay(show: _uploadingCover, text: t('settings.uploadingCover')),
      LoaderOverlay(show: _deleting, text: t('settings.deletingAccount')),
      LoaderOverlay(show: _supportLoading, text: t('settings.openingSupport')),
    ]);
  }

  Widget _section(String label) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 26, 16, 8),
        child: Text(
          label,
          style: TextStyle(
            color: context.colors.textMuted,
            fontSize: AppFontSize.bodySm,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
      );

  Widget _hairline(AppColors c) => Divider(height: 1, thickness: 0.6, color: c.border, indent: 60, endIndent: 0);
}

class _Surface extends StatelessWidget {
  const _Surface({required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(color: Colors.transparent, child: Padding(padding: padding, child: child)),
    );
  }
}

/// Settings row: tinted icon square, title (+ optional subtitle), trailing.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    this.tint,
    this.value,
    this.onTap,
    this.trailing,
    this.trailingText,
    this.ltrValue = false,
    this.valueColor,
  });
  final IconData icon;
  final String title;
  final Color? tint;
  final String? value;
  final VoidCallback? onTap;
  final Widget? trailing;
  final String? trailingText;
  final bool ltrValue;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = tint ?? c.primary;
    final chevron = Icon(
      Directionality.of(context) == TextDirection.rtl ? LucideIcons.chevronLeft : LucideIcons.chevronRight,
      size: AppIconSize.sm - 1,
      color: c.textMuted.withValues(alpha: 0.7),
    );
    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null && trailing == null ? 0.6 : 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(AppRadius.xs)),
                child: Icon(icon, size: AppIconSize.sm - 1, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: TextStyle(fontSize: AppFontSize.bodyLg, fontWeight: FontWeight.w600, height: 1.3, color: c.textPrimary)),
                  if (value != null && value!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      value!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textDirection: ltrValue ? TextDirection.ltr : null,
                      textAlign: ltrValue && Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.start,
                      style: TextStyle(fontSize: AppFontSize.bodySm, height: 1.35, color: valueColor ?? c.textMuted),
                    ),
                  ],
                ]),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ] else ...[
                if (trailingText != null) ...[
                  const SizedBox(width: 8),
                  Text(trailingText!, style: TextStyle(fontSize: AppFontSize.body, color: c.textMuted)),
                  const SizedBox(width: 4),
                ],
                chevron,
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Transform.scale(
      scale: 0.85,
      child: Switch(
        value: value,
        onChanged: onChanged,
        activeThumbColor: Colors.white,
        activeTrackColor: c.success,
        inactiveThumbColor: Colors.white,
        inactiveTrackColor: c.border,
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }
}

class _GlassButton extends StatelessWidget {
  const _GlassButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.42),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 38, height: 38, child: Icon(icon, size: AppIconSize.sm - 1, color: Colors.white)),
        ),
      ),
    );
  }
}

class _IconChip extends StatelessWidget {
  const _IconChip({required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.primarySoft,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: SizedBox(width: 34, height: 34, child: Center(child: child)),
      ),
    );
  }
}

/// Red action row inside a group (sign out, delete account).
class _DangerRow extends StatelessWidget {
  const _DangerRow({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            SizedBox(width: 32, child: Icon(icon, size: AppIconSize.sm + 1, color: c.danger)),
            const SizedBox(width: 14),
            Text(label, style: TextStyle(color: c.danger, fontSize: AppFontSize.bodyLg, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _DialogActions extends StatelessWidget {
  const _DialogActions({required this.confirm, required this.onConfirm, this.busy = false});
  final String confirm;
  final VoidCallback? onConfirm;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(children: [
      Expanded(
        child: SizedBox(
          height: 44,
          child: TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            style: TextButton.styleFrom(
              foregroundColor: c.textSecondary,
              side: BorderSide(color: c.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
            ),
            child: Text(t('common.cancel'), style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: SizedBox(
          height: 44,
          child: FilledButton(
            onPressed: busy ? null : onConfirm,
            style: FilledButton.styleFrom(
              backgroundColor: c.danger,
              disabledBackgroundColor: c.danger.withValues(alpha: 0.6),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
            ),
            child: Text(confirm, style: const TextStyle(fontSize: AppFontSize.body, fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    ]);
  }
}

class _DeletePasswordDialog extends ConsumerStatefulWidget {
  const _DeletePasswordDialog({required this.onDeleting});
  final ValueChanged<bool> onDeleting;

  @override
  ConsumerState<_DeletePasswordDialog> createState() => _DeletePasswordDialogState();
}

class _DeletePasswordDialogState extends ConsumerState<_DeletePasswordDialog> {
  final _ctrl = TextEditingController();
  String _error = '';
  bool _deleting = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_ctrl.text.isEmpty) {
      setState(() => _error = t('settings.enterPassword'));
      return;
    }
    setState(() {
      _deleting = true;
      _error = '';
    });
    widget.onDeleting(true);
    try {
      await Api.delete('/user/account', {'password': _ctrl.text});
      await ref.read(authProvider.notifier).logout();
      if (!mounted) return;
      final router = GoRouter.of(context);
      Navigator.pop(context);
      router.go('/login');
    } catch (e) {
      if (mounted) setState(() => _error = Api.errorMessage(e, t('settings.deleteFailed')));
    } finally {
      widget.onDeleting(false);
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(t('settings.confirmDelete'), textAlign: TextAlign.center, style: const TextStyle(fontSize: AppFontSize.title, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      Text(t('settings.enterPasswordToDelete'), style: TextStyle(fontSize: AppFontSize.body, height: 1.5, color: c.textSecondary)),
      const SizedBox(height: 12),
      AuthField(controller: _ctrl, hint: t('settings.password'), password: true, onSubmitted: (_) => _confirm()),
      if (_error.isNotEmpty) ...[const SizedBox(height: 10), AuthError(_error)],
      const SizedBox(height: 16),
      _DialogActions(
        confirm: _deleting ? t('settings.deleting') : t('settings.deletePermanently'),
        onConfirm: _confirm,
        busy: _deleting,
      ),
    ]);
  }
}
