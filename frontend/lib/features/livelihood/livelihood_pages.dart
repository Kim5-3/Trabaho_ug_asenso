import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'application_documents.dart';
import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../business/business_shared.dart' show StatusChip;
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart' show LabelChip, PublicScaffold, StatusTimeline, vacancyStatusLabels;
import '../profile/profile_controller.dart' show Json, residentProfileProvider;
import 'livelihood_shared.dart';

typedef LivelihoodQuery = ({String q, int? categoryId, String? assistanceType, String? beneficiary, String sort, int page});

final livelihoodSearchProvider = FutureProvider.autoDispose.family<Json, LivelihoodQuery>((ref, f) async {
  return await ref.read(apiClientProvider).get('/livelihood/programs', query: {
    'q': f.q, 'categoryId': f.categoryId, 'assistanceType': f.assistanceType, 'beneficiary': f.beneficiary,
    'sort': f.sort, 'page': f.page, 'pageSize': 10,
  }) as Json;
});

/// Public livelihood programme search.
class LivelihoodSearchPage extends ConsumerStatefulWidget {
  const LivelihoodSearchPage({super.key, this.initialBeneficiary});
  final String? initialBeneficiary;
  @override
  ConsumerState<LivelihoodSearchPage> createState() => _LivelihoodSearchPageState();
}

