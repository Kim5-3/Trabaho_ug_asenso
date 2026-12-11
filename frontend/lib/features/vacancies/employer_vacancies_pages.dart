import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart';
import '../profile/profile_controller.dart';
import '../profile/profile_sections.dart';
import 'vacancy_form.dart';

final _myVacanciesProvider = FutureProvider.autoDispose.family<Json, String?>((ref, status) async {
  return await ref.read(apiClientProvider).get('/vacancies/mine', query: {'status': status, 'pageSize': 100}) as Json;
});

final _myBusinessesSummaryProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final body = await ref.read(apiClientProvider).get('/businesses/mine') as Json;
  return (body['data'] as List).cast<Json>();
});

/// Employer: manage vacancies.
class EmployerVacanciesPage extends ConsumerStatefulWidget {
  const EmployerVacanciesPage({super.key});
  @override
  ConsumerState<EmployerVacanciesPage> createState() => _EmployerVacanciesPageState();
}

class _EmployerVacanciesPageState extends ConsumerState<EmployerVacanciesPage> {
  String? _status;

  void _refresh() => ref.invalidate(_myVacanciesProvider);

  Future<void> _run(Future<dynamic> Function() action, String done) async {
    try {
      await action();
      _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _create(List<Json> verified) async {
    final api = ref.read(apiClientProvider);
    final ok = await showVacancyForm(context, ref, businesses: verified, onSave: (body, submit) => api.post('/vacancies', {...body, 'submit': submit}));
    if (ok == true) _refresh();
  }

  Future<void> _edit(Json v) async {
    final api = ref.read(apiClientProvider);
    final ok = await showVacancyForm(context, ref, existing: v, onSave: (body, submit) async {
      await api.put('/vacancies/${v['id']}', body);
      if (submit) await api.post('/vacancies/${v['id']}/submit');
    });
    if (ok == true) _refresh();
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
    final businesses = ref.watch(_myBusinessesSummaryProvider);
    final vacancies = ref.watch(_myVacanciesProvider(_status));
    final verified = (businesses.value ?? const <Json>[]).where((b) => b['verification_status'] == 'verified').toList();
    final api = ref.read(apiClientProvider);

    return AppShell(
      title: 'Vacancies',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Job vacancies', style: Theme.of(context).textTheme.headlineSmall)),
          FilledButton.icon(
            onPressed: verified.isEmpty ? null : () => _create(verified),
            icon: const Icon(Icons.add),
            label: const Text('Post a vacancy'),
          ),
        ]),
        const SizedBox(height: AppSpacing.sm),
        if (businesses.hasValue && verified.isEmpty)
          MessageBanner.info(businesses.value!.isEmpty
              ? 'Register your business first (My business). Vacancies can be posted once PESO verifies it.'
              : 'Your business is not verified yet. You can post vacancies once PESO verifies it.'),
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
        vacancies.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No vacancies here yet.')));
            return Column(children: [
              for (final v in rows) ...[
                JobCard(
                  vacancy: v,
                  onTap: () => context.go('/app/vacancies/${v['id']}/applicants'),
                  trailing: LabelChip(v['status'], vacancyStatusLabels),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: AppSpacing.md),
                  child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    TextButton.icon(
                      onPressed: () => context.go('/app/vacancies/${v['id']}/applicants'),
                      icon: const Icon(Icons.people_outline),
                      label: Text('Applicants (${v['application_count']}${(v['new_application_count'] as int) > 0 ? ', ${v['new_application_count']} new' : ''})'),
                    ),
                    if (!['closed', 'expired'].contains(v['status']))
                      TextButton.icon(onPressed: () => _edit(v), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
                    if (['draft', 'rejected'].contains(v['status']))
                      TextButton.icon(
                        onPressed: () => _run(() => api.post('/vacancies/${v['id']}/submit'), 'Submitted for approval'),
                        icon: const Icon(Icons.send_outlined),
                        label: const Text('Submit for approval'),
                      ),
                    if (['approved', 'pending_approval'].contains(v['status']))
                      TextButton.icon(
                        onPressed: () async {
                          if (await _confirm('Close vacancy?', 'It will no longer be visible or accept applications.')) {
                            await _run(() => api.post('/vacancies/${v['id']}/close'), 'Vacancy closed');
                          }
                        },
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Close'),
                      ),
                    if (['draft', 'rejected'].contains(v['status']))
                      TextButton.icon(
                        onPressed: () async {
                          if (await _confirm('Delete vacancy?', 'This draft will be removed.')) {
                            await _run(() => api.delete('/vacancies/${v['id']}'), 'Vacancy deleted');
                          }
                        },
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete'),
                      ),
                    if (v['status'] == 'rejected' && v['review_notes'] != null)
                      Text('PESO: ${v['review_notes']}', style: const TextStyle(color: AppColors.danger)),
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

// ---------------------------------------------------------------- applicants

final _vacancyProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/vacancies/$id') as Json,
);
final _applicantsProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/vacancies/$id/applications', query: {'pageSize': 100}) as Json,
);

/// Next steps an employer can take from each status (mirrors backend workflow rules).
const _nextSteps = <String, List<String>>{
  'submitted': ['under_review', 'not_selected'],
  'under_review': ['shortlisted', 'not_selected'],
  'shortlisted': ['interview', 'not_selected'],
  'interview': ['hired', 'not_selected'],
};

class VacancyApplicantsPage extends ConsumerWidget {
  const VacancyApplicantsPage({super.key, required this.vacancyId});
  final String vacancyId;

  Future<void> _changeStatus(BuildContext context, WidgetRef ref, Json a, String to) async {
    final note = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Mark as "${applicationStatusLabels[to]}"',
      submitLabel: 'Update',
      onSubmit: () => ref.read(apiClientProvider).patch('/applications/${a['id']}/status', {
        'status': to,
        'note': note.text.trim().isEmpty ? null : note.text.trim(),
      }),
      builder: (context, setState) => [
        Text('${a['first_name']} ${a['last_name']} will be notified.'),
        if (to == 'hired') const Text('\nThis will be recorded as a successful placement.', style: TextStyle(color: AppColors.success)),
        formGap,
        TextFormField(controller: note, maxLines: 3, decoration: const InputDecoration(labelText: 'Message to the applicant (optional)',
            hintText: 'e.g. interview schedule, documents to bring')),
      ],
    );
    if (ok == true) ref.invalidate(_applicantsProvider(vacancyId));
  }

  Future<void> _viewProfile(BuildContext context, WidgetRef ref, Json a) async {
    try {
      final body = await ref.read(apiClientProvider).get('/applications/${a['id']}/applicant') as Json;
      final p = ResidentProfile({...body, 'preferredCategories': const [], 'completeness': {'percent': 0, 'missing': const []}});
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${a['first_name']} ${a['last_name']}'),
          content: SizedBox(
            width: 640,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (p.profile['headline'] != null) Text(p.profile['headline']),
                const SizedBox(height: AppSpacing.md),
                SkillsSection(profile: p),
                const SizedBox(height: AppSpacing.sm),
                EntryListSection(title: 'Work experience', entries: p.experience, emptyText: 'None listed.',
                    titleOf: (e) => e['job_title'], subtitleOf: experienceSubtitle),
                const SizedBox(height: AppSpacing.sm),
                EntryListSection(title: 'Education', entries: p.education, emptyText: 'None listed.',
                    titleOf: (e) => e['school_name'], subtitleOf: educationSubtitle),
                const SizedBox(height: AppSpacing.sm),
                EntryListSection(title: 'Certifications', entries: p.certifications, emptyText: 'None listed.',
                    titleOf: (e) => e['name'], subtitleOf: certificationSubtitle, trailingOf: verificationChip),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
        ),
      );
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vacancy = ref.watch(_vacancyProvider(vacancyId));
    final applicants = ref.watch(_applicantsProvider(vacancyId));
    return AppShell(
      title: 'Applicants',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/vacancies'), icon: const Icon(Icons.arrow_back), label: const Text('All vacancies'))),
        vacancy.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (v) => Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(v['title'], style: Theme.of(context).textTheme.headlineSmall),
            LabelChip(v['status'], vacancyStatusLabels),
            Text(deadlineText(v['application_deadline']), style: const TextStyle(color: AppColors.textMuted)),
          ]),
        ),
        const SizedBox(height: AppSpacing.md),
        const Text('Applicants are listed in the order they applied. Recommendations never decide hiring — you do.',
            style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        applicants.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No applicants yet.')));
            return Column(children: [
              for (final a in rows)
                Card(
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('${a['first_name']} ${a['last_name']}', style: Theme.of(context).textTheme.titleMedium)),
                        if (a['referred'] == true)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: Tooltip(message: 'Referred by PESO or the barangay office', child: Chip(label: Text('Referred'), visualDensity: VisualDensity.compact)),
                          ),
                        LabelChip(a['status'], applicationStatusLabels),
                      ]),
                      Text([
                        a['barangay_name'],
                        if (a['education_level_name'] != null) a['education_level_name'],
                        'applied ${DateFormat('MMM d').format(DateTime.parse(a['submitted_at']).toLocal())}',
                      ].whereType<String>().join(' · '), style: const TextStyle(color: AppColors.textMuted)),
                      if (a['headline'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(a['headline'])),
                      if (a['profile_shared'] == true)
                        Text([a['email'], a['phone']].whereType<String>().join(' · '))
                      else
                        const Text('This applicant chose not to share their profile or contact details. PESO can assist with contact.',
                            style: TextStyle(color: AppColors.textMuted, fontStyle: FontStyle.italic)),
                      if (a['cover_note'] != null)
                        Padding(padding: const EdgeInsets.only(top: 6), child: Text('“${a['cover_note']}”')),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(spacing: 8, runSpacing: 4, children: [
                        if (a['profile_shared'] == true)
                          OutlinedButton.icon(onPressed: () => _viewProfile(context, ref, a), icon: const Icon(Icons.badge_outlined), label: const Text('View profile')),
                        for (final to in _nextSteps[a['status']] ?? const <String>[])
                          to == 'not_selected'
                              ? TextButton(onPressed: () => _changeStatus(context, ref, a, to), child: const Text('Not selected'))
                              : FilledButton.tonal(onPressed: () => _changeStatus(context, ref, a, to), child: Text('Move to: ${labelOf(applicationStatusLabels, to)}')),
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
