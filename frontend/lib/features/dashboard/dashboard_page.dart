import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import '../jobs/job_widgets.dart' show applicationStatusLabels, vacancyStatusLabels, deadlineText, OrgInitials;
import '../livelihood/livelihood_shared.dart' show livelihoodStatusLabels;
import '../profile/profile_controller.dart';
import '../profile/profile_sections.dart';
import '../training/training_shared.dart' show enrollmentStatusLabels, slotsText;
import 'app_shell.dart';

// Every figure on these dashboards comes from the API for the signed-in account; nothing is estimated.

typedef _Req = (String, Map<String, Object?>);

final _get = FutureProvider.autoDispose.family<Json, _Req>(
  (ref, a) async => await ref.read(apiClientProvider).get(a.$1, query: a.$2) as Json,
);

List<Json> _rows(Json? body) => ((body?['data'] as List?) ?? const []).cast<Json>();
int _count(List<Json> rows, bool Function(String? s) test) => rows.where((r) => test(r['status'] as String?)).length;
String _fmt(num? n) => n == null ? '–' : NumberFormat.decimalPattern('en_PH').format(n);

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    if (user == null) return const SizedBox.shrink();
    final office = user.can('analytics.view_citywide') || user.can('analytics.view_barangay');

    return AppShell(
      title: 'Dashboard',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Welcome(user: user),
        const SizedBox(height: AppSpacing.lg),
        if (!user.emailVerified) ...[const _VerifyEmailCard(), const SizedBox(height: AppSpacing.lg)],
        switch (user.role) {
          'resident' => const _ResidentDashboard(),
          'employer' => const _EmployerDashboard(),
          'training_provider' => const _ProviderDashboard(),
          _ when office => _OfficeDashboard(user: user),
          _ => _Shortcuts(user: user),
        },
      ]),
    );
  }
}

/// Greeting band: who is signed in, today's date, and the one or two things they most often do next.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.user});
  final SessionUser user;

  @override
  Widget build(BuildContext context) {
    final h = DateTime.now().hour;
    final greeting = h < 12 ? 'Good morning' : (h < 18 ? 'Good afternoon' : 'Good evening');
    final first = user.displayName.split(' ').first;
    final actions = switch (user.role) {
      'resident' => [('Find jobs', Icons.search, '/jobs'), ('Update my profile', Icons.badge_outlined, '/app/profile')],
      'employer' => [('Manage vacancies', Icons.work_outline, '/app/vacancies'), ('My business', Icons.storefront_outlined, '/app/business')],
      'training_provider' => [('Manage programmes', Icons.school_outlined, '/app/programs'), ('My institution', Icons.account_balance_outlined, '/app/institution')],
      _ => [
          if (user.can('referrals.create') || user.can('referrals.manage')) ('Referrals', Icons.assignment_ind_outlined, '/app/referrals'),
          if (user.can('resident.read_scoped')) ('Residents', Icons.groups_outlined, '/app/residents'),
        ],
    };
    final phone = MediaQuery.sizeOf(context).width < 600;
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$greeting, $first', style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: Colors.white, fontSize: phone ? 24 : 28)),
      const SizedBox(height: 6),
      Text('${user.roleLabel} · ${DateFormat('EEEE, MMMM d, yyyy').format(DateTime.now())}', style: const TextStyle(color: Color(0xD9FFFFFF))),
    ]);
    final buttons = Wrap(spacing: 10, runSpacing: 10, children: [
      for (final (i, (label, icon, route)) in actions.indexed)
        i == 0
            ? FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.gold, foregroundColor: AppColors.navyDark),
                onPressed: () => context.go(route),
                icon: Icon(icon, size: 18),
                label: Text(label),
              )
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white)
                    .copyWith(side: const WidgetStatePropertyAll(BorderSide(color: Color(0x80FFFFFF)))),
                onPressed: () => context.go(route),
                icon: Icon(icon, size: 18),
                label: Text(label),
              ),
    ]);
    return Container(
      padding: EdgeInsets.all(phone ? 20 : 28),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        gradient: const LinearGradient(colors: [AppColors.teal, AppColors.navy]),
      ),
      child: phone || actions.isEmpty
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, if (actions.isNotEmpty) ...[const SizedBox(height: 18), buttons]])
          : Row(children: [Expanded(child: text), buttons]),
    );
  }
}