class _LivelihoodSearchPageState extends ConsumerState<LivelihoodSearchPage> {
  final _search = TextEditingController();
  late LivelihoodQuery _query = (
    q: '', categoryId: null, assistanceType: null,
    beneficiary: beneficiaryLabels.containsKey(widget.initialBeneficiary) ? widget.initialBeneficiary : null,
    sort: 'newest', page: 1,
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  LivelihoodQuery _with({String? q, int? Function()? category, String? Function()? assistance, String? Function()? beneficiary, String? sort, int page = 1}) => (
        q: q ?? _query.q,
        categoryId: category == null ? _query.categoryId : category(),
        assistanceType: assistance == null ? _query.assistanceType : assistance(),
        beneficiary: beneficiary == null ? _query.beneficiary : beneficiary(),
        sort: sort ?? _query.sort,
        page: page,
      );

  void _set(LivelihoodQuery q) => setState(() => _query = q);

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(livelihoodCategoriesProvider).value ?? const <RefItem>[];
    final results = ref.watch(livelihoodSearchProvider(_query));
    final q = _query;
    return PublicScaffold(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Livelihood programmes', subtitle: 'Starter kits, grants, loans and other support from agencies confirmed by PESO. Apply here; PESO assesses every application.'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Programme or agency',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(tooltip: 'Search', icon: const Icon(Icons.arrow_forward), onPressed: () => _set(_with(q: _search.text.trim()))),
                  ),
                  onSubmitted: (v) => _set(_with(q: v.trim())),
                ),
              ),
              SizedBox(
                width: 220,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Who it is for', value: q.beneficiary, options: beneficiaryLabels,
                    onChanged: (v) => _set(_with(beneficiary: () => v))),
              ),
              SizedBox(
                width: 200,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Assistance', value: q.assistanceType, options: assistanceTypeLabels,
                    onChanged: (v) => _set(_with(assistance: () => v))),
              ),
              SizedBox(
                width: 220,
                child: SelectField<int>(emptyLabel: 'Any', label: 'Category', value: q.categoryId, options: {for (final c in categories) c.id: c.name},
                    onChanged: (v) => _set(_with(category: () => v))),
              ),
              SizedBox(
                width: 170,
                child: SelectField<String>(emptyLabel: 'Any', label: 'Sort by', value: q.sort, required: true,
                    options: const {'newest': 'Newest', 'deadline': 'Closing soon'}, onChanged: (v) => _set(_with(sort: v ?? 'newest'))),
              ),
            ]),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        results.when(
          loading: () => const SkeletonList(),
          error: (e, _) => ErrorState(message: 'Livelihood programmes could not be loaded. Check your connection and try again.', onRetry: () => ref.invalidate(livelihoodSearchProvider)),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            final total = body['total'] as int;
            final pages = (total / 10).ceil();
            if (rows.isEmpty) {
              return const Card(
                child: EmptyState(
                  icon: Icons.storefront_outlined,
                  title: 'No open livelihood programmes match',
                  message: 'PESO publishes programmes here as partner agencies open them. You can also ask at the PESO office.',
                ),
              );
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('$total open programme${total == 1 ? '' : 's'}', style: const TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: AppSpacing.sm),
              ResponsiveGrid(minItemWidth: 520, maxColumns: 2, children: [
                for (final p in rows) LivelihoodCard(program: p, onTap: () => context.go('/livelihood/${p['id']}')),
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

final livelihoodDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  ref.watch(authControllerProvider.select((s) => s.user?.id));
  return await ref.read(apiClientProvider).get('/livelihood/programs/$id') as Json;
});

class LivelihoodDetailPage extends ConsumerWidget {
  const LivelihoodDetailPage({super.key, required this.programId});
  final String programId;

  Future<void> _apply(BuildContext context, WidgetRef ref, Json p) async {
    final idea = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Apply for ${p['title']}',
      submitLabel: 'Submit application',
      onSubmit: () => ref.read(apiClientProvider).post('/livelihood/programs/$programId/apply', {
        'businessIdea': idea.text.trim().isEmpty ? null : idea.text.trim(),
      }),
      builder: (context, setState) => [
        const Text('PESO livelihood officers will review your application using your profile (name, barangay, current situation and contact '
            'details) and may refer it to the provider agency. You will be told of each step here.'),
        formGap,
        TextFormField(
          controller: idea,
          maxLines: 4,
          maxLength: 3000,
          decoration: const InputDecoration(labelText: 'Your livelihood or business idea (optional)',
              hintText: 'What would you do with the assistance? Where? Who would help you?'),
        ),
      ],
    );
    if (ok == true) {
      ref.invalidate(livelihoodDetailProvider(programId));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Application submitted. Track it under My livelihood.')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final async = ref.watch(livelihoodDetailProvider(programId));
    return PublicScaffold(
      child: async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'This programme is no longer available.' : 'Could not load the programme: $e'),
          const SizedBox(height: AppSpacing.md),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: () => context.go('/livelihood'), child: const Text('Browse other programmes'))),
        ]),
        data: (p) {
          final mine = p['my_application'] as Json?;
          final user = auth.user;
          Widget action;
          if (user == null) {
            action = FilledButton(onPressed: () => context.go('/login?from=${Uri.encodeComponent('/livelihood/$programId')}'), child: const Text('Sign in to apply'));
          } else if (mine != null) {
            action = OutlinedButton.icon(
              onPressed: () => context.go('/app/livelihood/applications/${mine['id']}'),
              icon: const Icon(Icons.check_circle_outline),
              label: Text('Applied · ${labelOf(livelihoodStatusLabels, mine['status'])}'),
            );
          } else if (user.can('livelihood.apply') && p['is_public'] == true) {
            action = FilledButton.icon(onPressed: () => _apply(context, ref, p), icon: const Icon(Icons.send), label: const Text('Apply now'));
          } else {
            action = const SizedBox.shrink();
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: () => context.go('/livelihood'), icon: const Icon(Icons.arrow_back), label: const Text('All programmes'))),
            Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(p['title'], style: Theme.of(context).textTheme.headlineSmall),
              action,
            ]),
            if (p['targets_me'] == false && mine == null)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: MessageBanner.info('This programme is aimed at other groups than your current situation in your profile. '
                    'You may still apply; PESO decides on eligibility.'),
              ),
            const SizedBox(height: AppSpacing.md),
            LivelihoodDetailBody(program: p),
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- resident

final _mineProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/livelihood/applications/mine', query: {'pageSize': 100}) as Json,
);

