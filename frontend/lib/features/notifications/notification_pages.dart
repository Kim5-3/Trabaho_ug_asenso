import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;

/// Unread count for the bell. Failures (e.g. offline) just hide the badge.
final unreadCountProvider = FutureProvider<int>((ref) async {
  final body = await ref.read(apiClientProvider).get('/notifications/unread-count') as Json;
  return body['unread'] as int;
});

String timeAgo(String iso) {
  final t = DateTime.parse(iso).toLocal();
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 7) return '${d.inDays} d ago';
  return DateFormat('MMM d, yyyy').format(t);
}

/// App-bar bell with the unread count; refreshes every minute while visible.
class NotificationBell extends ConsumerStatefulWidget {
  const NotificationBell({super.key});
  @override
  ConsumerState<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends ConsumerState<NotificationBell> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => ref.invalidate(unreadCountProvider));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = ref.watch(unreadCountProvider).value ?? 0;
    return IconButton(
      tooltip: n == 0 ? 'Notifications' : 'Notifications ($n unread)',
      onPressed: () => context.go('/app/notifications'),
      icon: Badge(
        isLabelVisible: n > 0,
        label: Text(n > 99 ? '99+' : '$n'),
        child: const Icon(Icons.notifications_outlined),
      ),
    );
  }
}

// ======================================================================= inbox

final _inboxProvider = FutureProvider.autoDispose.family<Json, bool>((ref, unreadOnly) async {
  return await ref.read(apiClientProvider).get('/notifications', query: {'unread': unreadOnly ? 'true' : null, 'pageSize': 50}) as Json;
});

class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});
  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  bool _unreadOnly = false;

  void _refresh() {
    ref.invalidate(_inboxProvider);
    ref.invalidate(unreadCountProvider);
  }

  Future<void> _open(Json n) async {
    if (n['read_at'] == null) {
      try {
        await ref.read(apiClientProvider).post('/notifications/${n['id']}/read');
      } on ApiException {
        // Opening still works if marking read fails.
      }
      _refresh();
    }
    final link = n['link'] as String?;
    if (link != null && link.startsWith('/') && mounted) context.go(link);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_inboxProvider(_unreadOnly));
    final unread = (async.value?['unread'] as int?) ?? 0;
    return AppShell(
      title: 'Notifications',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Notifications', style: Theme.of(context).textTheme.headlineSmall)),
          TextButton.icon(
            onPressed: unread == 0
                ? null
                : () async {
                    await ref.read(apiClientProvider).post('/notifications/read-all');
                    _refresh();
                  },
            icon: const Icon(Icons.done_all),
            label: const Text('Mark all as read'),
          ),
        ]),
        const SizedBox(height: AppSpacing.sm),
        Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SegmentedButton<bool>(
            segments: [
              const ButtonSegment(value: false, label: Text('All')),
              ButtonSegment(value: true, label: Text('Unread ($unread)')),
            ],
            selected: {_unreadOnly},
            onSelectionChanged: (s) => setState(() => _unreadOnly = s.first),
          ),
          TextButton(onPressed: () => context.go('/app/account'), child: const Text('E-mail settings')),
        ]),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_unreadOnly ? 'No unread notifications.' : 'No notifications yet. Updates about your applications, '
                      'referrals and listings will appear here.'),
                ),
              );
            }
            return Card(
              child: Column(children: [
                for (final n in rows) ...[
                  ListTile(
                    onTap: () => _open(n),
                    leading: Icon(n['type'] == 'announcement' ? Icons.campaign_outlined : Icons.notifications_outlined,
                        color: n['read_at'] == null ? AppColors.teal : AppColors.textMuted),
                    title: Text(n['title'], style: TextStyle(fontWeight: n['read_at'] == null ? FontWeight.w700 : FontWeight.w400)),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(n['body']),
                      Text(timeAgo(n['created_at']), style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                    ]),
                    isThreeLine: true,
                    trailing: n['read_at'] == null
                        ? Semantics(
                            label: 'Unread',
                            child: Container(width: 10, height: 10, decoration: const BoxDecoration(color: AppColors.teal, shape: BoxShape.circle)),
                          )
                        : null,
                  ),
                  if (n != rows.last) const Divider(height: 1),
                ],
              ]),
            );
          },
        ),
      ]),
    );
  }
}

// ======================================================================= e-mail setting (account page)

final _settingsProvider = FutureProvider.autoDispose<Json>((ref) async => await ref.read(apiClientProvider).get('/notifications/settings') as Json);

class NotificationSettingsCard extends ConsumerStatefulWidget {
  const NotificationSettingsCard({super.key});
  @override
  ConsumerState<NotificationSettingsCard> createState() => _NotificationSettingsCardState();
}

class _NotificationSettingsCardState extends ConsumerState<NotificationSettingsCard> {
  bool _busy = false;
  String? _error;

  Future<void> _set(bool v) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiClientProvider).put('/notifications/settings', {'emailEnabled': v});
      ref.invalidate(_settingsProvider);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(_settingsProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Notifications', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.sm),
          const Text('Updates always appear under the bell icon in the app.', style: TextStyle(color: AppColors.textMuted)),
          if (_error != null) ...[const SizedBox(height: AppSpacing.sm), MessageBanner.error(_error!)],
          s.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (v) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Also send me an e-mail copy'),
                subtitle: const Text('Only for new, unread notifications. You can turn this off at any time.'),
                value: v['emailEnabled'] == true,
                onChanged: _busy ? null : _set,
              ),
              if (v['emailAvailable'] != true)
                const MessageBanner.info('E-mail sending is not set up on this server yet, so no e-mails are sent for now. '
                    'Your choice is saved and will apply once it is.'),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ======================================================================= announcements (PESO)

