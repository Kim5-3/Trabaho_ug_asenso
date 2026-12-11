import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

const roleLabels = {
  'resident': 'Resident',
  'employer': 'Employer',
  'training_provider': 'Training provider',
  'peso_officer': 'PESO officer',
  'barangay_staff': 'Barangay personnel',
  'super_admin': 'Administrator',
};
const staffRoleLabels = {'peso_officer': 'PESO officer', 'barangay_staff': 'Barangay personnel', 'super_admin': 'Administrator'};
const userStatusLabels = {'active': 'Active', 'suspended': 'Suspended', 'deactivated': 'Deactivated', 'pending': 'Pending'};

final _when = DateFormat('d MMM yyyy, h:mm a');
String fmtWhen(Object? iso) => iso == null ? '—' : _when.format(DateTime.parse(iso as String).toLocal());

/// Previous / next page row.
class PageNav extends StatelessWidget {
  const PageNav({super.key, required this.page, required this.pageSize, required this.total, required this.onPage});
  final int page, pageSize, total;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final pages = total == 0 ? 1 : (total / pageSize).ceil();
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Text(
            '$total in all · page $page of $pages',
            textAlign: TextAlign.end,
            style: const TextStyle(color: AppColors.textMuted),
          ),
        ),
        IconButton(tooltip: 'Previous page', onPressed: page > 1 ? () => onPage(page - 1) : null, icon: const Icon(Icons.chevron_left)),
        IconButton(tooltip: 'Next page', onPressed: page < pages ? () => onPage(page + 1) : null, icon: const Icon(Icons.chevron_right)),
      ],
    );
  }
}

Widget _statusChip(String status) {
  final color = switch (status) {
    'active' => AppColors.success,
    'suspended' => const Color(0xFF8A5300),
    _ => AppColors.textMuted,
  };
  return Chip(
    label: Text(userStatusLabels[status] ?? status),
    labelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
    side: BorderSide(color: color),
    visualDensity: VisualDensity.compact,
  );
}

// ============================================================ users

typedef UserQuery = ({String q, String? role, String? status, int page});

final _usersProvider = FutureProvider.autoDispose.family<Json, UserQuery>((ref, q) async {
  return await ref.read(apiClientProvider).get('/admin/users', query: {'q': q.q, 'role': q.role, 'status': q.status, 'page': q.page, 'pageSize': 25}) as Json;
});

