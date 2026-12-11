import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'completion_certificate.dart';
import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart' show LabelChip, vacancyStatusLabels, deadlineText;
import '../profile/profile_controller.dart' show Json;
import 'training_shared.dart';

final _myProgramsProvider = FutureProvider.autoDispose.family<Json, String?>((ref, status) async {
  return await ref.read(apiClientProvider).get('/training-programs/mine', query: {'status': status, 'pageSize': 100}) as Json;
});

final _myProvidersSummaryProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final body = await ref.read(apiClientProvider).get('/training-providers/mine') as Json;
  return (body['data'] as List).cast<Json>();
});

/// Programme statuses use the same labels as vacancies (shared listing workflow).
const programStatusLabels = vacancyStatusLabels;

/// Training provider: manage programmes.
class ProviderProgramsPage extends ConsumerStatefulWidget {
  const ProviderProgramsPage({super.key});
  @override
  ConsumerState<ProviderProgramsPage> createState() => _ProviderProgramsPageState();
}

class _ProviderProgramsPageState extends ConsumerState<ProviderProgramsPage> {
  String? _status;

  void _refresh() => ref.invalidate(_myProgramsProvider);

  Future<void> _run(Future<dynamic> Function() action, String done) async {
    try {
      await action();
      _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirm')),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final providers = ref.watch(_myProvidersSummaryProvider);
    final programs = ref.watch(_myProgramsProvider(_status));
    final verified = (providers.value ?? const <Json>[]).where((p) => p['verification_status'] == 'verified').toList();
    final api = ref.read(apiClientProvider);

    return AppShell(
      title: 'Programmes',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Training programmes', style: Theme.of(context).textTheme.headlineSmall)),
          FilledButton.icon(
            onPressed: verified.isEmpty
                ? null
                : () async {
                    final ok = await showProgramForm(context, ref, providers: verified,
                        onSave: (body, submit) => api.post('/training-programs', {...body, 'submit': submit}));
                    if (ok == true) _refresh();
                  },
            icon: const Icon(Icons.add),
            label: const Text('New programme'),
          ),
        ]),
        const SizedBox(height: AppSpacing.sm),
        if (providers.hasValue && verified.isEmpty)
          MessageBanner.info(providers.value!.isEmpty
              ? 'Register your institution first (My institution). Programmes can be published once PESO verifies it.'
              : 'Your institution is not verified yet. You can publish programmes once PESO verifies it.'),
        const SizedBox(height: AppSpacing.md),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String?>(
            segments: const [
              ButtonSegment(value: null, label: Text('All')),
              ButtonSegment(value: 'approved', label: Text('Published')),
              ButtonSegment(value: 'pending_approval', label: Text('Awaiting')),
              ButtonSegment(value: 'draft', label: Text('Drafts')),
              ButtonSegment(value: 'rejected', label: Text('Needs changes')),
              ButtonSegment(value: 'closed', label: Text('Closed')),
              ButtonSegment(value: 'expired', label: Text('Expired')),
            ],
            selected: {_status},
            onSelectionChanged: (s) => setState(() => _status = s.first),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        programs.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No programmes here yet.')));
            return Column(children: [
              for (final p in rows) ...[
                ProgramCard(
                  program: p,
                  onTap: () => context.go('/app/programs/${p['id']}/enrollees'),
                  trailing: LabelChip(p['status'], programStatusLabels),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: AppSpacing.md),
                  child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    TextButton.icon(
                      onPressed: () => context.go('/app/programs/${p['id']}/enrollees'),
                      icon: const Icon(Icons.people_outline),
                      label: Text('Applicants (${p['enrollment_count']}${(p['new_enrollment_count'] as int) > 0 ? ', ${p['new_enrollment_count']} new' : ''})'),
                    ),
                    if (!['closed', 'expired'].contains(p['status']))
                      TextButton.icon(
                        onPressed: () async {
                          final ok = await showProgramForm(context, ref, existing: p, onSave: (body, submit) async {
                            await api.put('/training-programs/${p['id']}', body);
                            if (submit) await api.post('/training-programs/${p['id']}/submit');
                          });
                          if (ok == true) _refresh();
                        },
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                      ),
                    if (['draft', 'rejected'].contains(p['status']))
                      TextButton.icon(
                        onPressed: () => _run(() => api.post('/training-programs/${p['id']}/submit'), 'Submitted for approval'),
                        icon: const Icon(Icons.send_outlined),
                        label: const Text('Submit for approval'),
                      ),
                    if (['approved', 'pending_approval'].contains(p['status']))
                      TextButton.icon(
                        onPressed: () async {
                          if (await _confirm('Close programme?', 'It will no longer be listed or accept new applicants. '
                              'You can still manage the learners already accepted.')) {
                            await _run(() => api.post('/training-programs/${p['id']}/close'), 'Programme closed');
                          }
                        },
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Close'),
                      ),
                    if (['draft', 'rejected'].contains(p['status']))
                      TextButton.icon(
                        onPressed: () async {
                          if (await _confirm('Delete programme?', 'This draft will be removed.')) {
                            await _run(() => api.delete('/training-programs/${p['id']}'), 'Programme deleted');
                          }
                        },
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete'),
                      ),
                    if (p['status'] == 'rejected' && p['review_notes'] != null)
                      Text('PESO: ${p['review_notes']}', style: const TextStyle(color: AppColors.danger)),
                  ]),
                ),
              ],
            ]);
          },
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- enrollees

