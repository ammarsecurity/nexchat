import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/feature_flags.dart';
import '../../core/format.dart';
import '../../core/i18n/i18n.dart';
import '../../core/json.dart';
import '../../core/network/api_client.dart';
import '../../core/network/hubs.dart';
import '../../core/network/network_status.dart';
import '../../core/storage/prefs.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/layout.dart';
import '../../shared/app_update_banner.dart';
import '../../shared/widgets.dart';
import '../notifications/notifications_controller.dart';
import '../auth/auth_controller.dart';
import 'conversation_cache.dart';
import '../stories/stories_strip.dart';
import 'active_conversation.dart';
import 'avatar_overrides.dart';
import 'contacts_panel.dart';
import 'conversations_list_controller.dart';
import 'hidden_chats_vault.dart';
import 'message_requests_panel.dart';
import '../../core/theme/tokens.dart';

/// views/ConversationsView.vue (mobile layout of MessagingLayout).
class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({super.key, this.tab, this.notice, this.openId});
  final String? tab;
  final String? notice;
  final String? openId;

  @override
  ConsumerState<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen> {
  String _filter = 'all';
  late final String _accountId;
  String get _cacheKey => ConversationCache.inboxKey(_accountId, _filter);
  bool get _sameAccount => mounted && ref.read(authProvider).user?.id == _accountId;
  final _search = TextEditingController();
  bool _ready = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  static const _pageSize = 40;
  bool _needPhone = false;
  bool _markingAll = false;
  bool _fabOpen = false;
  bool _vaultUnlocked = false;
  final _contactsKey = GlobalKey<ContactsPanelState>();
  final _listScroll = ScrollController();
  void Function()? _removeReturnListener;

  String get _section => switch (widget.tab) {
    'contacts' => 'contacts',
    'requests' => 'requests',
    _ => 'chats',
  };

  @override
  void initState() {
    super.initState();
    _accountId = ref.read(authProvider).user?.id ?? '';
    _listScroll.addListener(_onListScroll);
    Future.microtask(() {
      if (!mounted) return;
      ref.read(notificationsProvider.notifier).load();
      if (NetworkStatus.online.value) ref.read(pendingRequestsProvider.notifier).fetch();
      ref.read(activeConversationProvider.notifier).clear();
      unawaited(_fetch());
    });
    Hubs.conversation.start().catchError((_) {});
  }

  @override
  void didUpdateWidget(ConversationsScreen old) {
    super.didUpdateWidget(old);
    if (widget.openId != null && widget.openId != old.openId) _maybeOpen();
  }

  @override
  void dispose() {
    _removeReturnListener?.call();
    _listScroll.removeListener(_onListScroll);
    _listScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onListScroll() {
    if (!_hasMore || _loadingMore || _loading || _section != 'chats') return;
    final pos = _listScroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 400) unawaited(_loadMore());
  }

  void _maybeOpen() {
    final id = widget.openId;
    if (id == null || !_ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go('/conversation/$id');
    });
  }

  List<Json> _normalize(List<Json> list) => [
    for (final c in list) {...c, 'lastMessagePreview': formatConversationListPreview(c.s('lastMessagePreview'), type: c.s('lastMessageType'))},
  ];

  Future<void> _fetch({bool background = false}) async {
    if (!_sameAccount) return;
    final requestedFilter = _filter;
    final requestedSearch = _search.text.trim();
    final filterCtrl = ref.read(conversationsListFilterProvider.notifier);
    if (ref.read(conversationsListFilterProvider) != _filter) {
      filterCtrl.setFilter(_filter);
    }
    final list = ref.read(conversationsListProvider.notifier);
    if (!background) {
      final cached = Prefs.instance.getString(_cacheKey);
      if (cached != null) {
        try {
          list.setList(asJsonList(jsonDecode(cached)));
        } catch (_) {}
      }
      final hasCache = ref.read(conversationsListProvider).isNotEmpty;
      if (mounted) {
        setState(() {
          _loading = !hasCache;
          if (hasCache) _ready = true;
        });
      }
    }
    _needPhone = false;
    _page = 1;
    _hasMore = true;
    if (!ref.read(networkProvider)) {
      if (mounted) {
        setState(() {
          _ready = true;
          if (!background) _loading = false;
        });
        _maybeOpen();
      }
      return;
    }
    try {
      final data = await Api.get(
        '/conversations',
        query: {'filter': _filter, 'page': 1, 'pageSize': _pageSize, if (_search.text.trim().isNotEmpty) 'search': _search.text.trim()},
      ).timeout(const Duration(seconds: 25));
      if (!_sameAccount || _filter != requestedFilter || _search.text.trim() != requestedSearch) return;
      final items = _normalize(asJsonList(data));
      list.setList(items);
      final hasMore = data is Map ? (data['hasMore'] == true || data['HasMore'] == true) : items.length >= _pageSize;
      _hasMore = hasMore;
      _page = 1;
      Prefs.instance.setString(_cacheKey, jsonEncode(items));
    } catch (e) {
      final msg = Api.errorMessage(e);
      if (msg.contains('رقم الهاتف')) _needPhone = true;
    } finally {
      if (mounted) {
        setState(() {
          _ready = true;
          if (!background) _loading = false;
        });
        _maybeOpen();
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    if (!_sameAccount) return;
    final requestedFilter = _filter;
    final requestedSearch = _search.text.trim();
    setState(() => _loadingMore = true);
    try {
      final next = _page + 1;
      final data = await Api.get('/conversations', query: {'filter': _filter, 'page': next, 'pageSize': _pageSize, if (_search.text.trim().isNotEmpty) 'search': _search.text.trim()});
      if (!_sameAccount || _filter != requestedFilter || _search.text.trim() != requestedSearch) return;
      final items = _normalize(asJsonList(data));
      ref.read(conversationsListProvider.notifier).appendList(items);
      final hasMore = data is Map ? (data['hasMore'] == true || data['HasMore'] == true) : items.length >= _pageSize;
      _page = next;
      _hasMore = hasMore && items.isNotEmpty;
    } catch (_) {
      // keep current page; user can scroll again
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _onSearchChanged(String value) async {
    final pin = value.trim();
    if (pin.length >= HiddenChatsVault.minPinLength && await HiddenChatsVault.instance.hasPin) {
      if (await HiddenChatsVault.instance.verify(pin)) {
        if (!mounted) return;
        _search.clear();
        setState(() {
          _vaultUnlocked = true;
          _filter = 'hidden';
        });
        showToast(context, t('conversations.hiddenUnlocked'));
        await _fetch();
        return;
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _lockVault() async {
    setState(() {
      _vaultUnlocked = false;
      _filter = 'all';
    });
    showToast(context, t('conversations.hiddenLocked'));
    await _fetch();
  }

  Future<void> _setFilter(String f) async {
    if (f == 'hidden' && !_vaultUnlocked) return;
    setState(() => _filter = f);
    await _fetch();
  }

  /// Pushed chats may come back via pop or `context.go('/conversations')`, so watch the router location.
  void _refreshOnReturn() {
    _removeReturnListener?.call();
    final delegate = GoRouter.of(context).routerDelegate;
    var away = false;
    void listener() {
      if (delegate.currentConfiguration.uri.path != '/conversations') {
        away = true;
        return;
      }
      if (!away) return;
      _removeReturnListener?.call();
      if (!mounted) return;
      _fetch(background: true);
      ref.read(pendingRequestsProvider.notifier).fetch();
    }

    delegate.addListener(listener);
    _removeReturnListener = () {
      delegate.removeListener(listener);
      _removeReturnListener = null;
    };
  }

  Future<void> _markAllRead(int total) async {
    if (_markingAll || total <= 0) return;
    if (!ref.read(networkProvider)) {
      if (mounted) showToast(context, t('noConnection.actionFailed'), error: true);
      return;
    }
    setState(() => _markingAll = true);
    try {
      await Api.put('/conversations/read-all');
      await _fetch(background: true);
    } catch (e) {
      if (mounted) showToast(context, Api.errorMessage(e, t('common.error')), error: true);
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  void _setSection(String s) => context.go(s == 'chats' ? '/conversations' : '/conversations?tab=$s');

  @override
  Widget build(BuildContext context) {
    ref.watch(localeProvider);
    ref.listen(networkProvider, (prev, next) {
      if (prev == false && next == true) {
        unawaited(_fetch(background: true));
        unawaited(ref.read(pendingRequestsProvider.notifier).fetch());
      }
    });
    final c = context.colors;
    final pending = ref.watch(pendingRequestsProvider);
    final notifCount = ref.watch(unreadNotificationsProvider);

    return Scaffold(
      backgroundColor: c.bgPrimary,
      body: Stack(
        children: [
          Column(
            children: [
              AppTabHeader(
                title: t('conversations.title'),
                actions: [
                  if (_section == 'contacts') ...[
                    GlassIconButton(icon: LucideIcons.contact, color: c.primary, onTap: () => _contactsKey.currentState?.openPhoneBookSync()),
                    const SizedBox(width: 8),
                    GlassIconButton(icon: LucideIcons.userPlus, color: c.primary, onTap: () => _contactsKey.currentState?.openAddModal()),
                    const SizedBox(width: 8),
                  ],
                  if (_section == 'chats') ...[GlassIconButton(icon: LucideIcons.phone, color: c.primary, onTap: () => context.push('/calls')), const SizedBox(width: 8)],
                  GlassIconButton(icon: LucideIcons.bell, color: c.primary, badgeDot: notifCount > 0, onTap: () => context.push('/notifications')),
                ],
              ),
              const AppUpdateBanner(),
              _MainTabs(section: _section, pending: pending, onChanged: _setSection),
              Expanded(
                child: switch (_section) {
                  'contacts' => ContactsPanel(key: _contactsKey),
                  'requests' => MessageRequestsPanel(notice: widget.notice),
                  _ => _buildChats(context),
                },
              ),
            ],
          ),
          if (_section == 'chats') _buildFab(context),
        ],
      ),
    );
  }

  Widget _buildChats(BuildContext context) {
    final c = context.colors;
    final all = ref.watch(conversationsListProvider);
    final totalUnread = ref.watch(totalUnreadProvider);
    final storiesEnabled = ref.watch(featureFlagsProvider).value?.stories ?? false;
    final activeId = ref.watch(activeConversationProvider.select((s) => s.conversationId));
    final q = _search.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? all
        : all.where((x) => x.str('partnerName').toLowerCase().contains(q) || x.str('partnerPhone').contains(q) || x.str('partnerUniqueCode').toLowerCase().contains(q)).toList();
    final pinned = filtered.where((x) => x.b('isPinned')).toList();
    final showPinned = pinned.isNotEmpty && _filter != 'archived' && _filter != 'hidden';
    final rest = showPinned ? filtered.where((x) => !x.b('isPinned')).toList() : filtered;

    final light = Theme.of(context).brightness == Brightness.light;

    // Flat list of row descriptors — widgets built only when visible.
    // Keep showing cached/loaded rows while a refresh is in flight.
    final body = <({String kind, Json? conv, bool pinned})>[];
    if (filtered.isNotEmpty) {
      if (showPinned) {
        body.add((kind: 'headPinned', conv: null, pinned: true));
        for (final conv in pinned) {
          body.add((kind: 'tile', conv: conv, pinned: true));
        }
      }
      body.add((kind: 'headAll', conv: null, pinned: false));
      for (final conv in rest) {
        body.add((kind: 'tile', conv: conv, pinned: false));
      }
      if (_loadingMore) body.add((kind: 'more', conv: null, pinned: false));
    }

    final showPlaceholder = filtered.isEmpty;
    final itemCount = 3 + (showPlaceholder ? 1 : body.length);

    return RefreshIndicator(
      color: c.primary,
      onRefresh: () => _fetch(background: true),
      child: ListView.builder(
        controller: _listScroll,
        padding: EdgeInsets.only(bottom: tabScrollPadding(context, extra: kFabSize + kFabScreenGap)),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          if (index == 0) {
            if (!_needPhone) return const SizedBox.shrink();
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: const Color(0x26FFC107),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    t('conversations.needPhone'),
                    style: TextStyle(fontSize: AppFontSize.body, color: c.textPrimary),
                  ),
                  GestureDetector(
                    onTap: () => context.push('/complete-profile'),
                    child: Text(
                      t('completeProfile.completeNow'),
                      style: TextStyle(color: c.primary, decoration: TextDecoration.underline),
                    ),
                  ),
                ],
              ),
            );
          }
          if (index == 1) {
            return _StoriesHeroCard(
              light: light,
              storiesEnabled: storiesEnabled,
              search: _search,
              markingAll: _markingAll,
              totalUnread: totalUnread,
              vaultUnlocked: _vaultUnlocked,
              onSearch: _onSearchChanged,
              onMarkAllRead: () => _markAllRead(totalUnread),
              onLockVault: _lockVault,
            );
          }
          if (index == 2) {
            final filters = ['all', 'unread', 'archived', if (_vaultUnlocked) 'hidden'];
            return SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                children: [
                  for (final f in filters)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: _FilterChip(
                        label: switch (f) {
                          'unread' => t('conversations.filterUnread'),
                          'archived' => t('conversations.filterArchived'),
                          'hidden' => t('conversations.filterHidden'),
                          _ => t('conversations.filterAll'),
                        },
                        active: _filter == f,
                        badge: f == 'unread' ? totalUnread : 0,
                        dim: _loading && _filter != f,
                        onTap: _loading ? null : () => _setFilter(f),
                      ),
                    ),
                ],
              ),
            );
          }
          if (showPlaceholder) {
            if (_loading || !_ready) return const _ListSkeleton();
            return EmptyState(
              icon: _filter == 'hidden' ? LucideIcons.lock : LucideIcons.messageCircle,
              text: _filter == 'hidden' ? t('conversations.noHiddenChats') : t('conversations.empty'),
              action: _filter == 'hidden'
                  ? PillButton(label: t('conversations.lockHidden'), onPressed: _lockVault)
                  : PillButton(label: t('conversations.newChat'), onPressed: () => _setSection('contacts')),
            );
          }
          final rowIndex = index - 3;
          if (rowIndex < 0 || rowIndex >= body.length) return const SizedBox.shrink();
          final row = body[rowIndex];
          return switch (row.kind) {
            'headPinned' => _SectionHead(icon: LucideIcons.pin, title: t('conversations.pinnedChats')),
            'headAll' => _SectionHead(
              icon: _filter == 'hidden' ? LucideIcons.lock : LucideIcons.messageCircle,
              title: _filter == 'hidden' ? t('conversations.hiddenChats') : t('conversations.allChats'),
            ),
            'more' => const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
            ),
            _ => ConversationTile(
              key: ValueKey('${row.pinned ? 'p' : 'c'}${row.conv!.str('id')}'),
              conv: row.conv!,
              pinned: row.pinned,
              active: activeId == row.conv!.str('id'),
              onOpen: _refreshOnReturn,
            ),
          };
        },
      ),
    );
  }

  Widget _buildFab(BuildContext context) {
    final c = context.colors;
    final light = Theme.of(context).brightness == Brightness.light;
    final bottom = tabFabOffset(context);
    Widget item(String label, IconData icon, Color bg, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.bgCard,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: c.border),
                boxShadow: [BoxShadow(color: light ? const Color(0x0A0F172A) : c.shadow, blurRadius: 12, offset: const Offset(0, 4))],
              ),
              child: Text(
                label,
                style: TextStyle(fontSize: AppFontSize.body, fontWeight: FontWeight.w600, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
                boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 2))],
              ),
              child: Icon(icon, size: 20, color: Colors.white),
            ),
          ],
        ),
      ),
    );

    return PositionedDirectional(
      end: 16,
      bottom: bottom,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(a), alignment: Alignment.bottomRight, child: child),
            ),
            child: _fabOpen
                ? Column(
                    key: const ValueKey('menu'),
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      item(t('conversations.newGroup'), LucideIcons.usersRound, const Color(0xFF5C6BC0), () {
                        setState(() => _fabOpen = false);
                        context.push('/conversations/create-group');
                      }),
                      item(t('conversations.newChat'), LucideIcons.messageCircle, c.primary, () {
                        setState(() => _fabOpen = false);
                        _setSection('contacts');
                      }),
                    ],
                  )
                : const SizedBox.shrink(key: ValueKey('none')),
          ),
          GestureDetector(
            onTap: () => setState(() => _fabOpen = !_fabOpen),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: _fabOpen ? c.bgCard : c.primary,
                shape: BoxShape.circle,
                border: _fabOpen ? Border.all(color: c.border) : null,
                boxShadow: [
                  _fabOpen
                      ? BoxShadow(color: light ? const Color(0x0A0F172A) : c.shadow, blurRadius: 14, offset: const Offset(0, 4))
                      : BoxShadow(color: Color(light ? 0x403B82F6 : 0x663B82F6), blurRadius: light ? 14 : 20, offset: const Offset(0, 5)),
                ],
              ),
              child: Icon(_fabOpen ? LucideIcons.x : LucideIcons.messageSquarePlus, size: 24, color: _fabOpen ? c.textPrimary : Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoriesHeroCard extends StatelessWidget {
  const _StoriesHeroCard({
    required this.light,
    required this.storiesEnabled,
    required this.search,
    required this.markingAll,
    required this.totalUnread,
    required this.vaultUnlocked,
    required this.onSearch,
    required this.onMarkAllRead,
    required this.onLockVault,
  });

  final bool light;
  final bool storiesEnabled;
  final TextEditingController search;
  final bool markingAll;
  final int totalUnread;
  final bool vaultUnlocked;
  final ValueChanged<String> onSearch;
  final VoidCallback onMarkAllRead;
  final VoidCallback onLockVault;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (storiesEnabled && !vaultUnlocked) ...[const StoriesStrip(plain: true), const SizedBox(height: AppSpacing.sm)],
        if (vaultUnlocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Material(
              color: c.primarySoft,
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: onLockVault,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Icon(LucideIcons.lock, size: AppIconSize.sm - 2, color: c.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          t('conversations.lockHidden'),
                          style: TextStyle(color: c.primary, fontWeight: FontWeight.w700, fontSize: AppFontSize.bodySm),
                        ),
                      ),
                      Icon(rtl ? LucideIcons.chevronLeft : LucideIcons.chevronRight, size: AppIconSize.sm - 2, color: c.primary),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Container(
            height: 44,
            padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
            decoration: BoxDecoration(color: light ? const Color(0xFFEFF2F7) : c.bgElevated, borderRadius: BorderRadius.circular(AppRadius.pill)),
            child: Row(
              children: [
                Icon(LucideIcons.search, size: AppIconSize.sm, color: c.textMuted),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: TextField(
                    controller: search,
                    onChanged: onSearch,
                    style: TextStyle(fontSize: AppFontSize.body, color: c.textPrimary),
                    decoration: InputDecoration(
                      hintText: t('conversations.searchRecent'),
                      hintStyle: TextStyle(color: c.textMuted, fontSize: AppFontSize.body),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                    ),
                  ),
                ),
                // Mark all as read.
                Opacity(
                  opacity: markingAll || totalUnread <= 0 ? 0.35 : 1,
                  child: IconButton(
                    onPressed: onMarkAllRead,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(LucideIcons.checkCheck, size: AppIconSize.sm, color: c.primary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MainTabs extends StatelessWidget {
  const _MainTabs({required this.section, required this.pending, required this.onChanged});
  final String section;
  final int pending;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = Theme.of(context).brightness == Brightness.light;
    const ids = ['chats', 'contacts', 'requests'];
    final index = ids.indexOf(section).clamp(0, ids.length - 1);

    Widget tab(String id, IconData icon, String label, [int badge = 0]) {
      final active = section == id;
      final fg = active ? c.primary : c.textMuted;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(id),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: AppIconSize.sm - 2, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppFontSize.bodySm, fontWeight: active ? FontWeight.w700 : FontWeight.w600, color: fg, height: 1.2, leadingDistribution: TextLeadingDistribution.even),
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 5),
                Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  height: 18,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: const Color(0xFFEF4444), borderRadius: BorderRadius.circular(AppRadius.pill)),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: const TextStyle(color: Colors.white, fontSize: AppFontSize.micro, fontWeight: FontWeight.w700, height: 1),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Container(
      height: 46,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.all(AppSpacing.xs),
      decoration: BoxDecoration(color: light ? const Color(0xFFEFF2F7) : c.bgElevated, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: LayoutBuilder(
        builder: (context, box) {
          final tabW = box.maxWidth / ids.length;
          return Stack(
            children: [
              AnimatedPositionedDirectional(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                start: index * tabW,
                width: tabW,
                top: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: light ? Colors.white : c.bgCard,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    boxShadow: const [BoxShadow(color: Color(0x140F172A), blurRadius: 8, offset: Offset(0, 2))],
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  children: [
                    tab('chats', LucideIcons.messageCircle, t('nav.conversations')),
                    tab('contacts', LucideIcons.users, t('nav.contacts')),
                    tab('requests', LucideIcons.userPlus, t('conversations.messageRequestsShort'), pending),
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

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.active, required this.badge, required this.onTap, this.dim = false});
  final String label;
  final bool active;
  final int badge;
  final VoidCallback? onTap;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = Theme.of(context).brightness == Brightness.light;
    return Opacity(
      opacity: dim ? 0.72 : 1,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: active ? c.primary : (light ? const Color(0xFFEFF2F7) : c.bgElevated), borderRadius: BorderRadius.circular(AppRadius.pill)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: AppFontSize.bodySm, fontWeight: active ? FontWeight.w700 : FontWeight.w600, color: active ? Colors.white : c.textSecondary),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 20),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: active ? Colors.white.withValues(alpha: 0.25) : c.primary, borderRadius: BorderRadius.circular(AppRadius.pill)),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: const TextStyle(fontSize: AppFontSize.caption, fontWeight: FontWeight.w700, color: Colors.white, height: 1),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHead extends StatelessWidget {
  const _SectionHead({required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Row(
        children: [
          Icon(icon, size: AppIconSize.xs, color: c.textMuted),
          const SizedBox(width: 6),
          Text(
            title,
            style: TextStyle(fontSize: AppFontSize.bodySm, fontWeight: FontWeight.w700, color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

class ConversationTile extends ConsumerWidget {
  const ConversationTile({super.key, required this.conv, this.active = false, this.pinned = false, this.onOpen});
  final Json conv;
  final bool active;
  final bool pinned;
  final VoidCallback? onOpen;

  void _open(BuildContext context, String location) {
    onOpen?.call();
    context.push(location);
  }

  String _preview() {
    final type = conv.s('lastMessageType');
    final formatted = formatConversationListPreview(conv.s('lastMessagePreview'), type: type);
    if (formatted.isNotEmpty) return formatted;
    return switch (type) {
      'video' => t('conversationChat.videoMessage'),
      'album' => t('conversationChat.albumMessage'),
      'image' => t('conversationChat.replyPreviewImage'),
      'audio' => t('conversationChat.voiceMessage'),
      _ => '—',
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final light = Theme.of(context).brightness == Brightness.light;
    final isGroup = conv.b('isGroup');
    final isSupport = conv.b('isSupport');
    final isOfficial = isOfficialConversation(conv);
    final unread = conv.i('unreadCount');
    final name = isOfficial ? t('conversations.officialName') : (conv.s('partnerName') ?? '—');
    final partnerId = conv.s('partnerId');
    final avatar = (partnerId != null ? ref.watch(avatarOverridesProvider)[partnerId] : null) ?? conv.s('partnerAvatar');
    final hasImage = avatar != null && (avatar.startsWith('http') || avatar.startsWith('/'));
    final hasEmoji = avatar != null && avatar.trim().isNotEmpty && !hasImage;
    const avatarSize = 54.0;

    Widget badge(String label) => Container(
      margin: const EdgeInsetsDirectional.only(start: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: c.primarySoft, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Text(
        label,
        style: TextStyle(fontSize: AppFontSize.micro, fontWeight: FontWeight.w700, color: c.primary),
      ),
    );

    Widget iconAvatar(IconData icon) => Container(
      width: avatarSize,
      height: avatarSize,
      decoration: BoxDecoration(shape: BoxShape.circle, color: c.primarySoft),
      alignment: Alignment.center,
      child: Icon(icon, size: 22, color: c.primary),
    );

    final Widget avatarWidget;
    if (isOfficial && !hasImage && !hasEmoji) {
      avatarWidget = iconAvatar(LucideIcons.megaphone);
    } else if (isSupport && !hasImage && !hasEmoji) {
      avatarWidget = iconAvatar(LucideIcons.headphones);
    } else if (isGroup && !hasImage) {
      avatarWidget = iconAvatar(LucideIcons.users);
    } else {
      avatarWidget = UserAvatar(url: hasImage || hasEmoji ? avatar : null, name: name, size: avatarSize);
    }

    final hasUnread = unread > 0;
    return Material(
      color: active ? c.primarySoft.withValues(alpha: 0.5) : Colors.transparent,
      child: InkWell(
        onTap: () => _open(context, '/conversation/${conv.str('id')}'),
        onLongPress: () => _open(context, '/conversations/${conv.str('id')}/options'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              avatarWidget,
              const SizedBox(width: 14),
              Expanded(
                child: Container(
                  height: 78,
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: light ? const Color(0xFFEEF1F5) : c.border)),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: AppFontSize.titleSm, height: 1.25, fontWeight: FontWeight.w700, color: c.textPrimary),
                                  ),
                                ),
                                if (isSupport || isOfficial) ...[const SizedBox(width: 4), Icon(Icons.verified, size: 15, color: c.primary)],
                                if (isOfficial) badge(t('conversations.officialBadge')) else if (isSupport) badge(t('settings.supportChat')) else if (isGroup) badge(t('groups.groupLabel')),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatChatListTime(conv.date('lastMessageAt')),
                            style: TextStyle(fontSize: AppFontSize.label, height: 1.25, fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w500, color: hasUnread ? c.primary : c.textMuted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _preview(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: AppFontSize.body, height: 1.3, color: hasUnread ? c.textPrimary : c.textMuted, fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w400),
                            ),
                          ),
                          if (pinned && !hasUnread) ...[const SizedBox(width: 6), Icon(LucideIcons.pin, size: AppIconSize.xs, color: c.textMuted)],
                          if (hasUnread) ...[
                            const SizedBox(width: 8),
                            Container(
                              constraints: const BoxConstraints(minWidth: 22),
                              height: 22,
                              padding: const EdgeInsets.symmetric(horizontal: 7),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(AppRadius.pill)),
                              child: Text(
                                unread > 99 ? '99+' : '$unread',
                                style: const TextStyle(color: Colors.white, fontSize: AppFontSize.caption, fontWeight: FontWeight.w700, height: 1),
                              ),
                            ),
                          ],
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
    );
  }
}

class _ListSkeleton extends StatefulWidget {
  const _ListSkeleton();

  @override
  State<_ListSkeleton> createState() => _ListSkeletonState();
}

class _ListSkeletonState extends State<_ListSkeleton> with SingleTickerProviderStateMixin {
  late final _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = Theme.of(context).brightness == Brightness.light;
    final bone = light ? c.bgSecondary : c.bgElevated;
    return FadeTransition(
      opacity: Tween(begin: 0.45, end: 1.0).animate(_ctrl),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 120,
              height: 14,
              margin: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              decoration: BoxDecoration(color: bone, borderRadius: BorderRadius.circular(AppRadius.xs)),
            ),
            for (var i = 0; i < 7; i++)
              SizedBox(
                height: 78,
                child: Row(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(color: bone, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 140,
                            height: 12,
                            decoration: BoxDecoration(color: bone, borderRadius: BorderRadius.circular(AppRadius.xs)),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            width: 200,
                            height: 10,
                            decoration: BoxDecoration(color: bone, borderRadius: BorderRadius.circular(AppRadius.xs)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