class AdminUsersPage extends ConsumerStatefulWidget {
  const AdminUsersPage({super.key});
  @override
  ConsumerState<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends ConsumerState<AdminUsersPage> {
  final _search = TextEditingController();
  UserQuery _q = (q: '', role: null, status: null, page: 1);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_usersProvider(_q));
    final counts = (async.value?['countsByRole'] as Json?) ?? const {};
    return AppShell(
      title: 'Users',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Users and staff accounts', style: Theme.of(context).textTheme.headlineSmall)),
              FilledButton.icon(
                onPressed: () async {
                  final created = await showNewStaffDialog(context, ref);
                  if (created != null && context.mounted) {
                    ref.invalidate(_usersProvider);
                    await showSetupLinkDialog(context, created, purpose: 'setup');
                    if (context.mounted) context.go('/app/admin/users/${created['id']}');
                  }
                },
                icon: const Icon(Icons.person_add_alt_1_outlined),
                label: const Text('New staff account'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Residents, employers and training providers register themselves. PESO, barangay and administrator accounts are created here.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (s) => setState(() => _q = (q: s.trim(), role: _q.role, status: _q.status, page: 1)),
                  decoration: const InputDecoration(labelText: 'Name or e-mail', prefixIcon: Icon(Icons.search)),
                ),
              ),
              SizedBox(
                width: 230,
                child: SelectField<String>(
                  emptyLabel: 'Any',
                  label: 'Role',
                  value: _q.role,
                  options: {for (final e in roleLabels.entries) e.key: counts[e.key] == null ? e.value : '${e.value} (${counts[e.key]})'},
                  onChanged: (v) => setState(() => _q = (q: _q.q, role: v, status: _q.status, page: 1)),
                ),
              ),
              SizedBox(
                width: 180,
                child: SelectField<String>(
                  emptyLabel: 'Any',
                  label: 'Status',
                  value: _q.status,
                  options: userStatusLabels,
                  onChanged: (v) => setState(() => _q = (q: _q.q, role: _q.role, status: v, page: 1)),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          async.when(
            loading: () => const SkeletonList(),
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (body) {
              final rows = (body['data'] as List).cast<Json>();
              if (rows.isEmpty) return const MessageBanner.info('No accounts match.');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Column(
                      children: [
                        for (final u in rows)
                          ListTile(
                            onTap: () => context.go('/app/admin/users/${u['id']}'),
                            leading: CircleAvatar(child: Text((u['display_name'] as String).characters.first.toUpperCase())),
                            title: Text(u['display_name'] as String),
                            subtitle: Text(
                              [
                                u['email'] ?? (u['staff_managed'] == true ? 'No e-mail (staff-managed)' : 'No e-mail'),
                                roleLabels[u['role']] ?? u['role'],
                                if ((u['barangays'] as List).isNotEmpty) (u['barangays'] as List).join(', '),
                                if (u['data_origin'] != 'live') '${u['data_origin']} record',
                                'last sign-in ${u['last_login_at'] == null ? 'never' : fmtWhen(u['last_login_at'])}',
                              ].join(' · '),
                            ),
                            trailing: _statusChip(u['status'] as String),
                          ),
                      ],
                    ),
                  ),
                  PageNav(
                    page: body['page'] as int,
                    pageSize: body['pageSize'] as int,
                    total: body['total'] as int,
                    onPage: (p) => setState(() => _q = (q: _q.q, role: _q.role, status: _q.status, page: p)),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

Future<Json?> showNewStaffDialog(BuildContext context, WidgetRef ref) async {
  final email = TextEditingController(), name = TextEditingController();
  String? role = 'barangay_staff';
  final brgys = <int>{};
  final barangays = await ref.read(barangaysProvider.future);
  Json? created;
  if (!context.mounted) return null;
  await FormDialog.show(
    context,
    title: 'New staff account',
    submitLabel: 'Create account',
    builder: (context, setState) => [
      const Text('The person chooses their own password with a one-time link (valid 72 hours). You will see the link next.'),
      formGap,
      TextFormField(
        controller: name,
        decoration: const InputDecoration(labelText: 'Full name'),
        validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
      ),
      formGap,
      TextFormField(
        controller: email,
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(labelText: 'Official e-mail'),
        validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'Enter a valid e-mail address',
      ),
      formGap,
      SelectField<String>(label: 'Role', value: role, options: staffRoleLabels, required: true, onChanged: (v) => setState(() => role = v)),
      if (role == 'barangay_staff') ...[
        formGap,
        const Text('Assigned barangays (they see residents and figures of these barangays only)'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final b in barangays)
              FilterChip(label: Text(b.name), selected: brgys.contains(b.id), onSelected: (on) => setState(() => on ? brgys.add(b.id) : brgys.remove(b.id))),
          ],
        ),
      ],
    ],
    onSubmit: () async {
      if (role == null) throw ApiException(422, 'MISSING', 'Choose a role');
      created = await ref.read(apiClientProvider).post('/admin/users', {
        'email': email.text.trim(),
        'displayName': name.text.trim(),
        'role': role,
        if (role == 'barangay_staff') 'barangayIds': brgys.toList(),
      }) as Json;
    },
  );
  return created;
}

/// Shows a one-time password link once, with copy, and says whether it was also e-mailed.
Future<void> showSetupLinkDialog(BuildContext context, Json r, {required String purpose}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => AlertDialog(
    title: Text(switch (purpose) {
      'setup' => 'Account created',
      'resident' => 'Online access link',
      'staff' => 'Staff account created',
      _ => 'Password link issued',
    }),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            r['emailStatus'] == 'sent'
                ? 'The link below was also e-mailed to the person.'
                : 'E-mail is not set up, so nothing was sent. Give this link to the person yourself, through an official channel.',
          ),
          if (purpose == 'staff') ...[
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'The staff member must open it and choose their own password. Do not choose it for them '
              'and do not keep the link.',
            ),
          ],
          if (purpose == 'resident') ...[
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'The resident must open it and choose the password themselves. Do not choose it for them '
              'and do not keep the link.',
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Text('It works once and expires in ${r['expiresInHours']} hours. It is shown only now.', style: const TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: AppSpacing.md),
          SelectableText(r['setupLink'] as String, style: const TextStyle(fontFamily: 'monospace')),
        ],
      ),
    ),
    actions: [
      TextButton.icon(
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: r['setupLink'] as String));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied')));
        },
        icon: const Icon(Icons.copy),
        label: const Text('Copy link'),
      ),
      FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
    ],
  ),
);

