import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/file_saver.dart' show printPage;
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart' show PublicScaffold;
import '../profile/profile_controller.dart' show Json;
import 'referral_shared.dart';

const _loading = Padding(
  padding: EdgeInsets.all(40),
  child: Center(child: CircularProgressIndicator()),
);

Widget _empty(String text) => Card(
  child: Padding(padding: const EdgeInsets.all(24), child: Text(text)),
);

class _KV extends StatelessWidget {
  const _KV(this.k, this.v);
  final String k;
  final String? v;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 160,
          child: Text(k, style: const TextStyle(color: AppColors.textMuted)),
        ),
        Expanded(child: Text(v == null || v!.isEmpty ? '—' : v!)),
      ],
    ),
  );
}

// ======================================================================= staff

typedef ReferralQuery = ({String tab, String? type, String q, bool mine});

final _staffReferralsProvider = FutureProvider.autoDispose.family<Json, ReferralQuery>((ref, f) async {
  return await ref
          .read(apiClientProvider)
          .get(
            '/referrals',
            query: {
              'active': f.tab == 'active' ? 'true' : 'false',
              'referralType': f.type,
              'q': f.q.isEmpty ? null : f.q,
              'mine': f.mine ? 'true' : null,
              'pageSize': 50,
            },
          )
      as Json;
});

final _staffReferralProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/referrals/$id') as Json,
);

class ReferralsPage extends ConsumerStatefulWidget {
  const ReferralsPage({super.key});
  @override
  ConsumerState<ReferralsPage> createState() => _ReferralsPageState();
}