/// A titled panel for one dashboard block, with a "see all" link.
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.action, this.route, this.subtitle});
  final String title;
  final String? subtitle, action, route;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionHeading(title, subtitle: subtitle, action: action, onAction: route == null ? null : () => context.go(route!)),
            child,
          ]),
        ),
      );
}

/// Two columns on wide screens, one on narrow; children keep their own height.
class _TwoUp extends StatelessWidget {
  const _TwoUp(this.a, this.b, {this.flexA = 1, this.flexB = 1});
  final Widget a, b;
  final int flexA, flexB;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => c.maxWidth < 1000
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: AppSpacing.md), b])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: flexA, child: a),
                const SizedBox(width: AppSpacing.md),
                Expanded(flex: flexB, child: b),
              ]),
      );
}

/// One-line list entry inside a dashboard panel.
class _Line extends StatelessWidget {
  const _Line({required this.title, this.subtitle, this.trailing, this.onTap, this.leading});
  final String title;
  final String? subtitle;
  final Widget? trailing, leading;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted, fontSize: 14)),
                  ),
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ]),
        ),
      );
}

/// Renders an async block: skeleton while loading, a retry on failure, then the data builder.
Widget _async(WidgetRef ref, _Req key, Widget Function(Json body) data, {int lines = 3}) => ref.watch(_get(key)).when(
      loading: () => Column(children: [for (var i = 0; i < lines; i++) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: SkeletonBlock(height: 14))]),
      error: (e, _) => ErrorState(message: e is ApiException ? e.message : 'This could not be loaded.', onRetry: () => ref.invalidate(_get(key))),
      data: data,
    );

/// Status counts as badges with numbers, in workflow order.
class _StatusCounts extends StatelessWidget {
  const _StatusCounts({required this.rows, required this.labels, required this.empty});
  final List<Json> rows;
  final Map<String, String> labels;
  final String empty;
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(empty, style: const TextStyle(color: AppColors.textMuted)));
    final counts = <String, int>{};
    for (final r in rows) {
      counts.update(r['status'] as String? ?? '', (n) => n + 1, ifAbsent: () => 1);
    }
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final k in labels.keys)
        if (counts[k] != null) StatusBadge('${labelOf(labels, k)}: ${counts[k]}', color: _tone(k)),
    ]);
  }
}

Color _tone(String? s) => switch (s) {
      'hired' || 'accepted' || 'enrolled' || 'completed' || 'approved' || 'assistance_received' || 'verified' => AppColors.successText,
      'not_selected' || 'rejected' || 'dropped' || 'suspended' => AppColors.danger,
      'withdrawn' || 'closed' || 'expired' => AppColors.textMuted,
      'shortlisted' || 'interview' || 'referred' || 'eligibility_assessment' || 'draft' => AppColors.blue,
      _ => AppColors.amber,
    };

// ---------------------------------------------------------------- resident

class _ResidentDashboard extends ConsumerWidget {
  const _ResidentDashboard();
  static const _Req _apps = ('/applications/mine', {'pageSize': 100});
  static const _Req _enrol = ('/enrollments/mine', {'pageSize': 100});
  static const _Req _liv = ('/livelihood/applications/mine', {'pageSize': 100});
  static const _Req _notes = ('/notifications', {'pageSize': 5});
  static const _Req _recs = ('/matching/me/jobs', {'limit': 3});
  static const _Req _training = ('/training-programs', {'pageSize': 3});
  static const _Req _livelihood = ('/livelihood/programs', {'pageSize': 3});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appsA = ref.watch(_get(_apps)), enrolA = ref.watch(_get(_enrol)), livA = ref.watch(_get(_liv));
    final apps = _rows(appsA.value), enrol = _rows(enrolA.value), liv = _rows(livA.value);
    final unread = ref.watch(_get(_notes)).value?['unread'] as int?;
    String n(AsyncValue<Json> a, int v) => a.hasValue ? '$v' : '–';