class MyLivelihoodPage extends ConsumerWidget {
  const MyLivelihoodPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_mineProvider);
    final status = ref.watch(residentProfileProvider).value?.profile['employment_status'] as String?;
    return AppShell(
      title: 'My livelihood',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('My livelihood applications', style: Theme.of(context).textTheme.headlineSmall),
          OutlinedButton.icon(
            onPressed: () => context.go(status == null ? '/livelihood' : '/livelihood?for=$status'),
            icon: const Icon(Icons.search),
            label: const Text('Find programmes for me'),
          ),
        ]),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) {
              return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text("You haven't applied to any livelihood programme yet.")));
            }
            return Card(
              child: Column(children: [
                for (final a in rows) ...[
                  ListTile(
                    title: Text(a['title'], style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${a['provider_name']} · ${labelOf(assistanceTypeLabels, a['assistance_type'])} · '
                        'applied ${DateFormat('MMM d, yyyy').format(DateTime.parse(a['submitted_at']).toLocal())}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [LabelChip(a['status'], livelihoodStatusLabels), const Icon(Icons.chevron_right)]),
                    onTap: () => context.go('/app/livelihood/applications/${a['id']}'),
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

/// API path of an application: the resident's own, or a staff-managed resident's (staff acting for them).
String livelihoodApplicationPath(String id, [String? residentId]) =>
    residentId == null ? '/livelihood/applications/$id' : '/residents/$residentId/livelihood-applications/$id';

final _applicationProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, path) async => await ref.read(apiClientProvider).get(path) as Json,
);

class LivelihoodApplicationPage extends ConsumerWidget {
  const LivelihoodApplicationPage({super.key, required this.applicationId, this.residentId});
  final String applicationId;

  /// Set when staff open the application of a staff-managed resident.
  final String? residentId;
  String get _path => livelihoodApplicationPath(applicationId, residentId);

  Future<void> _withdraw(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Withdraw application?'),
        content: Text(residentId == null
            ? 'PESO will stop processing it. This cannot be undone.'
            : 'Withdraw only if the resident asked for it. PESO will stop processing it. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Withdraw')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).post('$_path/withdraw');
      ref.invalidate(_applicationProvider(_path));
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_applicationProvider(_path));
    return AppShell(
      title: 'Livelihood application',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: residentId == null
              ? TextButton.icon(onPressed: () => context.go('/app/livelihood/applications'), icon: const Icon(Icons.arrow_back), label: const Text('My livelihood'))
              : TextButton.icon(onPressed: () => context.go('/app/residents/$residentId'), icon: const Icon(Icons.arrow_back), label: const Text('Resident record')),
        ),
        if (residentId != null)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.sm),
            child: MessageBanner.info('Staff-managed resident: you are keeping this application up to date for them. '
                'Upload only documents the resident showed you, and give them the result in person.'),
          ),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (a) {
            final docs = ((a['required_documents'] as List?) ?? const []).cast<String>();
            final contact = [a['provider_contact_email'], a['provider_contact_phone']].whereType<String>().join(' · ');
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(a['title'], style: Theme.of(context).textTheme.headlineSmall),
                LabelChip(a['status'], livelihoodStatusLabels),
              ]),
              Text('${a['provider_name']} · ${labelOf(assistanceTypeLabels, a['assistance_type'])}', style: const TextStyle(color: AppColors.textMuted)),
              if (contact.isNotEmpty) Text('Provider contact: $contact'),
              if (a['assistance_details'] != null)
                Padding(padding: const EdgeInsets.only(top: AppSpacing.sm), child: MessageBanner.info('Assistance: ${a['assistance_details']}')),
              const SizedBox(height: AppSpacing.md),
              Wrap(spacing: AppSpacing.sm, children: [
                OutlinedButton(onPressed: () => context.go('/livelihood/${a['program_id']}'), child: const Text('View programme')),
                if (livelihoodWithdrawable.contains(a['status']))
                  TextButton(onPressed: () => _withdraw(context, ref), child: const Text('Withdraw application')),
              ]),
              const SizedBox(height: AppSpacing.md),
              if (docs.isNotEmpty || ((a['documents'] as List?) ?? const []).isNotEmpty) ...[
                ApplicationDocumentsCard(
                    application: a, apiBase: residentId == null ? null : _path, onChanged: (_) => ref.invalidate(_applicationProvider(_path))),
                const SizedBox(height: AppSpacing.md),
              ],
              StatusTimeline(history: ((a['history'] as List?) ?? const []).cast<Json>(), labels: livelihoodStatusLabels),
            ]);
          },
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- PESO

final _staffProgramsProvider = FutureProvider.autoDispose.family<Json, String?>((ref, status) async {
  return await ref.read(apiClientProvider).get('/livelihood/programs/manage', query: {'status': status, 'pageSize': 100}) as Json;
});
final _providersProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final body = await ref.read(apiClientProvider).get('/livelihood/providers', query: {'pageSize': 100}) as Json;
  return (body['data'] as List).cast<Json>();
});