final _programProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/training-programs/$id') as Json,
);
final _enrolleesProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/training-programs/$id/enrollments', query: {'pageSize': 100}) as Json,
);

class ProgramEnrolleesPage extends ConsumerWidget {
  const ProgramEnrolleesPage({super.key, required this.programId});
  final String programId;

  Future<void> _changeStatus(BuildContext context, WidgetRef ref, Json e, String to) async {
    final note = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Mark as "${enrollmentStatusLabels[to]}"',
      submitLabel: 'Update',
      onSubmit: () => ref.read(apiClientProvider).patch('/enrollments/${e['id']}/status', {
        'status': to,
        'note': note.text.trim().isEmpty ? null : note.text.trim(),
      }),
      builder: (context, setState) => [
        Text('${e['first_name']} ${e['last_name']} will be notified.'),
        if (to == 'waitlisted')
          const Text('\nThey will be told all slots are taken and given their number on the waiting list. '
              'If a slot opens, you will be alerted and can accept the next person.', style: TextStyle(color: AppColors.textMuted)),
        if (to == 'completed')
          const Text('\nThe skills this programme teaches will be added to their profile at beginner level (if not already listed), '
              'and the completion is recorded for PESO reporting.', style: TextStyle(color: AppColors.success)),
        formGap,
        TextFormField(controller: note, maxLines: 3, decoration: const InputDecoration(labelText: 'Message to the learner (optional)',
            hintText: 'e.g. orientation schedule, requirements to bring')),
      ],
    );
    if (ok == true) {
      ref.invalidate(_enrolleesProvider(programId));
      ref.invalidate(_programProvider(programId));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final program = ref.watch(_programProvider(programId));
    final enrollees = ref.watch(_enrolleesProvider(programId));
    return AppShell(
      title: 'Applicants',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/programs'), icon: const Icon(Icons.arrow_back), label: const Text('All programmes'))),
        program.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (p) => Wrap(spacing: AppSpacing.md, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(p['title'], style: Theme.of(context).textTheme.headlineSmall),
            LabelChip(p['status'], programStatusLabels),
            Text('${slotsText(p)} · ${deadlineText(p['application_deadline'])}', style: const TextStyle(color: AppColors.textMuted)),
          ]),
        ),
        const SizedBox(height: AppSpacing.md),
        const Text('Applicants agreed to share their name and contact details with you when they applied. '
            'Use them only for this programme.', style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        enrollees.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            final full = (body['slots_taken'] as int? ?? 0) >= (body['slots'] as int? ?? 1);
            final waiting = body['waitlist_count'] as int? ?? 0;
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No applicants yet.')));
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (waiting > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: MessageBanner.info(full
                      ? '$waiting on the waiting list. When a slot opens (someone is dropped), accept the next person in line.'
                      : 'A slot is open and $waiting ${waiting == 1 ? 'person is' : 'people are'} on the waiting list. Accept the next person in line.'),
                ),
              for (final e in rows)
                Card(
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('${e['first_name']} ${e['last_name']}', style: Theme.of(context).textTheme.titleMedium)),
                        if (e['referred'] == true)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: Tooltip(message: 'Referred by PESO or the barangay office', child: Chip(label: Text('Referred'), visualDensity: VisualDensity.compact)),
                          ),
                        LabelChip(e['status'], enrollmentStatusLabels),
                      ]),
                      Text([
                        waitlistText(e),
                        e['barangay_name'],
                        e['education_level_name'],
                        'applied ${DateFormat('MMM d').format(DateTime.parse(e['applied_at']).toLocal())}',
                      ].whereType<String>().join(' · '), style: const TextStyle(color: AppColors.textMuted)),
                      Text([e['email'], e['phone']].whereType<String>().join(' · ')),
                      if (e['motivation'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('“${e['motivation']}”')),
                      if (e['status'] == 'completed')
                        CompletionCertificateRow(enrollment: e, onChanged: () => ref.invalidate(_enrolleesProvider(programId))),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(spacing: 8, runSpacing: 4, children: [
                        for (final to in enrollmentNextSteps[e['status']] ?? const <String>[])
                          if (to == 'rejected' || to == 'dropped')
                            TextButton(onPressed: () => _changeStatus(context, ref, e, to), child: Text(labelOf(enrollmentStatusLabels, to)))
                          else
                            FilledButton.tonal(
                              onPressed: to == 'accepted' && full ? null : () => _changeStatus(context, ref, e, to),
                              child: Text(to == 'accepted' && full ? 'Slots full' : 'Move to: ${labelOf(enrollmentStatusLabels, to)}'),
                            ),
                      ]),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- PESO review

final _queueProvider = FutureProvider.autoDispose.family<Json, String>((ref, status) async {
  return await ref.read(apiClientProvider).get('/training-programs/review/queue', query: {'status': status, 'pageSize': 100}) as Json;
});

/// Switch between vacancy and training review queues.
class ReviewTabs extends StatelessWidget {
  const ReviewTabs({super.key, required this.current, required this.showVacancies, required this.showTraining});
  final String current;
  final bool showVacancies, showTraining;
  @override
  Widget build(BuildContext context) {
    if (!(showVacancies && showTraining)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'vacancies', icon: Icon(Icons.work_outline), label: Text('Vacancies')),
          ButtonSegment(value: 'training', icon: Icon(Icons.school_outlined), label: Text('Training')),
        ],
        selected: {current},
        onSelectionChanged: (s) => context.go('/app/review/${s.first}'),
      ),
    );
  }
}