    final metrics = ResponsiveGrid(minItemWidth: 220, children: [
      MetricCard(
        label: 'Active job applications',
        value: n(appsA, _count(apps, (s) => !{'hired', 'not_selected', 'withdrawn'}.contains(s))),
        icon: Icons.assignment_outlined,
        color: AppColors.blue,
        onTap: () => context.go('/app/applications'),
      ),
      MetricCard(
        label: 'Trainings in progress',
        value: n(enrolA, _count(enrol, (s) => {'applied', 'under_review', 'waitlisted', 'accepted', 'enrolled'}.contains(s))),
        icon: Icons.school_outlined,
        color: AppColors.successText,
        onTap: () => context.go('/app/trainings'),
      ),
      MetricCard(
        label: 'Livelihood applications',
        value: n(livA, _count(liv, (s) => !{'rejected', 'completed', 'withdrawn', 'assistance_received'}.contains(s))),
        icon: Icons.storefront_outlined,
        color: AppColors.amber,
        onTap: () => context.go('/app/livelihood/applications'),
      ),
      MetricCard(
        label: 'Unread notifications',
        value: unread == null ? '–' : '$unread',
        icon: Icons.notifications_none,
        color: AppColors.navy,
        onTap: () => context.go('/app/notifications'),
      ),
    ]);

    final completeness = ref.watch(residentProfileProvider).maybeWhen(
          data: (p) => CompletenessCard(profile: p, compact: true, onOpen: () => context.go('/app/profile')),
          orElse: () => const Card(child: Padding(padding: EdgeInsets.all(24), child: SkeletonBlock(height: 60))),
        );

