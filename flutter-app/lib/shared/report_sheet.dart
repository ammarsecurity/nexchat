import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/i18n/i18n.dart';
import '../core/network/api_client.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/tokens.dart';
import 'widgets.dart';

const _reasons = ['spam', 'harassment', 'sexual', 'violence', 'fake', 'underage', 'other'];

/// Report a user from anywhere user content is shown (chat, story, profile).
/// Sends to `POST /reports`; the report lands in the admin review queue.
/// Returns true when a report was sent.
Future<bool> showReportSheet(BuildContext context, {required String targetUserId, required String source, String? details}) async {
  final c = context.colors;
  final reason = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: c.bgCard,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: Container(width: 40, height: 4, decoration: BoxDecoration(color: c.border, borderRadius: BorderRadius.circular(AppRadius.pill))),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(t('report.title'), style: TextStyle(fontSize: AppFontSize.title, fontWeight: FontWeight.w700, color: c.textPrimary)),
          const SizedBox(height: AppSpacing.xs),
          Text(t('report.subtitle'), style: TextStyle(fontSize: AppFontSize.bodySm, height: 1.5, color: c.textMuted)),
          const SizedBox(height: AppSpacing.sm),
          for (final r in _reasons)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(t('report.reason_$r'), style: TextStyle(fontSize: AppFontSize.body, fontWeight: FontWeight.w600, color: c.textPrimary)),
              trailing: Icon(Directionality.of(ctx) == TextDirection.rtl ? LucideIcons.chevronLeft : LucideIcons.chevronRight, size: AppIconSize.sm, color: c.textMuted),
              onTap: () => Navigator.pop(ctx, r),
            ),
        ]),
      ),
    ),
  );
  if (reason == null || !context.mounted) return false;
  try {
    await Api.post('/reports', {
      'targetUserId': targetUserId,
      'reason': reason,
      'source': source,
      if (details != null && details.isNotEmpty) 'details': details,
    });
    if (context.mounted) showToast(context, t('report.sent'), success: true);
    return true;
  } catch (e) {
    if (context.mounted) showToast(context, Api.errorMessage(e, t('common.error')), error: true);
    return false;
  }
}

/// Confirm, then block the user via `POST /blocks/{id}`. Returns true when blocked.
Future<bool> confirmAndBlockUser(BuildContext context, {required String userId, required String name}) async {
  final ok = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      title: Text(t('report.blockTitle').replaceAll('{name}', name)),
      content: Text(t('report.blockText')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('common.cancel'))),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(t('report.blockConfirm'), style: TextStyle(color: ctx.colors.danger)),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await Api.post('/blocks/$userId');
    if (context.mounted) showToast(context, t('report.blocked'), success: true);
    return true;
  } catch (e) {
    if (context.mounted) showToast(context, Api.errorMessage(e, t('common.error')), error: true);
    return false;
  }
}