final _userProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  return await ref.read(apiClientProvider).get('/admin/users/$id') as Json;
});

class AdminUserDetailPage extends ConsumerWidget {
  const AdminUserDetailPage({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_userProvider(userId));
    final me = ref.watch(authControllerProvider).user;
    return AppShell(
      title: 'User',
      child: async.when(
        loading: () => const SkeletonList(),
        error: (e, _) => MessageBanner.error(e.toString()),
        data: (u) {
          final self = me?.id == u['id'];
          final staff = staffRoleLabels.containsKey(u['role']);
          final api = ref.read(apiClientProvider);
          void reload() => ref.invalidate(_userProvider(userId));
          final t = Theme.of(context).textTheme;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: () => context.go('/app/admin/users'), icon: const Icon(Icons.arrow_back), label: const Text('All users')),
              ),
              Row(
                children: [
                  Expanded(child: Text(u['display_name'] as String, style: t.headlineSmall)),
                  _statusChip(u['status'] as String),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (self) ...[
                const MessageBanner.info('This is your own account. Another administrator must change its role or status.'),
                const SizedBox(height: AppSpacing.md),
              ],
              SectionCard(
                title: 'Account',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv('E-mail', u['email'] ?? 'None'),
                    if (u['staff_managed'] == true) _kv('Managed by', "Barangay / PESO staff (registered on the resident's behalf; cannot sign in)"),
                    if (u['privacy_consent_method'] != null)
                      _kv('Consent given', switch (u['privacy_consent_method']) {
                        'online' => 'Online, at registration',
                        'in_person' => 'In person, to staff',
                        'paper_form' => 'Signed paper form',
                        final m => '$m',
                      }),
                    _kv('Role', roleLabels[u['role']] ?? u['role']),
                    _kv('Record', u['data_origin'] == 'live' ? 'Live' : '${u['data_origin']} (excluded from statistics)'),
                    _kv('Created', fmtWhen(u['created_at'])),
                    _kv('Last sign-in', u['last_login_at'] == null ? 'Never' : fmtWhen(u['last_login_at'])),
                    _kv('E-mail verified', u['email_verified_at'] == null ? 'No' : fmtWhen(u['email_verified_at'])),
                    _kv(
                      'Privacy consent',
                      u['privacy_consent_at'] == null ? '—' : '${fmtWhen(u['privacy_consent_at'])} (notice ${u['privacy_consent_version']})',
                    ),
                    _kv('Signed-in sessions', '${u['active_sessions']}'),
                    if (u['locked_until'] != null && DateTime.parse(u['locked_until'] as String).isAfter(DateTime.now()))
                      _kv('Locked', 'until ${fmtWhen(u['locked_until'])} after failed sign-ins'),
                  ],
                ),
              ),
              if (!self) ...[
                const SizedBox(height: AppSpacing.md),
                SectionCard(
                  title: 'Actions',
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (u['status'] == 'active')
                        OutlinedButton.icon(
                          onPressed: () => _statusDialog(context, ref, userId, 'suspended', reload),
                          icon: const Icon(Icons.pause_circle_outline),
                          label: const Text('Suspend'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: () => _statusDialog(context, ref, userId, 'active', reload),
                          icon: const Icon(Icons.play_circle_outline),
                          label: const Text('Reactivate'),
                        ),
                      if (u['status'] != 'deactivated')
                        OutlinedButton.icon(
                          onPressed: () => _statusDialog(context, ref, userId, 'deactivated', reload),
                          icon: const Icon(Icons.block),
                          label: const Text('Deactivate'),
                        ),
                      if (staff)
                        OutlinedButton.icon(
                          onPressed: () => _roleDialog(context, ref, userId, u['role'] as String, reload),
                          icon: const Icon(Icons.badge_outlined),
                          label: const Text('Change role'),
                        ),
                      if (u['email'] != null)
                        OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              final r = await api.post('/admin/users/$userId/reset-link') as Json;
                              if (context.mounted) await showSetupLinkDialog(context, r, purpose: 'reset');
                            } on ApiException catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                            }
                          },
                          icon: const Icon(Icons.key_outlined),
                          label: const Text('Password link'),
                        ),
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                        onPressed: () async {
                          final done = await _eraseDialog(context, ref, userId, u['display_name'] as String);
                          if (done == true && context.mounted) {
                            ref.invalidate(_usersProvider);
                            context.go('/app/admin/users');
                          }
                        },
                        icon: const Icon(Icons.delete_forever_outlined),
                        label: const Text('Erase account'),
                      ),
                    ],
                  ),
                ),
              ],
              if (u['role'] == 'barangay_staff') ...[
                const SizedBox(height: AppSpacing.md),
                _AssignmentsCard(userId: userId, assigned: (u['barangays'] as List).cast<Json>(), onSaved: reload),
              ],
              const SizedBox(height: AppSpacing.md),
              SectionCard(
                title: 'Recent activity',
                child: (u['recentActivity'] as List).isEmpty
                    ? const Text('Nothing recorded yet.', style: TextStyle(color: AppColors.textMuted))
                    : Column(
                        children: [
                          for (final a in (u['recentActivity'] as List).cast<Json>())
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(a['by_this_user'] == true ? Icons.person_outline : Icons.admin_panel_settings_outlined, size: 20),
                              title: Text(a['action'] as String),
                              subtitle: Text('${fmtWhen(a['created_at'])}${a['by_this_user'] == true ? ' · by this user' : ' · on this account'}'),
                            ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(onPressed: () => context.go('/app/admin/audit?entityId=$userId'), child: const Text('Open in audit log')),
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

/// Label and value side by side; stacked on narrow screens so long values (e-mails, JSON) keep their width.
Widget _kv(String k, Object? v) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: LayoutBuilder(
    builder: (context, c) {
      final label = Text(k, style: const TextStyle(color: AppColors.textMuted));
      final value = SelectableText('${v ?? '—'}');
      if (c.maxWidth < 480) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, value]);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 160, child: label),
          Expanded(child: value),
        ],
      );
    },
  ),
);