    final status = _Panel(
      title: 'Application status',
      subtitle: 'Where each of your applications stands',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Jobs', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textMuted)),
        const SizedBox(height: 8),
        _StatusCounts(rows: apps, labels: applicationStatusLabels, empty: 'You have not applied to a job yet.'),
        const SizedBox(height: 16),
        const Text('Training', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textMuted)),
        const SizedBox(height: 8),
        _StatusCounts(rows: enrol, labels: enrollmentStatusLabels, empty: 'No training applications yet.'),
        const SizedBox(height: 16),
        const Text('Livelihood', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textMuted)),
        const SizedBox(height: 8),
        _StatusCounts(rows: liv, labels: livelihoodStatusLabels, empty: 'No livelihood applications yet.'),
      ]),
    );

    final recs = _Panel(
      title: 'Recommended for you',
      subtitle: 'Open jobs ranked by how well they fit your profile',
      action: 'See all',
      route: '/app/recommendations',
      child: _async(ref, _recs, (body) {
        final results = ((body['results'] as List?) ?? const []).cast<Json>();
        if (results.isEmpty) {
          return EmptyState(
            compact: true,
            icon: Icons.auto_awesome_outlined,
            title: 'No matches yet',
            message: (body['openVacancies'] as int? ?? 0) == 0
                ? 'There are no open vacancies you have not applied to. New ones appear once PESO approves them.'
                : 'Add skills and work experience to your profile to get matches.',
          );
        }
        return Column(children: [
          for (final r in results)
            Builder(builder: (context) {
              final v = r['vacancy'] as Json;
              final employer = '${v['business_trade_name'] ?? v['business_name'] ?? ''}';
              return _Line(
                leading: OrgInitials(employer, size: 40),
                title: '${v['title']}',
                subtitle: [employer, if (v['application_deadline'] != null) deadlineText(v['application_deadline'])].join(' · '),
                trailing: StatusBadge('${((r['score'] as num) * 100).round()}% match', color: AppColors.successText),
                onTap: () => context.go('/jobs/${v['id']}'),
              );
            }),
        ]);
      }),
    );

    final notes = _Panel(
      title: 'Recent notifications',
      action: 'See all',
      route: '/app/notifications',
      child: _async(ref, _notes, (body) {
        final rows = _rows(body);
        if (rows.isEmpty) {
          return const EmptyState(compact: true, icon: Icons.notifications_none, title: 'Nothing new', message: 'Updates on your applications and referrals will appear here.');
        }
        return Column(children: [
          for (final r in rows)
            _Line(
              leading: Icon(r['read_at'] == null ? Icons.circle : Icons.circle_outlined, size: 10, color: r['read_at'] == null ? AppColors.blue : AppColors.borderStrong),
              title: '${r['title'] ?? ''}',
              subtitle: DateFormat('MMM d, h:mm a').format(DateTime.parse(r['created_at']).toLocal()),
              onTap: () => context.go((r['link'] as String?)?.startsWith('/') == true ? r['link'] as String : '/app/notifications'),
            ),
        ]);
      }),
    );

    Widget programmes(String title, String route, _Req key, String empty) => _Panel(
          title: title,
          action: 'Browse',
          route: route,
          child: _async(ref, key, (body) {
            final rows = _rows(body);
            if (rows.isEmpty) return EmptyState(compact: true, title: empty, message: 'New programmes appear here once they are approved.');
            return Column(children: [
              for (final p in rows)
                _Line(
                  leading: OrgInitials('${p['provider_name'] ?? ''}', size: 40),
                  title: '${p['title'] ?? ''}',
                  subtitle: [p['provider_name'], if (p['slots'] != null) slotsText(p)].whereType<String>().join(' · '),
                  onTap: () => context.go('$route/${p['id']}'),
                ),
            ]);
          }),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      metrics,
      const SizedBox(height: AppSpacing.md),
      _TwoUp(completeness, status),
      const SizedBox(height: AppSpacing.md),
      _TwoUp(recs, notes, flexA: 3, flexB: 2),
      const SizedBox(height: AppSpacing.md),
      _TwoUp(
        programmes('Training open for enrolment', '/training', _training, 'No training open right now'),
        programmes('Livelihood programmes', '/livelihood', _livelihood, 'No livelihood programmes open right now'),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- employer

class _EmployerDashboard extends ConsumerWidget {
  const _EmployerDashboard();
  static const _Req _vac = ('/vacancies/mine', {'pageSize': 100});
  static const _Req _biz = ('/businesses/mine', {});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vacA = ref.watch(_get(_vac)), bizA = ref.watch(_get(_biz));
    final vac = _rows(vacA.value);
    final businesses = _rows(bizA.value);
    int sum(String k) => vac.fold(0, (t, v) => t + ((v[k] as num?)?.toInt() ?? 0));
    String n(int v) => vacA.hasValue ? _fmt(v) : '–';
    final unverified = bizA.hasValue && businesses.every((b) => b['verification_status'] != 'verified');

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (unverified) ...[
        MessageBanner.warning(businesses.isEmpty
            ? 'Register your business first. PESO verifies it before your vacancies can be published.'
            : 'Your business is waiting for PESO verification. You can prepare vacancies; they are published after verification.'),
        const SizedBox(height: AppSpacing.md),
      ],
      ResponsiveGrid(minItemWidth: 220, children: [
        MetricCard(label: 'Published vacancies', value: n(_count(vac, (s) => s == 'approved')), icon: Icons.work_outline, color: AppColors.blue, onTap: () => context.go('/app/vacancies')),
        MetricCard(label: 'Awaiting PESO approval', value: n(_count(vac, (s) => s == 'pending_approval')), icon: Icons.hourglass_empty, color: AppColors.amber, onTap: () => context.go('/app/vacancies')),
        MetricCard(label: 'Applications received', value: n(sum('application_count')), icon: Icons.people_outline, color: AppColors.navy, onTap: () => context.go('/app/vacancies')),
        MetricCard(label: 'New applications', value: n(sum('new_application_count')), icon: Icons.mark_email_unread_outlined, color: AppColors.successText, caption: 'Not yet reviewed', onTap: () => context.go('/app/vacancies')),
      ]),
      const SizedBox(height: AppSpacing.md),
      _TwoUp(
        _Panel(
          title: 'Your vacancies',
          subtitle: 'Applicants per vacancy',
          action: 'Manage',
          route: '/app/vacancies',
          child: _async(ref, _vac, (body) {
            final rows = _rows(body).where((v) => !{'closed', 'expired'}.contains(v['status'])).take(6).toList();
            if (rows.isEmpty) {
              return EmptyState(
                compact: true,
                icon: Icons.work_outline,
                title: 'No active vacancies',
                message: 'Post a vacancy and PESO will review it before publication.',
                actionLabel: 'Post a vacancy',
                onAction: () => context.go('/app/vacancies'),
              );
            }
            return Column(children: [
              for (final v in rows)
                _Line(
                  title: '${v['title'] ?? ''}',
                  subtitle: [
                    '${_fmt(v['application_count'] as num?)} applicants',
                    if (((v['new_application_count'] as num?) ?? 0) > 0) '${v['new_application_count']} new',
                    if (v['application_deadline'] != null) deadlineText(v['application_deadline']),
                  ].join(' · '),
                  trailing: StatusBadge(labelOf(vacancyStatusLabels, v['status']), color: _tone(v['status'])),
                  onTap: () => context.go(v['status'] == 'approved' ? '/app/vacancies/${v['id']}/applicants' : '/app/vacancies'),
                ),
            ]);
          }),
        ),
        _Panel(
          title: 'Your business',
          action: 'Open',
          route: '/app/business',
          child: _async(ref, _biz, (body) {
            final rows = _rows(body);
            if (rows.isEmpty) {
              return EmptyState(compact: true, icon: Icons.storefront_outlined, title: 'No business registered', actionLabel: 'Register my business', onAction: () => context.go('/app/business'));
            }
            return Column(children: [
              for (final b in rows)
                _Line(
                  leading: OrgInitials('${b['trade_name'] ?? b['name'] ?? ''}', size: 40),
                  title: '${b['trade_name'] ?? b['name']}',
                  subtitle: b['barangay_name'] as String?,
                  trailing: StatusBadge(
                    switch (b['verification_status']) { 'verified' => 'Verified', 'rejected' => 'Needs attention', 'suspended' => 'Suspended', _ => 'Awaiting verification' },
                    color: _tone(b['verification_status'] == 'pending' ? null : b['verification_status']),
                  ),
                  onTap: () => context.go('/app/business'),
                ),
            ]);
          }, lines: 2),
        ),
        flexA: 3,
        flexB: 2,
      ),
    ]);
  }
}