class _ReferralsPageState extends ConsumerState<ReferralsPage> {
  final _search = TextEditingController();
  ReferralQuery _q = (tab: 'active', type: null, q: '', mine: false);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_staffReferralsProvider(_q));
    final counts = (async.value?['counts'] as Json?) ?? const {};
    int sum(List<String> keys) => keys.fold(0, (a, k) => a + ((counts[k] as int?) ?? 0));
    return AppShell(
      title: 'Referrals',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Referrals', style: Theme.of(context).textTheme.headlineSmall)),
              if (ref.watch(authControllerProvider).user?.can('referrals.create') == true)
                FilledButton.icon(
                  onPressed: () async {
                    final r = await showNewReferralDialog(context, ref);
                    if (r != null && context.mounted) context.go('/app/referrals/${r['id']}');
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('New referral'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Refer residents to open jobs, training, livelihood programmes or offices. When the resident applies, the referral '
            'follows the application and closes by itself when it ends.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'active', label: Text('Active (${sum(referralActive)})')),
                  ButtonSegment(value: 'closed', label: Text('Closed (${sum(['closed_success', 'closed_unsuccessful', 'cancelled'])})')),
                ],
                selected: {_q.tab},
                onSelectionChanged: (s) => setState(() => _q = (tab: s.first, type: _q.type, q: _q.q, mine: _q.mine)),
              ),
              SizedBox(
                width: 220,
                child: SelectField<String>(
                  emptyLabel: 'Any',
                  label: 'Type',
                  value: _q.type,
                  options: referralTypeLabels,
                  onChanged: (v) => setState(() => _q = (tab: _q.tab, type: v, q: _q.q, mine: _q.mine)),
                ),
              ),
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (s) => setState(() => _q = (tab: _q.tab, type: _q.type, q: s.trim(), mine: _q.mine)),
                  decoration: const InputDecoration(labelText: 'Resident name or slip code', prefixIcon: Icon(Icons.search)),
                ),
              ),
              FilterChip(
                label: const Text('Made by me'),
                selected: _q.mine,
                onSelected: (v) => setState(() => _q = (tab: _q.tab, type: _q.type, q: _q.q, mine: v)),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          async.when(
            loading: () => _loading,
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (body) {
              final rows = (body['data'] as List).cast<Json>();
              if (rows.isEmpty) return _empty(_q.tab == 'active' ? 'No active referrals.' : 'No closed referrals.');
              return Card(
                child: Column(
                  children: [
                    for (final r in rows) ...[
                      ListTile(
                        onTap: () => context.go('/app/referrals/${r['id']}'),
                        title: Text('${r['first_name']} ${r['last_name']} → ${targetText(r)}'),
                        subtitle: Text(
                          [
                            labelOf(referralTypeLabels, r['referral_type']),
                            r['barangay_name'],
                            'slip ${formatReference(r['reference_no'])}',
                            shortDate(r['created_at']),
                            'by ${r['referred_by_name']}',
                          ].whereType<String>().join(' · '),
                        ),
                        trailing: referralChip(r['status']),
                      ),
                      if (r != rows.last) const Divider(height: 1),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class ReferralDetailPage extends ConsumerWidget {
  const ReferralDetailPage({super.key, required this.referralId});
  final String referralId;

  Future<void> _move(BuildContext context, WidgetRef ref, Json r, String to) async {
    final note = TextEditingController();
    final closing = !['acknowledged', 'in_progress'].contains(to);
    final ok = await FormDialog.show(
      context,
      title: 'Mark as "${referralStatusLabels[to]}"',
      submitLabel: 'Update',
      onSubmit: () =>
          ref.read(apiClientProvider).post('/referrals/${r['id']}/status', {'status': to, 'note': note.text.trim().isEmpty ? null : note.text.trim()}),
      builder: (context, setState) => [
        if (closing) const Text('The resident is notified and can read this note.'),
        formGap,
        TextFormField(
          controller: note,
          maxLines: 3,
          decoration: InputDecoration(labelText: closing ? 'Result (required)' : 'Note (optional)'),
          validator: (s) => closing && (s ?? '').trim().isEmpty ? 'Describe the result' : null,
        ),
      ],
    );
    if (ok == true) ref.invalidate(_staffReferralProvider(referralId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_staffReferralProvider(referralId));
    final user = ref.watch(authControllerProvider).user;
    return AppShell(
      title: 'Referral',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/referrals'), icon: const Icon(Icons.arrow_back), label: const Text('All referrals')),
          ),
          async.when(
            loading: () => _loading,
            error: (e, _) => MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'Referral not found or outside your scope.' : e.toString()),
            data: (r) {
              final canChange = user != null && (user.can('referrals.manage') || r['referred_by'] == user.id);
              final link = targetLink(r);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Slip ${formatReference(r['reference_no'])}', style: Theme.of(context).textTheme.headlineSmall),
                      referralChip(r['status']),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Resident', style: Theme.of(context).textTheme.titleMedium),
                          _KV('Name', [r['first_name'], r['middle_name'], r['last_name'], r['suffix']].whereType<String>().join(' ')),
                          _KV('Barangay', r['barangay_name']),
                          _KV('Contact', [r['resident_phone'], r['resident_email']].whereType<String>().join(' · ')),
                          TextButton.icon(
                            onPressed: () => context.push('/app/residents/${r['resident_id']}'),
                            icon: const Icon(Icons.badge_outlined),
                            label: const Text('Resident record'),
                          ),
                          const Divider(),
                          Text('Referred to', style: Theme.of(context).textTheme.titleMedium),
                          _KV('Type', labelOf(referralTypeLabels, r['referral_type'])),
                          _KV('Opportunity / office', targetText(r)),
                          _KV('Address', r['target_address']),
                          if (r['application_status'] != null) _KV('Application', '${r['application_status']}'.replaceAll('_', ' ')),
                          if (link != null)
                            TextButton.icon(onPressed: () => context.push(link), icon: const Icon(Icons.open_in_new), label: const Text('Open listing')),
                          const Divider(),
                          _KV('Reason', r['reason']),
                          _KV('Slip note', r['slip_note']),
                          _KV('Referred by', '${r['referred_by_name']} on ${shortDate(r['created_at'])}'),
                          if (r['acknowledged_at'] != null) _KV('Acknowledged', shortDate(r['acknowledged_at'])),
                          if (r['closed_at'] != null) _KV('Closed', shortDate(r['closed_at'])),
                          if (r['outcome_notes'] != null) _KV('Result', r['outcome_notes']),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => context.push('/app/referrals/${r['id']}/slip'),
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('Referral slip'),
                      ),
                      if (canChange)
                        for (final to in referralNextSteps[r['status']] ?? const <String>[])
                          if (to == 'closed_success')
                            FilledButton.tonal(onPressed: () => _move(context, ref, r, to), child: const Text('Close as successful'))
                          else if (to == 'closed_unsuccessful')
                            FilledButton.tonal(onPressed: () => _move(context, ref, r, to), child: const Text('Close as not successful'))
                          else if (to == 'cancelled')
                            TextButton(onPressed: () => _move(context, ref, r, to), child: const Text('Cancel referral'))
                          else
                            TextButton(onPressed: () => _move(context, ref, r, to), child: Text('Mark ${referralStatusLabels[to]!.toLowerCase()}')),
                      if (user?.can('outcomes.manage') == true && referralActive.contains(r['status']))
                        OutlinedButton.icon(
                          onPressed: () async {
                            final ok = await showRecordOutcomeDialog(
                              context,
                              ref,
                              referralId: r['id'] as String,
                              resident: (
                                id: r['resident_id'] as String,
                                title: '${r['first_name']} ${r['last_name']}',
                                subtitle: (r['barangay_name'] ?? '') as String,
                              ),
                            );
                            if (ok == true) ref.invalidate(_staffReferralProvider(referralId));
                          },
                          icon: const Icon(Icons.emoji_events_outlined),
                          label: const Text('Record outcome'),
                        ),
                    ],
                  ),
                  if (!canChange && referralActive.contains(r['status']))
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.sm),
                      child: Text('Only PESO or the staff member who made this referral can change it.', style: TextStyle(color: AppColors.textMuted)),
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

// ======================================================================= slip

final _slipProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async => await ref.read(apiClientProvider).get('/referrals/$id/slip') as Json);

/// Printable referral slip. Name and barangay only; no address, birth date or contact details.
class ReferralSlipPage extends ConsumerWidget {
  const ReferralSlipPage({super.key, required this.referralId});
  final String referralId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_slipProvider(referralId));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Referral slip'),
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.canPop() ? context.pop() : context.go('/app')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.md),
            child: FilledButton.icon(onPressed: printPage, icon: const Icon(Icons.print_outlined), label: const Text('Print')),
          ),
        ],
      ),
      body: async.when(
        loading: () => _loading,
        error: (e, _) => Padding(padding: const EdgeInsets.all(24), child: MessageBanner.error(e.toString())),
        data: (s) => SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Constrained(maxWidth: 720, child: _Slip(slip: s)),
        ),
      ),
    );
  }
}