/// PESO: livelihood programmes and the provider directory.
class LivelihoodManagePage extends ConsumerStatefulWidget {
  const LivelihoodManagePage({super.key});
  @override
  ConsumerState<LivelihoodManagePage> createState() => _ManageState();
}

class _ManageState extends ConsumerState<LivelihoodManagePage> {
  String _tab = 'programs';
  String? _status;

  Future<void> _run(Future<dynamic> Function() action, String done) async {
    try {
      await action();
      ref.invalidate(_staffProgramsProvider);
      ref.invalidate(_providersProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    final providers = ref.watch(_providersProvider);
    return AppShell(
      title: 'Livelihood',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Livelihood programmes', style: Theme.of(context).textTheme.headlineSmall)),
          if (_tab == 'programs')
            FilledButton.icon(
              onPressed: (providers.value ?? const []).isEmpty
                  ? null
                  : () async {
                      final ok = await showLivelihoodProgramForm(context, ref, providers: providers.value!,
                          onSave: (body, publish) => api.post('/livelihood/programs', {...body, 'publish': publish}));
                      if (ok == true) ref.invalidate(_staffProgramsProvider);
                    },
              icon: const Icon(Icons.add),
              label: const Text('New programme'),
            )
          else
            FilledButton.icon(
              onPressed: () async {
                final ok = await showLivelihoodProviderForm(context, ref, onSave: (body) => api.post('/livelihood/providers', body));
                if (ok == true) ref.invalidate(_providersProvider);
              },
              icon: const Icon(Icons.add),
              label: const Text('Add provider'),
            ),
        ]),
        const SizedBox(height: 4),
        const Text('Only enter programmes and agencies you have confirmed. Every change is recorded in the audit log.',
            style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'programs', icon: Icon(Icons.volunteer_activism_outlined), label: Text('Programmes')),
            ButtonSegment(value: 'providers', icon: Icon(Icons.account_balance_outlined), label: Text('Providers')),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => setState(() => _tab = s.first),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_tab == 'programs') _programs(api) else _providerList(api, providers),
      ]),
    );
  }

  Widget _programs(ApiClient api) {
    final async = ref.watch(_staffProgramsProvider(_status));
    final providers = ref.watch(_providersProvider).value ?? const <Json>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (providers.isEmpty) const MessageBanner.info('Add a provider first (Providers tab), then create its programmes.'),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<String?>(
          segments: const [
            ButtonSegment(value: null, label: Text('All')),
            ButtonSegment(value: 'approved', label: Text('Published')),
            ButtonSegment(value: 'draft', label: Text('Drafts')),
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
          if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No programmes here yet.')));
          return Column(children: [
            for (final p in rows) ...[
              LivelihoodCard(
                program: p,
                onTap: () => context.go('/app/livelihood/programs/${p['id']}/applications'),
                trailing: LabelChip(p['status'], vacancyStatusLabels),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: AppSpacing.md),
                child: Wrap(spacing: 8, runSpacing: 4, children: [
                  TextButton.icon(
                    onPressed: () => context.go('/app/livelihood/programs/${p['id']}/applications'),
                    icon: const Icon(Icons.people_outline),
                    label: Text('Applications (${p['application_count']}${(p['new_application_count'] as int) > 0 ? ', ${p['new_application_count']} new' : ''})'),
                  ),
                  if (!['closed', 'expired'].contains(p['status']))
                    TextButton.icon(
                      onPressed: () async {
                        final ok = await showLivelihoodProgramForm(context, ref, existing: p, onSave: (body, publish) async {
                          await api.put('/livelihood/programs/${p['id']}', body);
                          if (publish) await api.post('/livelihood/programs/${p['id']}/publish');
                        });
                        if (ok == true) ref.invalidate(_staffProgramsProvider);
                      },
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                  if (p['status'] == 'draft') ...[
                    TextButton.icon(
                      onPressed: () => _run(() => api.post('/livelihood/programs/${p['id']}/publish'), 'Programme published'),
                      icon: const Icon(Icons.publish_outlined),
                      label: const Text('Publish'),
                    ),
                    TextButton.icon(
                      onPressed: () => _run(() => api.delete('/livelihood/programs/${p['id']}'), 'Draft deleted'),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete'),
                    ),
                  ],
                  if (p['status'] == 'approved')
                    TextButton.icon(
                      onPressed: () => _run(() => api.post('/livelihood/programs/${p['id']}/close'), 'Programme closed'),
                      icon: const Icon(Icons.lock_outline),
                      label: const Text('Close'),
                    ),
                ]),
              ),
            ],
          ]);
        },
      ),
    ]);
  }

  Widget _providerList(ApiClient api, AsyncValue<List<Json>> providers) => providers.when(
        loading: () => const SkeletonList(),
        error: (e, _) => MessageBanner.error(e.toString()),
        data: (rows) {
          if (rows.isEmpty) {
            return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No livelihood providers yet. Add the agencies PESO works with.')));
          }
          return Card(
            child: Column(children: [
              for (final p in rows) ...[
                ListTile(
                  title: Text(p['name']),
                  subtitle: Text([
                    labelOf(livelihoodProviderTypeLabels, p['provider_type']),
                    [p['barangay_name'], p['municipality']].where((s) => s != null).join(', '),
                    '${p['program_count']} programme(s)',
                    if (p['data_origin'] != 'live') '${p['data_origin']} record',
                  ].join(' · ')),
                  trailing: Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    StatusChip(p['verification_status'], labels: const {
                      'pending': 'Awaiting confirmation', 'verified': 'Confirmed', 'rejected': 'Rejected', 'suspended': 'Suspended',
                    }),
                    if (p['verification_status'] != 'verified')
                      TextButton(
                        onPressed: () => _run(() => api.post('/livelihood/providers/${p['id']}/status', {'status': 'verified'}), 'Provider confirmed'),
                        child: const Text('Confirm'),
                      ),
                    if (p['verification_status'] == 'verified')
                      TextButton(
                        onPressed: () => _run(() => api.post('/livelihood/providers/${p['id']}/status', {'status': 'suspended'}),
                            'Provider suspended; its programmes are hidden'),
                        child: const Text('Suspend'),
                      ),
                    IconButton(
                      tooltip: 'Edit',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () async {
                        final full = await api.get('/livelihood/providers/${p['id']}') as Json;
                        if (!mounted) return;
                        final ok = await showLivelihoodProviderForm(context, ref, existing: full,
                            onSave: (body) => api.put('/livelihood/providers/${p['id']}', body));
                        if (ok == true) ref.invalidate(_providersProvider);
                      },
                    ),
                  ]),
                ),
                if (p != rows.last) const Divider(height: 1),
              ],
            ]),
          );
        },
      );
}