Future<void> _statusDialog(BuildContext context, WidgetRef ref, String id, String status, VoidCallback reload) async {
  final reason = TextEditingController();
  final (title, note) = switch (status) {
    'suspended' => ('Suspend account', 'The person is signed out at once and cannot sign in until reactivated.'),
    'deactivated' => ('Deactivate account', 'For people who have left. They are signed out and cannot sign in. Their records stay.'),
    _ => ('Reactivate account', 'The person can sign in again.'),
  };
  final ok = await FormDialog.show(
    context,
    title: title,
    submitLabel: title.split(' ').first,
    builder: (_, _) => [
      Text(note),
      formGap,
      TextFormField(
        controller: reason,
        maxLength: 300,
        decoration: const InputDecoration(labelText: 'Reason (kept in the audit log)'),
      ),
    ],
    onSubmit: () async {
      await ref.read(apiClientProvider).patch('/admin/users/$id/status', {'status': status, 'reason': reason.text.trim()});
    },
  );
  if (ok == true) reload();
}

Future<void> _roleDialog(BuildContext context, WidgetRef ref, String id, String current, VoidCallback reload) async {
  String? role = current;
  final reason = TextEditingController();
  final ok = await FormDialog.show(
    context,
    title: 'Change role',
    builder: (_, setState) => [
      const Text(
        'The person is signed out and gets the new role\'s access at the next sign-in. Barangay assignments are removed '
        'when the new role is not barangay personnel.',
      ),
      formGap,
      SelectField<String>(label: 'Role', value: role, options: staffRoleLabels, required: true, onChanged: (v) => setState(() => role = v)),
      formGap,
      TextFormField(
        controller: reason,
        maxLength: 300,
        decoration: const InputDecoration(labelText: 'Reason (kept in the audit log)'),
      ),
    ],
    onSubmit: () async {
      await ref.read(apiClientProvider).patch('/admin/users/$id/role', {'role': role, 'reason': reason.text.trim()});
    },
  );
  if (ok == true) reload();
}