// ---------------------------------------------------------------- training provider

class _ProviderDashboard extends ConsumerWidget {
  const _ProviderDashboard();
  static const _Req _progs = ('/training-programs/mine', {'pageSize': 100});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_get(_progs));
    final rows = _rows(async.value);
    int sum(String k) => rows.fold(0, (t, v) => t + ((v[k] as num?)?.toInt() ?? 0));
    String n(int v) => async.hasValue ? _fmt(v) : '–';
    final open = rows.where((p) => p['status'] == 'approved').toList();
    final slotsLeft = open.fold<int>(0, (t, p) {
      final left = ((p['slots'] as int?) ?? 0) - ((p['slots_taken'] as int?) ?? 0);
      return t + (left > 0 ? left : 0);
    });

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ResponsiveGrid(minItemWidth: 220, children: [
        MetricCard(label: 'Published programmes', value: n(open.length), icon: Icons.school_outlined, color: AppColors.blue, onTap: () => context.go('/app/programs')),
        MetricCard(label: 'Awaiting approval', value: n(_count(rows, (s) => s == 'pending_approval')), icon: Icons.hourglass_empty, color: AppColors.amber, onTap: () => context.go('/app/programs')),
        MetricCard(
          label: 'Enrolment applications',
          value: n(sum('enrollment_count')),
          icon: Icons.people_outline,
          color: AppColors.navy,
          caption: async.hasValue ? '${sum('new_enrollment_count')} new' : null,
          onTap: () => context.go('/app/programs'),
        ),
        MetricCard(label: 'Open slots', value: n(slotsLeft), icon: Icons.event_seat_outlined, color: AppColors.successText, caption: 'Across published programmes', onTap: () => context.go('/app/programs')),
      ]),
      const SizedBox(height: AppSpacing.md),
      _Panel(
        title: 'Your programmes',
        subtitle: 'Enrolments and slots per programme',
        action: 'Manage',
        route: '/app/programs',
        child: _async(ref, _progs, (body) {
          final list = _rows(body).where((p) => !{'closed', 'expired'}.contains(p['status'])).take(8).toList();
          if (list.isEmpty) {
            return EmptyState(
              compact: true,
              icon: Icons.school_outlined,
              title: 'No active programmes',
              message: 'Add a programme; PESO reviews it before it is published.',
              actionLabel: 'Add a programme',
              onAction: () => context.go('/app/programs'),
            );
          }
          return Column(children: [
            for (final p in list)
              _Line(
                title: '${p['title'] ?? ''}',
                subtitle: [
                  '${_fmt(p['enrollment_count'] as num?)} applicants',
                  if (((p['new_enrollment_count'] as num?) ?? 0) > 0) '${p['new_enrollment_count']} new',
                  if (p['slots'] != null) slotsText(p),
                ].join(' · '),
                trailing: StatusBadge(labelOf(vacancyStatusLabels, p['status']), color: _tone(p['status'])),
                onTap: () => context.go('/app/programs/${p['id']}/enrollees'),
              ),
          ]);
        }),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- PESO, barangay personnel, administrators

class _OfficeDashboard extends ConsumerWidget {
  const _OfficeDashboard({required this.user});
  final SessionUser user;
  static const _Req _overview = ('/analytics/overview', {});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _async(ref, _overview, (o) {
        if (o['note'] != null) return MessageBanner.info('${o['note']}');
        final threshold = o['threshold'];
        // Small counts are withheld by the server to protect privacy in narrowed views.
        String v(Object? x) => x == null ? '<$threshold' : _fmt(x as num);
        Json part(String k) => (o[k] as Json?) ?? const {};
        final r = part('residents'), j = part('jobs'), tr = part('training'), l = part('livelihood'), rf = part('referrals');
        final scope = o['scope'] == 'barangays' ? 'Your barangays' : 'Citywide';
        final canRefer = user.can('referrals.create') || user.can('referrals.manage');
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeading('$scope at a glance',
              subtitle: 'Live records only. Activity figures cover the last 30 days.', action: 'Open analytics', onAction: () => context.go('/app/analytics')),
          ResponsiveGrid(minItemWidth: 230, children: [
            MetricCard(
              label: 'Registered residents',
              value: v(r['registered']),
              icon: Icons.groups_outlined,
              color: AppColors.navy,
              caption: r['jobseekers'] == null ? null : '${_fmt(r['jobseekers'] as num)} open to work',
              onTap: user.can('resident.read_scoped') ? () => context.go('/app/residents') : null,
            ),
            MetricCard(label: 'Open vacancies', value: v(j['openVacancies']), icon: Icons.work_outline, color: AppColors.blue, caption: '${_fmt(j['openings'] as num?)} positions'),
            MetricCard(label: 'Job applications', value: v(j['applications']), icon: Icons.assignment_outlined, color: AppColors.blue, caption: 'Last 30 days'),
            MetricCard(label: 'Hires reported', value: v(j['hiresReported']), icon: Icons.emoji_events_outlined, color: AppColors.successText, caption: 'Last 30 days'),
            MetricCard(
              label: 'Open training programmes',
              value: v(tr['openProgrammes']),
              icon: Icons.school_outlined,
              color: AppColors.successText,
              caption: tr['applications'] == null ? null : '${_fmt(tr['applications'] as num)} enrolment applications',
            ),
            MetricCard(
              label: 'Livelihood programmes',
              value: v(l['openProgrammes']),
              icon: Icons.storefront_outlined,
              color: AppColors.amber,
              caption: l['applications'] == null ? null : '${_fmt(l['applications'] as num)} applications',
            ),
            MetricCard(label: 'Active referrals', value: v(rf['active']), icon: Icons.assignment_ind_outlined, color: AppColors.navy, onTap: canRefer ? () => context.go('/app/referrals') : null),
            MetricCard(label: 'Verified employers', value: v(j['verifiedEmployers']), icon: Icons.verified_outlined, color: AppColors.blue),
          ]),
        ]);
      }, lines: 4),
      const SizedBox(height: AppSpacing.xl),
      _Shortcuts(user: user, title: 'Work areas', groups: const {'Services', 'Review', 'Insights', 'Administration'}),
    ]);
  }
}