class _Slip extends StatelessWidget {
  const _Slip({required this.slip});
  final Json slip;

  @override
  Widget build(BuildContext context) {
    final s = slip;
    final valid = s['valid'] == true;
    final from = s['referred_by_role'] == 'barangay_staff' ? 'Barangay office' : 'Public Employment Service Office (PESO)';
    final base = Uri.base;
    final verifyUrl = base.scheme.startsWith('http') ? '${base.origin}/#/verify-referral' : 'the Trabaho ug Asenso website (Check a referral slip)';
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.navy, width: 1.5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('REFERRAL SLIP', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20, letterSpacing: 1)),
                    Text('Trabaho ug Asenso · $from', style: const TextStyle(color: AppColors.textMuted)),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('Reference', style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  SelectableText(
                    formatReference(s['reference_no']),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20, fontFamily: 'monospace'),
                  ),
                ],
              ),
            ],
          ),
          if (!valid)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: MessageBanner.error('This referral is no longer active (${s['status_label']}). Do not use this slip.'),
            ),
          const Divider(height: 32),
          _KV('Issued', DateFormat('MMMM d, yyyy').format(DateTime.parse(s['issued_at']).toLocal())),
          _KV('Resident', s['resident_name']),
          _KV('Barangay', s['barangay_name']),
          const SizedBox(height: AppSpacing.sm),
          _KV('Referred to', s['type_label']),
          _KV(s['referral_type'] == 'service' ? 'Office' : 'Opportunity', s['target_title']),
          if (s['target_org'] != null) _KV('Employer / provider', s['target_org']),
          if (s['target_address'] != null) _KV('Address', s['target_address']),
          if (s['office_hours'] != null) _KV('Office hours', s['office_hours']),
          if (s['office_contact'] != null) _KV('Contact', s['office_contact']),
          if (s['target_deadline'] != null) _KV('Apply by', DateFormat('MMMM d, yyyy').format(DateTime.parse(s['target_deadline']))),
          if (s['slip_note'] != null) ...[const SizedBox(height: AppSpacing.sm), _KV('Note', s['slip_note'])],
          const SizedBox(height: AppSpacing.sm),
          _KV('Referred by', s['referred_by_name']),
          const Divider(height: 32),
          Text(
            'To the receiving employer or office: please accommodate the bearer. The bearer should present a valid ID. '
            'You can check that this slip is genuine by signing in (or registering as an employer) at $verifyUrl and entering the reference above. '
            'The applicant is still assessed on their own merits; a referral is not a guarantee of hiring or approval.',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.lg),
          const Row(
            children: [
              Expanded(child: _SignLine('Signature over printed name of referring staff')),
              SizedBox(width: AppSpacing.lg),
              Expanded(child: _SignLine('Received by (employer / office) and date')),
            ],
          ),
        ],
      ),
    );
  }
}

