import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../matching/matching_pages.dart' show HowYouMatchCard, vacancyMatchProvider;
import '../profile/profile_controller.dart' show Json;
import 'job_widgets.dart';

typedef JobQuery = ({String q, int? categoryId, String? employmentType, int? barangayId, String sort, int page});

final jobSearchProvider = FutureProvider.autoDispose.family<Json, JobQuery>((ref, f) async {
  return await ref.read(apiClientProvider).get('/vacancies', query: {
    'q': f.q, 'categoryId': f.categoryId, 'employmentType': f.employmentType, 'barangayId': f.barangayId,
    'sort': f.sort, 'page': f.page, 'pageSize': 10,
  }) as Json;
});

/// Public job search.
class JobsSearchPage extends ConsumerStatefulWidget {
  const JobsSearchPage({super.key, this.initialQuery = ''});
  final String initialQuery;
  @override
  ConsumerState<JobsSearchPage> createState() => _JobsSearchPageState();
}

class _JobsSearchPageState extends ConsumerState<JobsSearchPage> {
  late final _search = TextEditingController(text: widget.initialQuery);
  late JobQuery _query = (q: widget.initialQuery, categoryId: null, employmentType: null, barangayId: null, sort: 'newest', page: 1);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _set(JobQuery q) => setState(() => _query = q);

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(jobCategoriesProvider).value ?? const <RefItem>[];
    final barangays = ref.watch(barangaysProvider).value ?? const <RefItem>[];
    final results = ref.watch(jobSearchProvider(_query));
    final q = _query;

    return PublicScaffold(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Find jobs', subtitle: 'Only vacancies from employers verified by PESO are listed.'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 320,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Job title, skill or employer',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: 'Search',
                      icon: const Icon(Icons.arrow_forward),
                      onPressed: () => _set((q: _search.text.trim(), categoryId: q.categoryId, employmentType: q.employmentType, barangayId: q.barangayId, sort: q.sort, page: 1)),
                    ),
                  ),
                  onSubmitted: (v) => _set((q: v.trim(), categoryId: q.categoryId, employmentType: q.employmentType, barangayId: q.barangayId, sort: q.sort, page: 1)),
                ),
              ),
              SizedBox(
                width: 230,
                child: SelectField<int>(emptyLabel: 'Any', label: 'Category', value: q.categoryId, options: {for (final c in categories) c.id: c.name},
                    onChanged: (v) => _set((q: q.q, categoryId: v, employmentType: q.employmentType, barangayId: q.barangayId, sort: q.sort, page: 1))),
              ),
              SizedBox(
                width: 200,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Type', value: q.employmentType,
                    options: Map.fromEntries(employmentTypeLabels.entries.where((e) => e.key != 'self_employment')),
                    onChanged: (v) => _set((q: q.q, categoryId: q.categoryId, employmentType: v, barangayId: q.barangayId, sort: q.sort, page: 1))),
              ),
              SizedBox(
                width: 200,
                child: SelectField<int>(emptyLabel: 'Any', label: 'Barangay', value: q.barangayId, options: {for (final b in barangays) b.id: b.name},
                    onChanged: (v) => _set((q: q.q, categoryId: q.categoryId, employmentType: q.employmentType, barangayId: v, sort: q.sort, page: 1))),
              ),
              SizedBox(
                width: 180,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Sort by', value: q.sort, required: true,
                    options: const {'newest': 'Newest', 'deadline': 'Closing soon', 'salary': 'Highest salary'},
                    onChanged: (v) => _set((q: q.q, categoryId: q.categoryId, employmentType: q.employmentType, barangayId: q.barangayId, sort: v ?? 'newest', page: 1))),
              ),
            ]),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        results.when(
          loading: () => const SkeletonList(),
          error: (e, _) => ErrorState(message: 'Jobs could not be loaded. Check your connection and try again.', onRetry: () => ref.invalidate(jobSearchProvider)),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            final total = body['total'] as int;
            final pages = (total / 10).ceil();
            if (rows.isEmpty) {
              return Card(
                child: EmptyState(
                  icon: Icons.work_outline,
                  title: 'No open vacancies match your search',
                  message: 'Try fewer filters, or check back later as verified employers post new jobs.',
                  actionLabel: q.q.isNotEmpty || q.categoryId != null || q.employmentType != null || q.barangayId != null ? 'Clear filters' : null,
                  onAction: () {
                    _search.clear();
                    _set((q: '', categoryId: null, employmentType: null, barangayId: null, sort: q.sort, page: 1));
                  },
                ),
              );
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('$total open vacanc${total == 1 ? 'y' : 'ies'}', style: const TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: AppSpacing.sm),
              ResponsiveGrid(minItemWidth: 520, maxColumns: 2, children: [
                for (final v in rows) JobCard(vacancy: v, onTap: () => context.go('/jobs/${v['id']}')),
              ]),
              const SizedBox(height: AppSpacing.md),
              if (pages > 1)
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(
                    tooltip: 'Previous page',
                    onPressed: q.page > 1 ? () => _set((q: q.q, categoryId: q.categoryId, employmentType: q.employmentType, barangayId: q.barangayId, sort: q.sort, page: q.page - 1)) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('Page ${q.page} of $pages'),
                  IconButton(
                    tooltip: 'Next page',
                    onPressed: q.page < pages ? () => _set((q: q.q, categoryId: q.categoryId, employmentType: q.employmentType, barangayId: q.barangayId, sort: q.sort, page: q.page + 1)) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ]),
            ]);
          },
        ),
      ]),
    );
  }
}

final jobDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  ref.watch(authControllerProvider.select((s) => s.user?.id)); // include my_application once signed in
  return await ref.read(apiClientProvider).get('/vacancies/$id') as Json;
});

/// Shared detail body (public page, employer and reviewer views).
class VacancyDetailBody extends StatelessWidget {
  const VacancyDetailBody({super.key, required this.vacancy});
  final Json vacancy;

  @override
  Widget build(BuildContext context) {
    final v = vacancy;
    final skills = ((v['skills'] as List?) ?? const []).cast<Json>();
    final months = (v['min_experience_months'] as num?)?.toInt() ?? 0;
    final t = Theme.of(context).textTheme;
    Widget row(String k, String val) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 170, child: Text(k, style: const TextStyle(color: AppColors.textMuted))),
            Expanded(child: Text(val, style: const TextStyle(fontWeight: FontWeight.w500))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            row('Employer', '${v['business_trade_name'] ?? v['business_name']}${v['business_verification_status'] == 'verified' ? '  ✓ verified' : ''}'),
            row('Location', [v['address'], locationText(v)].where((s) => s != null && s.toString().isNotEmpty).join(', ')),
            row('Salary', salaryText(v)),
            row('Employment type', labelOf(employmentTypeLabels, v['employment_type'])),
            row('Work arrangement', labelOf(workArrangementLabels, v['work_arrangement'])),
            row('Openings', '${v['openings']}'),
            row('Category', v['category_name'] ?? '—'),
            row('Deadline', deadlineText(v['application_deadline'])),
          ]),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('About the job', style: t.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(v['description'] ?? ''),
          ]),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Qualifications', style: t.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            row('Education', v['min_education_level_name'] == null
                ? 'No minimum stated'
                : '${v['min_education_level_name']} or higher${v['education_mandatory'] == true ? ' (required)' : ' (preferred)'}'),
            row('Experience', months == 0
                ? 'No experience required'
                : '${months >= 12 ? '${(months / 12).toStringAsFixed(months % 12 == 0 ? 0 : 1)} year(s)' : '$months month(s)'}'
                    '${v['experience_mandatory'] == true ? ' (required)' : ' (preferred)'}'),
            const SizedBox(height: AppSpacing.sm),
            const Text('Skills', style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 6),
            if (skills.isEmpty) const Text('No specific skills listed.'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in skills)
                Chip(
                  avatar: Icon(s['is_mandatory'] == true ? Icons.star : Icons.star_border, size: 18, color: AppColors.teal),
                  label: Text('${s['name']}${(s['min_proficiency'] as int) > 1 ? ' · ${proficiencyLabels[s['min_proficiency']]}+' : ''}'),
                ),
            ]),
            const SizedBox(height: 6),
            const Text('★ required   ☆ preferred', style: TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
          ]),
        ),
      ),
    ]);
  }
}

class JobDetailPage extends ConsumerWidget {
  const JobDetailPage({super.key, required this.vacancyId});
  final String vacancyId;

