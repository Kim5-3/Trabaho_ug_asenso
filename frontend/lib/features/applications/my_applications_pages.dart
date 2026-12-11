import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart';
import '../profile/profile_controller.dart' show Json;

final _mineProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/applications/mine', query: {'pageSize': 100}) as Json,
);

/// Resident: list of job applications.
class MyApplicationsPage extends ConsumerWidget {
  const MyApplicationsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_mineProvider);
    return AppShell(
      title: 'My applications',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('My applications', style: Theme.of(context).textTheme.headlineSmall)),
          OutlinedButton.icon(onPressed: () => context.go('/jobs'), icon: const Icon(Icons.search), label: const Text('Find jobs')),
        ]),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) {
              return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text("You haven't applied to any jobs yet.")));
            }
            return Card(
              child: Column(children: [
                for (final a in rows) ...[
                  ListTile(
                    title: Text(a['title'], style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${a['business_name']} · applied ${DateFormat('MMM d, yyyy').format(DateTime.parse(a['submitted_at']).toLocal())}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [LabelChip(a['status'], applicationStatusLabels), const Icon(Icons.chevron_right)]),
                    onTap: () => context.go('/app/applications/${a['id']}'),
                  ),
                  if (a != rows.last) const Divider(height: 1),
                ],
              ]),
            );
          },
        ),
      ]),
    );
  }
}

final _applicationProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/applications/$id') as Json,
);

/// Resident: one application with its status timeline.
class ApplicationDetailPage extends ConsumerWidget {
  const ApplicationDetailPage({super.key, required this.applicationId});
  final String applicationId;

  Future<void> _withdraw(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Withdraw application?'),
        content: const Text('The employer will be told you are no longer interested. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Withdraw')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).post('/applications/$applicationId/withdraw');
      ref.invalidate(_applicationProvider(applicationId));
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_applicationProvider(applicationId));
    return AppShell(
      title: 'Application',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/applications'), icon: const Icon(Icons.arrow_back), label: const Text('My applications'))),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (a) {
            final history = ((a['history'] as List?) ?? const []).cast<Json>();
            final canWithdraw = const ['submitted', 'under_review', 'shortlisted', 'interview'].contains(a['status']);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(a['title'], style: Theme.of(context).textTheme.headlineSmall),
                LabelChip(a['status'], applicationStatusLabels),
              ]),
              Text(a['business_name'], style: const TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: AppSpacing.md),
              Wrap(spacing: AppSpacing.sm, children: [
                OutlinedButton(onPressed: () => context.go('/jobs/${a['vacancy_id']}'), child: const Text('View vacancy')),
                if (canWithdraw) TextButton(onPressed: () => _withdraw(context, ref), child: const Text('Withdraw application')),
              ]),
              const SizedBox(height: AppSpacing.md),
              StatusTimeline(history: history, labels: applicationStatusLabels),
            ]);
          },
        ),
      ]),
    );
  }
}