class _SignLine extends StatelessWidget {
  const _SignLine(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 32),
      Container(height: 1, color: AppColors.navy),
      const SizedBox(height: 4),
      Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
    ],
  );
}

// ======================================================================= public check

class VerifyReferralPage extends ConsumerStatefulWidget {
  const VerifyReferralPage({super.key, this.initialCode});
  final String? initialCode;
  @override
  ConsumerState<VerifyReferralPage> createState() => _VerifyReferralPageState();
}

class _VerifyReferralPageState extends ConsumerState<VerifyReferralPage> {
  late final _code = TextEditingController(text: widget.initialCode ?? '');
  Json? _result;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if ((widget.initialCode ?? '').isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final code = _code.text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (code.length != 10) {
      setState(() => _error = 'The reference has 10 letters and numbers, e.g. ABCDE-23456.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final r = await ref.read(apiClientProvider).get('/referrals/verify/$code') as Json;
      if (mounted) setState(() => _result = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.statusCode == 404 ? 'No referral slip has this reference. Check the code and try again.' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return PublicScaffold(
      child: Constrained(
        maxWidth: 640,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: 'Check a referral slip',
                subtitle: 'For employers and offices that received a referral slip. Enter the reference printed on it. Only the holder\'s initials are shown.',
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      onSubmitted: (_) => _check(),
                      decoration: const InputDecoration(labelText: 'Reference', hintText: 'ABCDE-23456'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  BusyButton(label: 'Check', busy: _busy, onPressed: _check),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_error != null) MessageBanner.error(_error!),
              if (r != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              r['valid'] == true ? Icons.verified_outlined : Icons.cancel_outlined,
                              color: r['valid'] == true ? AppColors.success : AppColors.danger,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                r['valid'] == true ? 'Genuine and active' : 'Genuine, but no longer active (${r['status_label']})',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _KV('Reference', formatReference(r['reference_no'])),
                        _KV('Issued', shortDate(r['issued_on'])),
                        _KV('Referred to', [r['type_label'], r['target_title'], r['target_org']].whereType<String>().join(' — ')),
                        _KV('Holder initials', r['holder_initials']),
                        const SizedBox(height: AppSpacing.sm),
                        const Text(
                          'Ask the bearer for a valid ID. For privacy, only initials are shown here.',
                          style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ======================================================================= resident

final _myReferralsProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/referrals/mine', query: {'pageSize': 50}) as Json,
);
final _myReferralProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/referrals/mine/$id') as Json,
);
final _myOutcomesProvider = FutureProvider.autoDispose<Json>((ref) async => await ref.read(apiClientProvider).get('/outcomes/mine') as Json);

class MyReferralsPage extends ConsumerWidget {
  const MyReferralsPage({super.key, this.tab = 'referrals'});
  final String tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppShell(
      title: 'Referrals & outcomes',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Referrals & outcomes', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'referrals', icon: Icon(Icons.assignment_ind_outlined), label: Text('My referrals')),
              ButtonSegment(value: 'outcomes', icon: Icon(Icons.emoji_events_outlined), label: Text('My outcomes')),
            ],
            selected: {tab},
            onSelectionChanged: (s) => context.go(s.first == 'outcomes' ? '/app/my-referrals?tab=outcomes' : '/app/my-referrals'),
          ),
          const SizedBox(height: AppSpacing.md),
          if (tab == 'outcomes') const _MyOutcomes() else const _MyReferralList(),
        ],
      ),
    );
  }
}

class _MyReferralList extends ConsumerWidget {
  const _MyReferralList();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(_myReferralsProvider)
      .when(
        loading: () => _loading,
        error: (e, _) => MessageBanner.error(e.toString()),
        data: (body) {
          final rows = (body['data'] as List).cast<Json>();
          if (rows.isEmpty) {
            return _empty(
              'No referrals yet. PESO or your barangay office can refer you to jobs, training or livelihood programmes '
              'that fit your profile.',
            );
          }
          return Card(
            child: Column(
              children: [
                for (final r in rows) ...[
                  ListTile(
                    onTap: () => context.go('/app/my-referrals/${r['id']}'),
                    leading: const Icon(Icons.assignment_ind_outlined),
                    title: Text(targetText(r)),
                    subtitle: Text('${labelOf(referralTypeLabels, r['referral_type'])} · ${shortDate(r['created_at'])}'),
                    trailing: referralChip(r['status']),
                  ),
                  if (r != rows.last) const Divider(height: 1),
                ],
              ],
            ),
          );
        },
      );
}

class _MyOutcomes extends ConsumerWidget {
  const _MyOutcomes();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_myOutcomesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Jobs, businesses and completed courses recorded for you. PESO uses confirmed outcomes in its reports.',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
            FilledButton.icon(
              onPressed: () async {
                final ok = await showReportOutcomeDialog(context, ref);
                if (ok == true) ref.invalidate(_myOutcomesProvider);
              },
              icon: const Icon(Icons.add),
              label: const Text('Report an outcome'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => _loading,
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            if (rows.isEmpty) return _empty('Nothing recorded yet.');
            return Card(
              child: Column(
                children: [
                  for (final o in rows) ...[
                    ListTile(
                      leading: const Icon(Icons.emoji_events_outlined),
                      title: Text([labelOf(outcomeTypeLabels, o['outcome_type']), o['position_title'], o['employer']].whereType<String>().join(' — ')),
                      subtitle: Text(
                        [
                          'recorded ${shortDate(o['created_at'])}',
                          if (o['self_reported'] == true) 'reported by you' else 'reported by ${o['reported_by_name']}',
                          if (o['review_note'] != null) 'PESO: ${o['review_note']}',
                        ].join(' · '),
                      ),
                      trailing: outcomeChip(o['review_status']),
                    ),
                    if (o != rows.last) const Divider(height: 1),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class MyReferralDetailPage extends ConsumerWidget {
  const MyReferralDetailPage({super.key, required this.referralId});
  final String referralId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_myReferralProvider(referralId));
    return AppShell(
      title: 'Referral',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => context.go('/app/my-referrals'), icon: const Icon(Icons.arrow_back), label: const Text('My referrals')),
          ),
          async.when(
            loading: () => _loading,
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (r) {
              final link = targetLink(r);
              final active = referralActive.contains(r['status']);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(targetText(r), style: Theme.of(context).textTheme.headlineSmall),
                      referralChip(r['status']),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (r['status'] == 'open')
                    const MessageBanner.info('Next steps: read the details, print or show the slip, and apply. Tap "I have seen this" so PESO knows.'),
                  if (r['status'] == 'acknowledged' && link != null)
                    const MessageBanner.info('Next step: apply on the listing page. Your application will be linked to this referral.'),
                  const SizedBox(height: AppSpacing.md),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _KV('Type', labelOf(referralTypeLabels, r['referral_type'])),
                          _KV('Address', r['target_address']),
                          if (r['office_hours'] != null) _KV('Office hours', r['office_hours']),
                          _KV('Why you were referred', r['reason']),
                          _KV('Note on the slip', r['slip_note']),
                          _KV('Referred by', '${r['referred_by_name']} on ${shortDate(r['created_at'])}'),
                          _KV('Slip reference', formatReference(r['reference_no'])),
                          if (r['application_status'] != null) _KV('Your application', '${r['application_status']}'.replaceAll('_', ' ')),
                          if (r['outcome_notes'] != null) _KV('Result', r['outcome_notes']),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (r['status'] == 'open')
                        FilledButton.icon(
                          onPressed: () async {
                            try {
                              await ref.read(apiClientProvider).post('/referrals/mine/${r['id']}/acknowledge');
                              ref.invalidate(_myReferralProvider(referralId));
                              ref.invalidate(_myReferralsProvider);
                            } on ApiException catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                            }
                          },
                          icon: const Icon(Icons.check),
                          label: const Text('I have seen this'),
                        ),
                      if (link != null && active && r['application_id'] == null)
                        FilledButton.tonalIcon(
                          onPressed: () => context.push(link),
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Go to listing and apply'),
                        ),
                      if (active)
                        OutlinedButton.icon(
                          onPressed: () => context.push('/app/referrals/${r['id']}/slip'),
                          icon: const Icon(Icons.print_outlined),
                          label: const Text('Show / print slip'),
                        ),
                    ],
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

// ======================================================================= outcomes (PESO)

typedef OutcomeQuery = ({String status, String? type, String q});

final _outcomesProvider = FutureProvider.autoDispose.family<Json, OutcomeQuery>((ref, f) async {
  return await ref
          .read(apiClientProvider)
          .get('/outcomes', query: {'reviewStatus': f.status, 'outcomeType': f.type, 'q': f.q.isEmpty ? null : f.q, 'pageSize': 50})
      as Json;
});

const _roleLabels = {
  'employer': 'employer',
  'training_provider': 'training provider',
  'peso_officer': 'PESO',
  'super_admin': 'administrator',
  'barangay_staff': 'barangay staff',
  'resident': 'the resident',
};

class OutcomesPage extends ConsumerStatefulWidget {
  const OutcomesPage({super.key, this.initialStatus = 'pending'});
  final String initialStatus;
  @override
  ConsumerState<OutcomesPage> createState() => _OutcomesPageState();
}

class _OutcomesPageState extends ConsumerState<OutcomesPage> {
  late OutcomeQuery _q = (status: outcomeReviewLabels.containsKey(widget.initialStatus) ? widget.initialStatus : 'pending', type: null, q: '');

  Future<void> _review(Json o, String decision) async {
    final note = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: decision == 'confirmed' ? 'Confirm outcome' : 'Do not confirm',
      submitLabel: decision == 'confirmed' ? 'Confirm' : 'Save',
      onSubmit: () =>
          ref.read(apiClientProvider).post('/outcomes/${o['id']}/review', {'decision': decision, 'note': note.text.trim().isEmpty ? null : note.text.trim()}),
      builder: (context, setState) => [
        Text(
          decision == 'confirmed'
              ? 'Confirm only after checking it (e.g. with the employer or the resident). Confirmed outcomes are counted in reports.'
              : 'Say why it could not be confirmed. If the resident reported it, they will see this note.',
        ),
        formGap,
        TextFormField(
          controller: note,
          maxLines: 2,
          decoration: InputDecoration(labelText: decision == 'confirmed' ? 'How it was checked (optional)' : 'Reason (required)'),
          validator: (s) => decision == 'rejected' && (s ?? '').trim().isEmpty ? 'Required' : null,
        ),
      ],
    );
    if (ok == true) ref.invalidate(_outcomesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_outcomesProvider(_q));
    final counts = (async.value?['counts'] as Json?) ?? const {};
    return AppShell(
      title: 'Outcomes',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Employment & livelihood outcomes', style: Theme.of(context).textTheme.headlineSmall)),
              FilledButton.icon(
                onPressed: () async {
                  final ok = await showRecordOutcomeDialog(context, ref);
                  if (ok == true) ref.invalidate(_outcomesProvider);
                },
                icon: const Icon(Icons.add),
                label: const Text('Record outcome'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Hires reported by employers, courses completed, and outcomes residents report themselves wait here until PESO checks them.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<String>(
                segments: [for (final e in outcomeReviewLabels.entries) ButtonSegment(value: e.key, label: Text('${e.value} (${counts[e.key] ?? 0})'))],
                selected: {_q.status},
                onSelectionChanged: (s) => setState(() => _q = (status: s.first, type: _q.type, q: _q.q)),
              ),
              SizedBox(
                width: 220,
                child: SelectField<String>(
                  emptyLabel: 'Any',
                  label: 'Type',
                  value: _q.type,
                  options: outcomeTypeLabels,
                  onChanged: (v) => setState(() => _q = (status: _q.status, type: v, q: _q.q)),
                ),
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  textInputAction: TextInputAction.search,
                  onSubmitted: (s) => setState(() => _q = (status: _q.status, type: _q.type, q: s.trim())),
                  decoration: const InputDecoration(labelText: 'Resident name', prefixIcon: Icon(Icons.search)),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          async.when(
            loading: () => _loading,
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (body) {
              final rows = (body['data'] as List).cast<Json>();
              if (rows.isEmpty) return _empty('Nothing here.');
              return Column(
                children: [
                  for (final o in rows)
                    Card(
                      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${o['first_name']} ${o['last_name']} — ${labelOf(outcomeTypeLabels, o['outcome_type'])}',
                                    style: Theme.of(context).textTheme.titleMedium,
                                  ),
                                ),
                                outcomeChip(o['review_status']),
                              ],
                            ),
                            Text([o['position_title'], o['employer']].whereType<String>().join(' at ')),
                            Text(
                              [
                                o['barangay_name'],
                                if (o['start_date'] != null) 'started ${DateFormat('MMM d, yyyy').format(DateTime.parse(o['start_date']))}',
                                'reported by ${o['self_reported'] == true ? 'the resident' : '${o['reported_by_name']} (${labelOf(_roleLabels, o['reported_by_role'])})'}',
                                shortDate(o['created_at']),
                                if (o['referral_reference'] != null) 'referral ${formatReference(o['referral_reference'])}',
                              ].whereType<String>().join(' · '),
                              style: const TextStyle(color: AppColors.textMuted),
                            ),
                            if (o['notes'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Notes: ${o['notes']}')),
                            if (o['review_note'] != null) Text('Review: ${o['review_note']}', style: const TextStyle(fontStyle: FontStyle.italic)),
                            const SizedBox(height: AppSpacing.sm),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                TextButton.icon(
                                  onPressed: () => context.push('/app/residents/${o['resident_id']}'),
                                  icon: const Icon(Icons.badge_outlined),
                                  label: const Text('Resident record'),
                                ),
                                if (o['review_status'] == 'pending') ...[
                                  FilledButton.tonal(onPressed: () => _review(o, 'confirmed'), child: const Text('Confirm')),
                                  TextButton(onPressed: () => _review(o, 'rejected'), child: const Text('Do not confirm')),
                                ],
                              ],
                            ),
                          ],
                        ),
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