// ---------------------------------------------------------------- shortcuts (same entries as the menu)

class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.user, this.title = 'Your services', this.groups});
  final SessionUser user;
  final String title;
  final Set<String>? groups;
  @override
  Widget build(BuildContext context) {
    final items = navItemsFor(user).where((i) => i.route != '/app' && (groups == null || groups!.contains(i.group))).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeading(title),
      ResponsiveGrid(minItemWidth: 230, children: [
        for (final i in items)
          HoverLift(
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.go(i.route),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: AppColors.blueSoft, borderRadius: BorderRadius.circular(10)),
                      child: Icon(i.icon, color: AppColors.navy, size: 21),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(i.label, style: const TextStyle(fontWeight: FontWeight.w700))),
                    const Icon(Icons.chevron_right, color: AppColors.textMuted),
                  ]),
                ),
              ),
            ),
          ),
      ]),
    ]);
  }
}

class _VerifyEmailCard extends ConsumerStatefulWidget {
  const _VerifyEmailCard();
  @override
  ConsumerState<_VerifyEmailCard> createState() => _VerifyEmailCardState();
}

class _VerifyEmailCardState extends ConsumerState<_VerifyEmailCard> {
  bool _busy = false;
  String? _result;

  Future<void> _resend() async {
    setState(() => _busy = true);
    try {
      final res = await ref.read(apiClientProvider).post('/auth/resend-verification') as Map<String, dynamic>;
      // Report exactly what the server says happened; never claim an e-mail was sent if it was not.
      _result = switch (res['verificationEmail']) {
        'sent' => 'Verification e-mail sent. Please check your inbox.',
        'skipped_not_configured' => 'E-mail delivery is not configured on this server yet. Please contact the administrator.',
        'already_verified' => 'Your e-mail address is already verified.',
        _ => 'The e-mail could not be sent. Please try again later.',
      };
    } on ApiException catch (e) {
      _result = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MessageBannerWithAction(
        message: _result ?? 'Your e-mail address is not yet verified.',
        actionLabel: 'Resend verification e-mail',
        busy: _busy,
        onAction: _resend,
      );
}

class MessageBannerWithAction extends StatelessWidget {
  const MessageBannerWithAction({super.key, required this.message, required this.actionLabel, required this.busy, required this.onAction});
  final String message, actionLabel;
  final bool busy;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Card(
        color: AppColors.amberSoft,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            children: [
              const Icon(Icons.mark_email_unread_outlined, color: AppColors.amber),
              Text(message),
              OutlinedButton(onPressed: busy ? null : onAction, child: Text(busy ? 'Sending…' : actionLabel)),
            ],
          ),
        ),
      );
}