Future<bool?> _eraseDialog(BuildContext context, WidgetRef ref, String id, String name) {
  final reason = TextEditingController(), confirm = TextEditingController();
  return FormDialog.show(
    context,
    title: 'Erase $name',
    submitLabel: 'Erase permanently',
    builder: (_, _) => [
      const Text(
        'This cannot be undone. Their name, contact details, profile, skills, uploaded files and notes are deleted; '
        'open applications and referrals are withdrawn. Anonymous facts (e.g. that a resident of their barangay was hired) stay '
        'for statistics, and the audit log keeps who erased the account and why.',
      ),
      formGap,
      TextFormField(
        controller: reason,
        maxLength: 300,
        decoration: const InputDecoration(labelText: 'Reason (e.g. written request received on …)'),
        validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
      ),
      TextFormField(
        controller: confirm,
        decoration: const InputDecoration(labelText: 'Type ERASE to confirm'),
        validator: (v) => v == 'ERASE' ? null : 'Type ERASE',
      ),
    ],
    onSubmit: () async {
      await ref.read(apiClientProvider).post('/admin/users/$id/erase', {'reason': reason.text.trim(), 'confirm': confirm.text});
    },
  );
}

class _AssignmentsCard extends ConsumerStatefulWidget {
  const _AssignmentsCard({required this.userId, required this.assigned, required this.onSaved});
  final String userId;
  final List<Json> assigned;
  final VoidCallback onSaved;
  @override
  ConsumerState<_AssignmentsCard> createState() => _AssignmentsCardState();
}

class _AssignmentsCardState extends ConsumerState<_AssignmentsCard> {
  late Set<int> _ids = {for (final b in widget.assigned) b['id'] as int};
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final barangays = ref.watch(barangaysProvider).value ?? const <RefItem>[];
    final saved = {for (final b in widget.assigned) b['id'] as int};
    final changed = saved.length != _ids.length || !saved.containsAll(_ids);
    return SectionCard(
      title: 'Assigned barangays',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Barangay personnel see residents, referrals and figures of these barangays only.', style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: AppSpacing.sm),
          if (_ids.isEmpty) ...[const MessageBanner.info('No barangay assigned: this person sees no residents yet.'), const SizedBox(height: AppSpacing.sm)],
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final b in barangays)
                FilterChip(
                  label: Text(b.name),
                  selected: _ids.contains(b.id),
                  onSelected: (on) => setState(() => _ids = on ? {..._ids, b.id} : ({..._ids}..remove(b.id))),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: !changed || _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await ref.read(apiClientProvider).put('/admin/users/${widget.userId}/barangays', {'barangayIds': _ids.toList()});
                        widget.onSaved();
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Assignments saved')));
                      } on ApiException catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: const Text('Save assignments'),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================ audit log

typedef AuditQuery = ({int days, String? action, String actor, String entityId, int page});

String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

final _auditProvider = FutureProvider.autoDispose.family<Json, AuditQuery>((ref, q) async {
  final today = DateTime.now();
  return await ref
          .read(apiClientProvider)
          .get(
            '/admin/audit',
            query: {
              'from': _iso(today.subtract(Duration(days: q.days - 1))),
              'to': _iso(today),
              'action': q.action,
              'actor': q.actor,
              'entityId': q.entityId,
              'page': q.page,
              'pageSize': 50,
            },
          )
      as Json;
});

final _auditActionsProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  return ((await ref.read(apiClientProvider).get('/admin/audit/actions') as Json)['data'] as List).cast<Json>();
});

