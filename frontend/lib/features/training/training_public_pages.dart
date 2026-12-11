import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../shared/file_download.dart';
import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart' show LabelChip, PublicScaffold, StatusTimeline;
import '../profile/profile_controller.dart' show Json;
import 'training_shared.dart';

typedef TrainingQuery = ({String q, int? categoryId, int? skillId, String? deliveryMode, bool freeOnly, String sort, int page});

final trainingSearchProvider = FutureProvider.autoDispose.family<Json, TrainingQuery>((ref, f) async {
  return await ref.read(apiClientProvider).get('/training-programs', query: {
    'q': f.q, 'categoryId': f.categoryId, 'skillId': f.skillId, 'deliveryMode': f.deliveryMode,
    if (f.freeOnly) 'freeOnly': 'true', 'sort': f.sort, 'page': f.page, 'pageSize': 10,
  }) as Json;
});

/// Public training search.
class TrainingSearchPage extends ConsumerStatefulWidget {
  const TrainingSearchPage({super.key, this.initialQuery = '', this.initialSkillId});
  final String initialQuery;
  final int? initialSkillId;
  @override
  ConsumerState<TrainingSearchPage> createState() => _TrainingSearchPageState();
}

class _TrainingSearchPageState extends ConsumerState<TrainingSearchPage> {
  late final _search = TextEditingController(text: widget.initialQuery);
  late TrainingQuery _query =
      (q: widget.initialQuery, categoryId: null, skillId: widget.initialSkillId, deliveryMode: null, freeOnly: false, sort: 'newest', page: 1);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  TrainingQuery _with({String? q, int? Function()? categoryId, int? Function()? skillId, String? Function()? mode, bool? freeOnly, String? sort, int page = 1}) => (
        q: q ?? _query.q,
        categoryId: categoryId == null ? _query.categoryId : categoryId(),
        skillId: skillId == null ? _query.skillId : skillId(),
        deliveryMode: mode == null ? _query.deliveryMode : mode(),
        freeOnly: freeOnly ?? _query.freeOnly,
        sort: sort ?? _query.sort,
        page: page,
      );

  void _set(TrainingQuery q) => setState(() => _query = q);

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(trainingCategoriesProvider).value ?? const <RefItem>[];
    final skills = ref.watch(skillsProvider).value ?? const <RefItem>[];
    final results = ref.watch(trainingSearchProvider(_query));
    final q = _query;

    return PublicScaffold(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Find training', subtitle: 'Programmes from training providers verified by PESO, approved before they are listed.'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 300,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Course or provider',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(tooltip: 'Search', icon: const Icon(Icons.arrow_forward), onPressed: () => _set(_with(q: _search.text.trim()))),
                  ),
                  onSubmitted: (v) => _set(_with(q: v.trim())),
                ),
              ),
              SizedBox(
                width: 230,
                child: SelectField<int>(emptyLabel: 'Any', label: 'Category', value: q.categoryId, options: {for (final c in categories) c.id: c.name},
                    onChanged: (v) => _set(_with(categoryId: () => v))),
              ),
              SizedBox(
                width: 230,
                child: SelectField<int>(emptyLabel: 'Any', label: 'Skill taught', value: q.skillId, options: {for (final s in skills) s.id: s.name},
                    onChanged: (v) => _set(_with(skillId: () => v))),
              ),
              SizedBox(
                width: 170,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Delivery', value: q.deliveryMode, options: deliveryModeLabels,
                    onChanged: (v) => _set(_with(mode: () => v))),
              ),
              SizedBox(
                width: 180,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Sort by', value: q.sort, required: true,
                    options: const {'newest': 'Newest', 'deadline': 'Closing soon', 'start': 'Starting soon'},
                    onChanged: (v) => _set(_with(sort: v ?? 'newest'))),
              ),
              FilterChip(label: const Text('Free only'), selected: q.freeOnly, onSelected: (v) => _set(_with(freeOnly: v))),
            ]),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        results.when(
          loading: () => const SkeletonList(),
          error: (e, _) => ErrorState(message: 'Training programmes could not be loaded. Check your connection and try again.', onRetry: () => ref.invalidate(trainingSearchProvider)),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            final total = body['total'] as int;
            final pages = (total / 10).ceil();
            if (rows.isEmpty) {
              return const Card(
                child: EmptyState(
                  icon: Icons.school_outlined,
                  title: 'No open training programmes match your search',
                  message: 'Try fewer filters, or check back later as verified providers publish new courses.',
                ),
              );
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('$total open programme${total == 1 ? '' : 's'}', style: const TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: AppSpacing.sm),
              ResponsiveGrid(minItemWidth: 520, maxColumns: 2, children: [
                for (final p in rows) ProgramCard(program: p, onTap: () => context.go('/training/${p['id']}')),
              ]),
              const SizedBox(height: AppSpacing.md),
              if (pages > 1)
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(tooltip: 'Previous page', onPressed: q.page > 1 ? () => _set(_with(page: q.page - 1)) : null, icon: const Icon(Icons.chevron_left)),
                  Text('Page ${q.page} of $pages'),
                  IconButton(tooltip: 'Next page', onPressed: q.page < pages ? () => _set(_with(page: q.page + 1)) : null, icon: const Icon(Icons.chevron_right)),
                ]),
            ]);
          },
        ),
      ]),
    );
  }
}

final trainingDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  ref.watch(authControllerProvider.select((s) => s.user?.id)); // include my_enrollment once signed in
  return await ref.read(apiClientProvider).get('/training-programs/$id') as Json;
});

class TrainingDetailPage extends ConsumerWidget {
  const TrainingDetailPage({super.key, required this.programId});
  final String programId;

  Future<void> _enroll(BuildContext context, WidgetRef ref, Json p) async {
    final motivation = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Apply for ${p['title']}',
      submitLabel: 'Submit application',
      onSubmit: () => ref.read(apiClientProvider).post('/training-programs/$programId/enroll', {
        'motivation': motivation.text.trim().isEmpty ? null : motivation.text.trim(),
      }),
      builder: (context, setState) => [
        Text('By applying, you agree that ${p['provider_name']} receives your name, barangay, education level, e-mail and phone number '
            'so they can contact you about this programme. Your birth date, sex and street address are never shared.'),
        formGap,
        TextFormField(
          controller: motivation,
          maxLines: 4,
          maxLength: 2000,
          decoration: const InputDecoration(labelText: 'Why do you want to join? (optional)'),
        ),
      ],
    );
    if (ok == true) {
      ref.invalidate(trainingDetailProvider(programId));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Application submitted. Track it under My trainings.')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final async = ref.watch(trainingDetailProvider(programId));
    return PublicScaffold(
      child: async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'This training programme is no longer available.' : 'Could not load the programme: $e'),
          const SizedBox(height: AppSpacing.md),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: () => context.go('/training'), child: const Text('Browse other training'))),
        ]),
        data: (p) {
          final mine = p['my_enrollment'] as Json?;
          final user = auth.user;
          final full = (p['slots_taken'] as int? ?? 0) >= (p['slots'] as int);
          Widget action;
          if (user == null) {
            action = FilledButton(onPressed: () => context.go('/login?from=${Uri.encodeComponent('/training/$programId')}'), child: const Text('Sign in to apply'));
          } else if (mine != null) {
            action = OutlinedButton.icon(
              onPressed: () => context.go('/app/trainings/${mine['id']}'),
              icon: const Icon(Icons.check_circle_outline),
              label: Text('Applied · ${labelOf(enrollmentStatusLabels, mine['status'])}'),
            );
          } else if (user.can('training.apply') && p['is_public'] == true) {
            action = FilledButton.icon(onPressed: () => _enroll(context, ref, p), icon: const Icon(Icons.send), label: const Text('Apply now'));
          } else {
            action = const SizedBox.shrink();
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => context.go('/training'), icon: const Icon(Icons.arrow_back), label: const Text('All training'))),
            Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(p['title'], style: Theme.of(context).textTheme.headlineSmall),
              action,
            ]),
            if (full && mine == null)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: Text('All slots are currently filled. You can still apply; the provider may accept you if a slot opens.',
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            const SizedBox(height: AppSpacing.md),
            ProgramDetailBody(program: p),
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- resident: my trainings

final _mineProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/enrollments/mine', query: {'pageSize': 100}) as Json,
);

