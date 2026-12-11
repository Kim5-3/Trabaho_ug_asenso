import 'dart:async';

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
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart';
import '../profile/certificate_widgets.dart';
import '../profile/profile_sections.dart';
import '../referrals/referral_shared.dart' show showNewReferralDialog, showRecordOutcomeDialog;
import 'assisted_registration.dart';
import 'managed_livelihood.dart';

/// Staff (PESO / barangay personnel) list of residents within their permitted scope.
class ResidentsListPage extends ConsumerStatefulWidget {
  const ResidentsListPage({super.key});
  @override
  ConsumerState<ResidentsListPage> createState() => _ResidentsListPageState();
}

class _ResidentsListPageState extends ConsumerState<ResidentsListPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  int? _barangayId;
  String? _status;
  int _page = 1;
  static const _pageSize = 20;
  Future<Json>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _load() {
    setState(() {
      _future = ref
          .read(apiClientProvider)
          .get('/residents', query: {'q': _search.text.trim(), 'barangayId': _barangayId, 'employmentStatus': _status, 'page': _page, 'pageSize': _pageSize})
          .then((v) => v as Json);
    });
  }

  void _resetAndLoad() {
    _page = 1;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final barangays = ref.watch(barangaysProvider).value ?? const <RefItem>[];
    final canAssist = ref.watch(authControllerProvider).user?.can('resident.assist_encode') == true;
    return AppShell(
      title: 'Residents',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Resident registry', style: Theme.of(context).textTheme.headlineSmall),
              if (canAssist)
                FilledButton.icon(
                  onPressed: () async {
                    final id = await showAssistedRegisterDialog(context, ref);
                    if (id != null && context.mounted) context.go('/app/residents/$id');
                  },
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  label: const Text('Register a resident'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Personal information is confidential (RA 10173). Every profile you open is recorded in the audit log.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.lg),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.md,
                children: [
                  SizedBox(
                    width: 280,
                    child: TextField(
                      controller: _search,
                      decoration: const InputDecoration(labelText: 'Search by name', prefixIcon: Icon(Icons.search)),
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 400), _resetAndLoad);
                      },
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    child: SelectField<int>(
                      emptyLabel: 'Any',
                      label: 'Barangay',
                      value: _barangayId,
                      options: {for (final b in barangays) b.id: b.name},
                      onChanged: (v) {
                        _barangayId = v;
                        _resetAndLoad();
                      },
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    child: SelectField<String>(
                      emptyLabel: 'Any',
                      label: 'Situation',
                      value: _status,
                      options: employmentStatusLabels,
                      onChanged: (v) {
                        _status = v;
                        _resetAndLoad();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          FutureBuilder<Json>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snap.hasError) return MessageBanner.error(snap.error.toString());
              final body = snap.data!;
              final rows = (body['data'] as List).cast<Json>();
              final total = body['total'] as int;
              final pages = (total / _pageSize).ceil();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '$total resident${total == 1 ? '' : 's'}'
                    '${body['scope'] == 'assigned_barangays' ? ' in your assigned barangays' : ''}',
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (rows.isEmpty)
                    const Card(
                      child: Padding(padding: EdgeInsets.all(24), child: Text('No residents match these filters.')),
                    )
                  else
                    Card(
                      child: Column(
                        children: [
                          for (final r in rows) ...[
                            ListTile(
                              leading: CircleAvatar(
                                backgroundColor: AppColors.teal.withValues(alpha: 0.12),
                                child: Text((r['first_name'] as String)[0], style: const TextStyle(color: AppColors.teal)),
                              ),
                              title: Text('${r['last_name']}, ${r['first_name']}'),
                              subtitle: Text(
                                [
                                  r['barangay_name'] ?? 'No barangay',
                                  labelOf(employmentStatusLabels, r['employment_status']),
                                  '${r['skill_count']} skill${r['skill_count'] == 1 ? '' : 's'}',
                                  if (r['staff_managed'] == true) 'Staff-managed',
                                  if (r['data_origin'] != 'live') '${r['data_origin']} record',
                                ].join(' · '),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => context.go('/app/residents/${r['id']}'),
                            ),
                            if (r != rows.last) const Divider(height: 1),
                          ],
                        ],
                      ),
                    ),
                  if (pages > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: 'Previous page',
                            onPressed: _page > 1
                                ? () {
                                    _page--;
                                    _load();
                                  }
                                : null,
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text('Page $_page of $pages'),
                          IconButton(
                            tooltip: 'Next page',
                            onPressed: _page < pages
                                ? () {
                                    _page++;
                                    _load();
                                  }
                                : null,
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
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

final _residentDetailProvider = FutureProvider.autoDispose.family<ResidentProfile, String>((ref, id) async {
  return ResidentProfile(await ref.read(apiClientProvider).get('/residents/$id') as Json);
});

/// Read-only staff view of one resident.
class ResidentDetailPage extends ConsumerWidget {
  const ResidentDetailPage({super.key, required this.residentId});
  final String residentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_residentDetailProvider(residentId));
    return AppShell(
      title: 'Resident',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/residents'), icon: const Icon(Icons.arrow_back), label: const Text('Back to list')),
          ),
          async.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => MessageBanner.error(
              e is ApiException && e.statusCode == 404 ? 'This resident does not exist or is outside your assigned barangays.' : 'Could not load resident: $e',
            ),
            data: (p) {
              const gap = SizedBox(height: AppSpacing.md);
              final user = ref.watch(authControllerProvider).user;
              final managed = p.profile['staff_managed'] == true;
              final canAssist = user?.can('resident.assist_encode') == true;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(p.fullName, style: Theme.of(context).textTheme.headlineSmall),
                      if (user?.can('referrals.create') == true)
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            final r = await showNewReferralDialog(context, ref, resident: (id: residentId, title: p.fullName, subtitle: ''));
                            if (r != null && context.mounted) context.go('/app/referrals/${r['id']}');
                          },
                          icon: const Icon(Icons.assignment_ind_outlined),
                          label: const Text('Refer'),
                        ),
                      if (user?.can('outcomes.manage') == true)
                        OutlinedButton.icon(
                          onPressed: () => showRecordOutcomeDialog(context, ref, resident: (id: residentId, title: p.fullName, subtitle: '')),
                          icon: const Icon(Icons.emoji_events_outlined),
                          label: const Text('Record outcome'),
                        ),
                      if (managed && canAssist) ...[
                        OutlinedButton.icon(
                          onPressed: () {
                            ref.invalidate(profileEditorProvider(residentId)); // always edit the latest version
                            context.go('/app/residents/$residentId/edit');
                          },
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Edit profile'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            if (await showOnlineAccessDialog(context, ref, residentId, p.fullName)) {
                              ref.invalidate(_residentDetailProvider(residentId));
                            }
                          },
                          icon: const Icon(Icons.key_outlined),
                          label: const Text('Give online access'),
                        ),
                      ],
                    ],
                  ),
                  if (managed) ...[
                    gap,
                    MessageBanner.info(
                      [
                        'Staff-managed profile: registered${p.profile['assisted_by_name'] != null ? ' by ${p.profile['assisted_by_name']}' : ''} '
                            "on the resident's behalf. The resident cannot sign in yet.",
                        if (p.profile['privacy_consent_method'] != null)
                          'Consent: ${consentMethodLabels[p.profile['privacy_consent_method']] ?? p.profile['privacy_consent_method']}.',
                        'Referral slips can be printed for them from the referral.',
                      ].join(' '),
                    ),
                  ],
                  if (managed && canAssist) ...[gap, ManagedLivelihoodSection(residentId: residentId, residentName: p.fullName)],
                  gap,
                  CompletenessCard(profile: p, compact: true),
                  gap,
                  BasicsSection(profile: p),
                  gap,
                  SkillsSection(profile: p),
                  gap,
                  CategoriesSection(profile: p),
                  gap,
                  EntryListSection(
                    title: 'Work experience',
                    entries: p.experience,
                    emptyText: 'None recorded.',
                    titleOf: (e) => e['job_title'],
                    subtitleOf: experienceSubtitle,
                  ),
                  gap,
                  EntryListSection(
                    title: 'Education',
                    entries: p.education,
                    emptyText: 'None recorded.',
                    titleOf: (e) => e['school_name'],
                    subtitleOf: educationSubtitle,
                  ),
                  gap,
                  EntryListSection(
                    title: 'Certifications',
                    entries: p.certifications,
                    emptyText: 'None recorded.',
                    titleOf: (e) => e['name'],
                    subtitleOf: certificationSubtitle,
                    trailingOf: (e) => CertificateDetails(
                      cert: e,
                      onDecide: user?.can('certificates.verify') == true
                          ? () async {
                              if (await showCertificateDecisionDialog(context, ref, residentId, e)) {
                                ref.invalidate(_residentDetailProvider(residentId));
                              }
                            }
                          : null,
                    ),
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