class AuditLogPage extends ConsumerStatefulWidget {
  const AuditLogPage({super.key, this.entityId});
  final String? entityId;
  @override
  ConsumerState<AuditLogPage> createState() => _AuditLogPageState();
}

class _AuditLogPageState extends ConsumerState<AuditLogPage> {
  late final _actor = TextEditingController();
  late final _entity = TextEditingController(text: widget.entityId ?? '');
  late AuditQuery _q = (days: widget.entityId == null ? 7 : 365, action: null, actor: '', entityId: widget.entityId ?? '', page: 1);

  @override
  void dispose() {
    _actor.dispose();
    _entity.dispose();
    super.dispose();
  }

  void _set({int? days, String? action, bool clearAction = false, String? actor, String? entityId, int page = 1}) => setState(
    () => _q = (
      days: days ?? _q.days,
      action: clearAction ? null : (action ?? _q.action),
      actor: actor ?? _q.actor,
      entityId: entityId ?? _q.entityId,
      page: page,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_auditProvider(_q));
    final actions = ref.watch(_auditActionsProvider).value ?? const <Json>[];
    return AppShell(
      title: 'Audit log',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Audit log',
            subtitle:
                'Who did what and when: sign-ins, approvals, access to resident records, exports and account changes. '
                'Entries cannot be edited or deleted here.',
          ),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 1, label: Text('Today')),
                  ButtonSegment(value: 7, label: Text('7 days')),
                  ButtonSegment(value: 30, label: Text('30 days')),
                  ButtonSegment(value: 365, label: Text('12 months')),
                ],
                selected: {_q.days},
                onSelectionChanged: (s) => _set(days: s.first),
              ),
              SizedBox(
                width: 260,
                child: SelectField<String>(
                  emptyLabel: 'Any',
                  label: 'Action',
                  value: _q.action,
                  options: {for (final a in actions) a['action'] as String: '${a['action']} (${a['n']})'},
                  onChanged: (v) => v == null ? _set(clearAction: true) : _set(action: v),
                ),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  controller: _actor,
                  onSubmitted: (s) => _set(actor: s.trim()),
                  decoration: const InputDecoration(labelText: 'Done by (name or e-mail)', prefixIcon: Icon(Icons.search)),
                ),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  controller: _entity,
                  onSubmitted: (s) => _set(entityId: s.trim()),
                  decoration: const InputDecoration(labelText: 'Record id'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          async.when(
            loading: () => const SkeletonList(),
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (body) {
              final rows = (body['data'] as List).cast<Json>();
              if (rows.isEmpty) return const MessageBanner.info('No entries for these filters.');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Column(children: [for (final a in rows) _AuditEntry(a: a)]),
                  ),
                  PageNav(
                    page: body['page'] as int,
                    pageSize: body['pageSize'] as int,
                    total: body['total'] as int,
                    onPage: (p) => _set(page: p),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AuditEntry extends StatelessWidget {
  const _AuditEntry({required this.a});
  final Json a;

  @override
  Widget build(BuildContext context) {
    final who = a['actor_user_id'] == null
        ? 'System / not signed in'
        : a['actor_erased'] == true
        ? 'Erased account'
        : '${a['actor_name']} (${roleLabels[a['actor_role']] ?? a['actor_role']})';
    final details = a['details'] as Map? ?? const {};
    return ExpansionTile(
      title: Text(a['action'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text('${fmtWhen(a['created_at'])} · $who${a['entity_type'] == null ? '' : ' · ${a['entity_type']} ${a['entity_id'] ?? ''}'}'),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (a['actor_email'] != null && a['actor_erased'] != true) _kv('E-mail', a['actor_email']),
        _kv('IP address', a['ip']),
        _kv('Browser', a['user_agent']),
        if (details.isNotEmpty) _kv('Details', const JsonEncoder.withIndent('  ').convert(details)),
      ],
    );
  }
}

// ============================================================ settings

final _settingsProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  return ((await ref.read(apiClientProvider).get('/admin/settings') as Json)['data'] as List).cast<Json>();
});

class SystemSettingsPage extends ConsumerWidget {
  const SystemSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_settingsProvider);
    return AppShell(
      title: 'System settings',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'System settings',
            subtitle: 'Every change is recorded in the audit log with the old and new value. Matching weights are on the Matching settings page.',
          ),
          async.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (list) => Column(
              children: [
                for (final s in list)
                  Card(
                    child: ListTile(
                      title: Text(s['label'] as String),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          Text('${s['value']}', style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 4),
                          Text(s['help'] as String),
                          Text(
                            'Last changed ${fmtWhen(s['updated_at'])}${s['updated_by_name'] == null ? '' : ' by ${s['updated_by_name']}'}',
                            style: const TextStyle(color: AppColors.textMuted),
                          ),
                        ],
                      ),
                      trailing: IconButton(
                        tooltip: 'Edit ${s['label']}',
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () async {
                          if (await _editSetting(context, ref, s) == true) ref.invalidate(_settingsProvider);
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool?> _editSetting(BuildContext context, WidgetRef ref, Json s) {
  final isInt = s['type'] == 'int';
  final c = TextEditingController(text: '${s['value']}');
  return FormDialog.show(
    context,
    title: s['label'] as String,
    builder: (_, _) => [
      Text(s['help'] as String),
      formGap,
      TextFormField(
        controller: c,
        keyboardType: isInt ? TextInputType.number : TextInputType.text,
        decoration: InputDecoration(labelText: isInt ? 'Value (${s['min']}–${s['max']})' : 'Value'),
        validator: (v) {
          if (!isInt) return (v ?? '').trim().isEmpty ? 'Required' : null;
          final n = int.tryParse(v ?? '');
          return n == null || n < (s['min'] as int) || n > (s['max'] as int) ? 'Whole number from ${s['min']} to ${s['max']}' : null;
        },
      ),
    ],
    onSubmit: () async {
      await ref.read(apiClientProvider).put('/admin/settings/${s['key']}', {'value': isInt ? int.parse(c.text) : c.text.trim()});
    },
  );
}

// ============================================================ own account erasure

/// "Delete my account" for residents, employers and training providers (RA 10173).
class DeleteAccountCard extends ConsumerWidget {
  const DeleteAccountCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Delete my account', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Removes your name, contact details, profile, skills, uploaded files and notes, and withdraws your open applications '
            'and referrals. Anonymous facts PESO needs for statistics (for example that someone from your barangay was hired) are kept '
            'without your name. This cannot be undone.',
          ),
          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
            onPressed: () => _confirmDelete(context, ref),
            icon: const Icon(Icons.delete_forever_outlined),
            label: const Text('Delete my account'),
          ),
        ],
      ),
    ),
  );

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final password = TextEditingController(), confirm = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Delete my account',
      submitLabel: 'Delete permanently',
      builder: (_, _) => [
        const Text('Enter your password and type DELETE to confirm.'),
        formGap,
        TextFormField(
          controller: password,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password'),
          validator: (v) => (v ?? '').isEmpty ? 'Required' : null,
        ),
        formGap,
        TextFormField(
          controller: confirm,
          decoration: const InputDecoration(labelText: 'Type DELETE'),
          validator: (v) => v == 'DELETE' ? null : 'Type DELETE',
        ),
      ],
      onSubmit: () async {
        await ref.read(apiClientProvider).post('/auth/delete-account', {'password': password.text, 'confirm': confirm.text});
      },
    );
    if (ok == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your account was deleted.')));
      await ref.read(authControllerProvider.notifier).logout();
      if (context.mounted) context.go('/');
    }
  }
}