const audienceLabels = {
  'all': 'Everyone with an account',
  'residents': 'Residents',
  'employers': 'Employers',
  'training_providers': 'Training providers',
  'staff': 'PESO and barangay staff',
};

final _announcementsProvider = FutureProvider.autoDispose<Json>(
    (ref) async => await ref.read(apiClientProvider).get('/notifications/announcements', query: {'pageSize': 50}) as Json);

class AnnouncementsPage extends ConsumerWidget {
  const AnnouncementsPage({super.key});

  Future<void> _compose(BuildContext context, WidgetRef ref) async {
    final api = ref.read(apiClientProvider);
    final title = TextEditingController(), body = TextEditingController(), link = TextEditingController();
    String audience = 'residents';
    int? barangayId;
    int? recipients;
    String? countedKey;
    var countFailed = false;
    var confirmed = false;
    Future<void> count(StateSetter setState, String key) async {
      try {
        final r = await api.get('/notifications/announcements/recipients', query: {'audience': audience, 'barangayId': barangayId}) as Json;
        if (key == countedKey) setState(() => recipients = r['recipients'] as int);
      } on ApiException {
        if (key == countedKey) setState(() => countFailed = true);
      }
    }

    final barangays = await ref.read(barangaysProvider.future);
    if (!context.mounted) return;
    final ok = await FormDialog.show(
      context,
      title: 'New announcement',
      submitLabel: 'Send',
      onSubmit: () async {
        if (!confirmed) throw ApiException(400, 'CONFIRM', 'Tick the box to confirm who will receive it');
        await api.post('/notifications/announcements', {
          'title': title.text.trim(),
          'body': body.text.trim(),
          'link': link.text.trim().isEmpty ? null : link.text.trim(),
          'audience': audience,
          'barangayId': barangayId,
        });
      },
      builder: (context, setState) {
        final key = '$audience-$barangayId';
        if (countedKey != key) {
          countedKey = key;
          countFailed = false;
          count(setState, key);
        }
        return [
          TextFormField(controller: title, maxLength: 200, decoration: const InputDecoration(labelText: 'Title'),
              validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
          formGap,
          TextFormField(controller: body, maxLines: 4, maxLength: 2000, decoration: const InputDecoration(labelText: 'Message'),
              validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
          formGap,
          TextFormField(
            controller: link,
            decoration: const InputDecoration(labelText: 'Link to a page of this site (optional)', helperText: 'e.g. /jobs or /training. Outside websites are not allowed.'),
            validator: (s) => (s ?? '').trim().isEmpty || RegExp(r'^/(?!/)').hasMatch(s!.trim()) ? null : 'Start with "/" (a page of this site)',
          ),
          formGap,
          SelectField<String>(
            label: 'Send to',
            value: audience,
            required: true,
            options: audienceLabels,
            onChanged: (v) => setState(() {
              audience = v ?? 'residents';
              if (audience != 'residents') barangayId = null;
              recipients = null;
              confirmed = false;
            }),
          ),
          if (audience == 'residents') ...[
            formGap,
            SelectField<int>(
              label: 'Barangay (optional: all barangays if empty)',
              value: barangayId,
              options: {for (final b in barangays) b.id: b.name},
              onChanged: (v) => setState(() {
                barangayId = v;
                recipients = null;
                confirmed = false;
              }),
            ),
          ],
          formGap,
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: confirmed,
            onChanged: recipients == null ? null : (v) => setState(() => confirmed = v ?? false),
            title: Text(countFailed ? 'Could not count the recipients — try again' : recipients == null ? 'Counting recipients…' : 'Send to $recipients account${recipients == 1 ? '' : 's'}'),
            subtitle: const Text('Announcements cannot be recalled once sent.'),
          ),
        ];
      },
    );
    if (ok == true) ref.invalidate(_announcementsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_announcementsProvider);
    return AppShell(
      title: 'Announcements',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Announcements', style: Theme.of(context).textTheme.headlineSmall)),
          FilledButton.icon(onPressed: () => _compose(context, ref), icon: const Icon(Icons.campaign_outlined), label: const Text('New announcement')),
        ]),
        const SizedBox(height: 4),
        const Text('Announcements appear in recipients\' notifications (and by e-mail for those who turned it on). Every announcement is recorded.',
            style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No announcements sent yet.')));
            return Column(children: [
              for (final a in rows)
                Card(
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: ListTile(
                    title: Text(a['title']),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(a['body']),
                      Text([
                        labelOf(audienceLabels, a['audience']),
                        if (a['barangay_name'] != null) 'Barangay ${a['barangay_name']}',
                        '${a['read_count']} of ${a['recipient_count']} read',
                        if (a['link'] != null) 'link ${a['link']}',
                        '${a['created_by_name'] ?? 'Former staff'} · ${DateFormat('MMM d, yyyy h:mm a').format(DateTime.parse(a['created_at']).toLocal())}',
                      ].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                    ]),
                    isThreeLine: true,
                  ),
                ),
            ]);
          },
        ),
      ]),
    );
  }
}