class TrainingReviewListPage extends ConsumerStatefulWidget {
  const TrainingReviewListPage({super.key});
  @override
  ConsumerState<TrainingReviewListPage> createState() => _ReviewListState();
}

class _ReviewListState extends ConsumerState<TrainingReviewListPage> {
  String _status = 'pending_approval';

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).user;
    final async = ref.watch(_queueProvider(_status));
    return AppShell(
      title: 'Training review',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReviewTabs(current: 'training', showVacancies: user?.can('jobs.approve') ?? false, showTraining: true),
        PageHeader(title: 'Training programme review', subtitle: 'Approved programmes become public and are suggested to residents who lack the skills they teach.'),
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
              for (final p in rows) ...[
                ProgramCard(
                  program: p,
                  trailing: LabelChip(p['status'], programStatusLabels),
                  onTap: () async {
                    await context.push('/app/review/training/${p['id']}');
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

class TrainingReviewDetailPage extends ConsumerWidget {
  const TrainingReviewDetailPage({super.key, required this.programId});
  final String programId;

  Future<void> _decide(BuildContext context, WidgetRef ref, Json p, String decision) async {
    final notes = TextEditingController();
    final ownPin = p['latitude'] != null && p['location_verified'] != true;
    bool pin = false;
    final ok = await FormDialog.show(
      context,
      title: decision == 'approved' ? 'Approve and publish' : 'Return to provider',
      submitLabel: decision == 'approved' ? 'Approve' : 'Reject',
      onSubmit: () => ref.read(apiClientProvider).post('/training-programs/$programId/review', {
        'decision': decision,
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
        'locationVerified': decision == 'approved' && pin,
      }),
      builder: (context, setState) => [
        if (decision == 'approved') ...[
          const Text('Check that the programme is genuine, the fee and schedule are clear, and the skills listed are really taught.'),
          if (ownPin)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('The venue map location is verified'),
              value: pin,
              onChanged: (x) => setState(() => pin = x ?? false),
            ),
        ],
        formGap,
        TextFormField(
          controller: notes,
          maxLines: 3,
          decoration: InputDecoration(labelText: decision == 'approved' ? 'Notes (optional)' : 'What should the provider fix?'),
          validator: (s) => decision == 'rejected' && (s ?? '').trim().isEmpty ? 'Please explain' : null,
        ),
      ],
    );
    if (ok == true) ref.invalidate(_programProvider(programId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_programProvider(programId));
    return AppShell(
      title: 'Review training programme',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.canPop() ? context.pop() : context.go('/app/review/training'),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to queue'),
          ),
        ),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'Programme not found.' : e.toString()),
          data: (p) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(p['title'], style: Theme.of(context).textTheme.headlineSmall),
              LabelChip(p['status'], programStatusLabels),
            ]),
            if (p['review_notes'] != null) Text('Last review notes: ${p['review_notes']}', style: const TextStyle(color: AppColors.textMuted)),
            if (p['provider_verification_status'] != 'verified')
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: MessageBanner.error('The provider is not verified, so this programme cannot be approved.'),
              ),
            const SizedBox(height: AppSpacing.md),
            if (p['status'] == 'pending_approval')
              Wrap(spacing: AppSpacing.sm, children: [
                FilledButton.icon(
                  onPressed: p['provider_verification_status'] == 'verified' ? () => _decide(context, ref, p, 'approved') : null,
                  icon: const Icon(Icons.check),
                  label: const Text('Approve'),
                ),
                OutlinedButton.icon(onPressed: () => _decide(context, ref, p, 'rejected'), icon: const Icon(Icons.undo), label: const Text('Reject')),
              ]),
            const SizedBox(height: AppSpacing.md),
            ProgramDetailBody(program: p),
          ]),
        ),
      ]),
    );
  }
}