  Future<void> _apply(BuildContext context, WidgetRef ref, Json v) async {
    final note = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Apply for ${v['title']}',
      submitLabel: 'Submit application',
      onSubmit: () => ref.read(apiClientProvider).post('/vacancies/$vacancyId/apply', {
        'coverNote': note.text.trim().isEmpty ? null : note.text.trim(),
      }),
      builder: (context, setState) => [
        const Text('Your profile will be used for this application. If you allowed it, the employer can see your skills, '
            'education, experience and contact details. Your birth date and address are never shared.'),
        formGap,
        TextFormField(
          controller: note,
          maxLines: 4,
          maxLength: 2000,
          decoration: const InputDecoration(labelText: 'Message to the employer (optional)', hintText: 'Why are you a good fit? When can you start?'),
        ),
      ],
    );
    if (ok == true) {
      ref.invalidate(jobDetailProvider(vacancyId));
      ref.invalidate(vacancyMatchProvider(vacancyId));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Application submitted. Track it under My applications.')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final async = ref.watch(jobDetailProvider(vacancyId));
    return PublicScaffold(
      child: async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'This vacancy is no longer available.' : 'Could not load the vacancy: $e'),
          const SizedBox(height: AppSpacing.md),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: () => context.go('/jobs'), child: const Text('Browse other jobs'))),
        ]),
        data: (v) {
          final mine = v['my_application'] as Json?;
          final user = auth.user;
          Widget action;
          if (user == null) {
            action = FilledButton(onPressed: () => context.go('/login?from=${Uri.encodeComponent('/jobs/$vacancyId')}'), child: const Text('Sign in to apply'));
          } else if (mine != null) {
            action = OutlinedButton.icon(
              onPressed: () => context.go('/app/applications/${mine['id']}'),
              icon: const Icon(Icons.check_circle_outline),
              label: Text('Applied · ${labelOf(applicationStatusLabels, mine['status'])}'),
            );
          } else if (user.can('jobs.apply') && v['is_public'] == true) {
            action = FilledButton.icon(onPressed: () => _apply(context, ref, v), icon: const Icon(Icons.send), label: const Text('Apply now'));
          } else {
            action = const SizedBox.shrink();
          }
          final employer = '${v['business_trade_name'] ?? v['business_name'] ?? ''}';
          final hasPay = v['salary_min'] != null || v['salary_max'] != null;
          final wide = MediaQuery.sizeOf(context).width >= 1100;
          final header = Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Wrap(spacing: AppSpacing.lg, runSpacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    OrgInitials(employer, size: 56),
                    const SizedBox(width: 16),
                    Flexible(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(v['title'], style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 4),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(child: Text(employer, style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700, fontSize: 16))),
                          if (v['business_verification_status'] == 'verified') ...[
                            const SizedBox(width: 6),
                            const Tooltip(message: 'Employer verified by PESO', child: Icon(Icons.verified, size: 18, color: AppColors.blue)),
                          ],
                        ]),
                        const SizedBox(height: 12),
                        Wrap(spacing: 18, runSpacing: 8, children: [
                          if (locationText(v).isNotEmpty) MetaPill(Icons.place_outlined, locationText(v)),
                          MetaPill(Icons.work_outline, labelOf(employmentTypeLabels, v['employment_type'])),
                          if (hasPay) MetaPill(Icons.payments_outlined, salaryText(v), color: AppColors.successText),
                          if (v['application_deadline'] != null) MetaPill(Icons.event_outlined, deadlineText(v['application_deadline'])),
                        ]),
                      ]),
                    ),
                  ]),
                ),
                action,
              ]),
            ),
          );
          final side = <Widget>[
            if (user != null && user.can('recommendations.view_own') && v['is_public'] == true) HowYouMatchCard(vacancyId: vacancyId),
            if (user != null && user.can('referrals.create') && v['is_public'] == true)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: const Text('Find matching residents'),
                  subtitle: const Text('Residents whose profiles fit this vacancy, for referral'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/app/matching/vacancies/$vacancyId'),
                ),
              ),
          ];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => context.go('/jobs'), icon: const Icon(Icons.arrow_back), label: const Text('All jobs'))),
            const SizedBox(height: AppSpacing.sm),
            header,
            const SizedBox(height: AppSpacing.md),
            if (wide && side.isNotEmpty)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 2, child: VacancyDetailBody(vacancy: v)),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final w in side) Padding(padding: const EdgeInsets.only(bottom: AppSpacing.md), child: w)])),
              ])
            else ...[
              for (final w in side) Padding(padding: const EdgeInsets.only(bottom: AppSpacing.md), child: w),
              VacancyDetailBody(vacancy: v),
            ],
          ]);
        },
      ),
    );
  }
}