class MyTrainingsPage extends ConsumerWidget {
  const MyTrainingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_mineProvider);
    return AppShell(
      title: 'My trainings',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('My trainings', style: Theme.of(context).textTheme.headlineSmall)),
          OutlinedButton.icon(onPressed: () => context.go('/training'), icon: const Icon(Icons.search), label: const Text('Find training')),
        ]),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) {
              return const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text("You haven't applied to any training yet. See Skills to learn for courses that match the skills employers ask for."),
                ),
              );
            }
            return Card(
              child: Column(children: [
                for (final e in rows) ...[
                  ListTile(
                    title: Text(e['title'], style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${e['provider_name']} · applied ${DateFormat('MMM d, yyyy').format(DateTime.parse(e['applied_at']).toLocal())}'
                        '${e['has_certificate'] == true ? ' · certificate available' : ''}'
                        '${waitlistText(e) == null ? '' : ' · ${waitlistText(e)}'}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [LabelChip(e['status'], enrollmentStatusLabels), const Icon(Icons.chevron_right)]),
                    onTap: () => context.go('/app/trainings/${e['id']}'),
                  ),
                  if (e != rows.last) const Divider(height: 1),
                ],
              ]),
            );
          },
        ),
      ]),
    );
  }
}

final _enrollmentProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/enrollments/$id') as Json,
);

class EnrollmentDetailPage extends ConsumerWidget {
  const EnrollmentDetailPage({super.key, required this.enrollmentId});
  final String enrollmentId;

  Future<void> _withdraw(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Withdraw application?'),
        content: const Text('The training provider will be told you are no longer interested. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Withdraw')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).post('/enrollments/$enrollmentId/withdraw');
      ref.invalidate(_enrollmentProvider(enrollmentId));
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_enrollmentProvider(enrollmentId));
    return AppShell(
      title: 'Training',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/trainings'), icon: const Icon(Icons.arrow_back), label: const Text('My trainings'))),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (e) {
            final history = ((e['history'] as List?) ?? const []).cast<Json>();
            final contact = [e['provider_contact_email'], e['provider_contact_phone']].whereType<String>().join(' · ');
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(e['title'], style: Theme.of(context).textTheme.headlineSmall),
                LabelChip(e['status'], enrollmentStatusLabels),
              ]),
              Text([e['provider_name'], scheduleText(e)].join(' · '), style: const TextStyle(color: AppColors.textMuted)),
              if (contact.isNotEmpty) Text('Provider contact: $contact'),
              if (waitlistText(e) != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: MessageBanner.info('All slots are taken for now. You are number ${e['waitlist_position']} on the waiting list. '
                      'If a slot opens, the provider may accept you; you will get a notification. You can withdraw at any time.'),
                ),
              if (e['status'] == 'completed')
                const Padding(
                  padding: EdgeInsets.only(top: AppSpacing.sm),
                  child: MessageBanner.info('Completed. Skills taught in this course were added to your profile at beginner level where missing — '
                      'update the level in My profile if you are more skilled.'),
                ),
              if (e['status'] == 'completed') ...[
                const SizedBox(height: AppSpacing.sm),
                if (e['certificate_file_id'] != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () => downloadFile(context, ref, e['certificate_file_id'] as String),
                      icon: const Icon(Icons.workspace_premium_outlined),
                      label: const Text('Download certificate'),
                    ),
                  )
                else
                  const Text('The provider has not uploaded a certificate of completion yet. Ask them if you need one.',
                      style: TextStyle(color: AppColors.textMuted)),
              ],
              const SizedBox(height: AppSpacing.md),
              Wrap(spacing: AppSpacing.sm, children: [
                OutlinedButton(onPressed: () => context.go('/training/${e['program_id']}'), child: const Text('View programme')),
                if (enrollmentWithdrawable.contains(e['status']))
                  TextButton(onPressed: () => _withdraw(context, ref), child: const Text('Withdraw application')),
              ]),
              const SizedBox(height: AppSpacing.md),
              StatusTimeline(history: history, labels: enrollmentStatusLabels),
            ]);
          },
        ),
      ]),
    );
  }
}