final _programProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/livelihood/programs/$id') as Json,
);
final _applicationsProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/livelihood/programs/$id/applications', query: {'pageSize': 100}) as Json,
);

/// PESO: assess applications for one programme.
class LivelihoodApplicationsPage extends ConsumerWidget {
  const LivelihoodApplicationsPage({super.key, required this.programId});
  final String programId;

  Future<void> _move(BuildContext context, WidgetRef ref, Json a, String to) async {
    final note = TextEditingController();
    final internal = TextEditingController(text: a['assessment_notes'] ?? '');
    final assistance = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Mark as "${livelihoodStatusLabels[to]}"',
      submitLabel: 'Update',
      onSubmit: () => ref.read(apiClientProvider).patch('/livelihood/applications/${a['id']}/status', {
        'status': to,
        'note': note.text.trim().isEmpty ? null : note.text.trim(),
        'assessmentNotes': internal.text.trim().isEmpty ? null : internal.text.trim(),
        if (to == 'assistance_received') 'assistanceDetails': assistance.text.trim(),
      }),
      builder: (context, setState) => [
        Text(a['staff_managed'] == true
            ? '${a['first_name']} ${a['last_name']} has no online access, so they will not see this. Tell them in person or through the barangay staff who keep their record.'
            : '${a['first_name']} ${a['last_name']} will be notified.'),
        if (to == 'assistance_received') ...[
          const Text('\nThis is recorded as a livelihood started for PESO reporting.', style: TextStyle(color: AppColors.success)),
          formGap,
          TextFormField(controller: assistance, maxLines: 2, decoration: const InputDecoration(labelText: 'Assistance given (shown to the resident)'),
              validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
        ],
        formGap,
        TextFormField(
          controller: note,
          maxLines: 2,
          decoration: InputDecoration(labelText: to == 'rejected' ? 'Reason (shown to the resident)' : 'Message to the resident (optional)'),
          validator: (s) => to == 'rejected' && (s ?? '').trim().isEmpty ? 'Please give a reason' : null,
        ),
        formGap,
        TextFormField(controller: internal, maxLines: 3,
            decoration: const InputDecoration(labelText: 'Assessment notes (officers only)', helperText: 'Never shown to the resident.')),
      ],
    );
    if (ok == true) {
      ref.invalidate(_applicationsProvider(programId));
      ref.invalidate(_programProvider(programId));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final program = ref.watch(_programProvider(programId));
    final apps = ref.watch(_applicationsProvider(programId));
    return AppShell(
      title: 'Livelihood applications',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/livelihood'), icon: const Icon(Icons.arrow_back), label: const Text('All programmes'))),
        program.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (p) => Wrap(spacing: AppSpacing.md, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(p['title'], style: Theme.of(context).textTheme.headlineSmall),
            LabelChip(p['status'], vacancyStatusLabels),
            Text('${slotsLeftText(p)} · ${livelihoodDeadlineText(p)}', style: const TextStyle(color: AppColors.textMuted)),
          ]),
        ),
        const SizedBox(height: AppSpacing.md),
        apps.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            final slots = body['slots'] as int?;
            final full = slots != null && (body['slots_taken'] as int? ?? 0) >= slots;
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No applications yet.')));
            return Column(children: [
              for (final a in rows)
                Card(
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('${a['first_name']} ${a['last_name']}', style: Theme.of(context).textTheme.titleMedium)),
                        if (a['staff_managed'] == true)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: Tooltip(message: 'No online access: barangay or PESO staff applied and keep the documents for them',
                                child: Chip(label: Text('Staff-managed'), visualDensity: VisualDensity.compact)),
                          ),
                        if (a['referred'] == true)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: Tooltip(message: 'Referred by PESO or the barangay office', child: Chip(label: Text('Referred'), visualDensity: VisualDensity.compact)),
                          ),
                        LabelChip(a['status'], livelihoodStatusLabels),
                      ]),
                      Text([
                        a['barangay_name'],
                        labelOf(employmentStatusLabels, a['employment_status']),
                        'applied ${DateFormat('MMM d').format(DateTime.parse(a['submitted_at']).toLocal())}',
                      ].whereType<String>().join(' · '), style: const TextStyle(color: AppColors.textMuted)),
                      Text([a['email'], a['phone']].whereType<String>().join(' · ')),
                      if (a['business_idea'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Idea: “${a['business_idea']}”')),
                      if (a['assessment_notes'] != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Assessment notes: ${a['assessment_notes']}', style: const TextStyle(fontStyle: FontStyle.italic)),
                        ),
                      if (a['assistance_details'] != null) Text('Assistance: ${a['assistance_details']}'),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(spacing: 8, runSpacing: 4, children: [
                        TextButton.icon(
                          onPressed: () => context.push('/app/residents/${a['resident_id']}'),
                          icon: const Icon(Icons.badge_outlined),
                          label: const Text('Resident record'),
                        ),
                        TextButton.icon(
                          onPressed: () => showApplicationDocumentsDialog(
                              context, ref, a['id'] as String, '${a['first_name']} ${a['last_name']}'),
                          icon: const Icon(Icons.folder_open_outlined),
                          label: Text('Documents (${a['document_count'] ?? 0})'),
                        ),
                        for (final to in livelihoodNextSteps[a['status']] ?? const <String>[])
                          if (to == 'rejected')
                            TextButton(onPressed: () => _move(context, ref, a, to), child: const Text('Not approved'))
                          else
                            FilledButton.tonal(
                              onPressed: to == 'approved' && full ? null : () => _move(context, ref, a, to),
                              child: Text(to == 'approved' && full ? 'Slots full' : 'Move to: ${labelOf(livelihoodStatusLabels, to)}'),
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
