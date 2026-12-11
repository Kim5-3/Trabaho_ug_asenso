import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart';
import '../jobs/jobs_pages.dart' show VacancyDetailBody;
import '../profile/profile_controller.dart' show Json;
import '../training/program_pages.dart' show ReviewTabs;

final _queueProvider = FutureProvider.autoDispose.family<Json, String>((ref, status) async {
  return await ref.read(apiClientProvider).get('/vacancies/review/queue', query: {'status': status, 'pageSize': 100}) as Json;
});

/// PESO: vacancies awaiting approval (and history by status).
class VacancyReviewListPage extends ConsumerStatefulWidget {
  const VacancyReviewListPage({super.key});
  @override
  ConsumerState<VacancyReviewListPage> createState() => _State();
}

class _State extends ConsumerState<VacancyReviewListPage> {
  String _status = 'pending_approval';

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_queueProvider(_status));
    final user = ref.watch(authControllerProvider).user;
    return AppShell(
      title: 'Vacancy review',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReviewTabs(current: 'vacancies', showVacancies: true, showTraining: user?.can('training.approve') ?? false),
        PageHeader(title: 'Vacancy review', subtitle: 'Approved vacancies become public and can be recommended to residents.'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'pending_approval', label: Text('Awaiting')),
              ButtonSegment(value: 'approved', label: Text('Published')),
              ButtonSegment(value: 'rejected', label: Text('Rejected')),
              ButtonSegment(value: 'closed', label: Text('Closed')),
              ButtonSegment(value: 'expired', label: Text('Expired')),
            ],
            selected: {_status},
            onSelectionChanged: (s) => setState(() => _status = s.first),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('Nothing in this list.')));
            return Column(children: [
              for (final v in rows) ...[
                JobCard(
                  vacancy: v,
                  trailing: LabelChip(v['status'], vacancyStatusLabels),
                  onTap: () async {
                    await context.push('/app/review/vacancies/${v['id']}');
                    ref.invalidate(_queueProvider);
                  },
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
            ]);
          },
        ),
      ]),
    );
  }
}

final _vacancyProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/vacancies/$id') as Json,
);

class VacancyReviewDetailPage extends ConsumerWidget {
  const VacancyReviewDetailPage({super.key, required this.vacancyId});
  final String vacancyId;

  Future<void> _decide(BuildContext context, WidgetRef ref, Json v, String decision) async {
    final notes = TextEditingController();
    final ownPin = v['latitude'] != null && v['location_verified'] != true;
    bool pin = false;
    final ok = await FormDialog.show(
      context,
      title: decision == 'approved' ? 'Approve and publish' : 'Return to employer',
      submitLabel: decision == 'approved' ? 'Approve' : 'Reject',
      onSubmit: () => ref.read(apiClientProvider).post('/vacancies/$vacancyId/review', {
        'decision': decision,
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
        'locationVerified': decision == 'approved' && pin,
      }),
      builder: (context, setState) => [
        if (decision == 'approved') ...[
          const Text('Check that the vacancy is genuine, lawful, and that pay and requirements are clearly stated.'),
          if (ownPin)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('The workplace map location is verified'),
              value: pin,
              onChanged: (x) => setState(() => pin = x ?? false),
            ),
        ],
        formGap,
        TextFormField(
          controller: notes,
          maxLines: 3,
          decoration: InputDecoration(labelText: decision == 'approved' ? 'Notes (optional)' : 'What should the employer fix?'),
          validator: (s) => decision == 'rejected' && (s ?? '').trim().isEmpty ? 'Please explain' : null,
        ),
      ],
    );
    if (ok == true) ref.invalidate(_vacancyProvider(vacancyId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_vacancyProvider(vacancyId));
    return AppShell(
      title: 'Review vacancy',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.canPop() ? context.pop() : context.go('/app/review/vacancies'),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to queue'),
          ),
        ),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'Vacancy not found.' : e.toString()),
          data: (v) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(v['title'], style: Theme.of(context).textTheme.headlineSmall),
              LabelChip(v['status'], vacancyStatusLabels),
            ]),
            if (v['review_notes'] != null) Text('Last review notes: ${v['review_notes']}', style: const TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: AppSpacing.md),
            if (v['status'] == 'pending_approval')
              Wrap(spacing: AppSpacing.sm, children: [
                FilledButton.icon(onPressed: () => _decide(context, ref, v, 'approved'), icon: const Icon(Icons.check), label: const Text('Approve')),
                OutlinedButton.icon(onPressed: () => _decide(context, ref, v, 'rejected'), icon: const Icon(Icons.undo), label: const Text('Reject')),
              ]),
            if (v['is_public'] == true)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/app/matching/vacancies/$vacancyId'),
                  icon: const Icon(Icons.groups_outlined),
                  label: const Text('Matching residents'),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            VacancyDetailBody(vacancy: v),
          ]),
        ),
      ]),
    );
  }
}
