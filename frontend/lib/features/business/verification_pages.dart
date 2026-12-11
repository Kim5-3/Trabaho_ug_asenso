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
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;
import '../training/provider_pages.dart' show VerificationTabs;
import 'business_shared.dart';

typedef _Query = ({String? status, String q, int page});

final _queueProvider = FutureProvider.autoDispose.family<Json, _Query>((ref, f) async {
  return await ref.read(apiClientProvider).get('/businesses', query: {'status': f.status, 'q': f.q, 'page': f.page, 'pageSize': 20}) as Json;
});

/// PESO: queue of businesses to verify.
class BusinessVerificationListPage extends ConsumerStatefulWidget {
  const BusinessVerificationListPage({super.key});
  @override
  ConsumerState<BusinessVerificationListPage> createState() => _ListState();
}

class _ListState extends ConsumerState<BusinessVerificationListPage> {
  String? _status = 'pending';
  String _q = '';
  int _page = 1;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_queueProvider((status: _status, q: _q, page: _page)));
    final user = ref.watch(authControllerProvider).user;
    return AppShell(
      title: 'Business verification',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        VerificationTabs(current: 'businesses', showBusinesses: true, showProviders: user?.can('provider.verify') ?? false),
        Text('Business verification', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        const Text('Only verified businesses can publish vacancies. Check the documents before deciding.',
            style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.lg),
        Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SegmentedButton<String?>(
            segments: const [
              ButtonSegment(value: 'pending', label: Text('Pending')),
              ButtonSegment(value: 'verified', label: Text('Verified')),
              ButtonSegment(value: 'rejected', label: Text('Rejected')),
              ButtonSegment(value: 'suspended', label: Text('Suspended')),
              ButtonSegment(value: null, label: Text('All')),
            ],
            selected: {_status},
            onSelectionChanged: (s) => setState(() {
              _status = s.first;
              _page = 1;
            }),
          ),
          SizedBox(
            width: 260,
            child: TextField(
              decoration: const InputDecoration(labelText: 'Search name', prefixIcon: Icon(Icons.search), isDense: true),
              onSubmitted: (v) => setState(() {
                _q = v.trim();
                _page = 1;
              }),
            ),
          ),
        ]),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['data'] as List).cast<Json>();
            final total = body['total'] as int;
            final pages = (total / 20).ceil();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No businesses in this list.')));
            return Column(children: [
              Card(
                child: Column(children: [
                  for (final b in rows) ...[
                    ListTile(
                      title: Text(b['name']),
                      subtitle: Text([
                        labelOf(businessTypeLabels, b['business_type']),
                        [b['barangay_name'], b['municipality']].where((s) => s != null).join(', '),
                        '${b['document_count']} document(s)',
                        'updated ${DateFormat('MMM d').format(DateTime.parse(b['updated_at']).toLocal())}',
                        if (b['data_origin'] != 'live') '${b['data_origin']} record',
                      ].join(' · ')),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [StatusChip(b['verification_status']), const Icon(Icons.chevron_right)]),
                      onTap: () async {
                        await context.push('/app/verification/businesses/${b['id']}');
                        ref.invalidate(_queueProvider);
                      },
                    ),
                    if (b != rows.last) const Divider(height: 1),
                  ],
                ]),
              ),
              if (pages > 1)
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(tooltip: 'Previous page', onPressed: _page > 1 ? () => setState(() => _page--) : null, icon: const Icon(Icons.chevron_left)),
                  Text('Page $_page of $pages'),
                  IconButton(tooltip: 'Next page', onPressed: _page < pages ? () => setState(() => _page++) : null, icon: const Icon(Icons.chevron_right)),
                ]),
            ]);
          },
        ),
      ]),
    );
  }
}

final _businessProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/businesses/$id') as Json,
);

/// PESO: review one business and record a decision.
class BusinessVerificationDetailPage extends ConsumerWidget {
  const BusinessVerificationDetailPage({super.key, required this.businessId});
  final String businessId;

  Future<void> _decide(BuildContext context, WidgetRef ref, Json b, String decision) async {
    final notes = TextEditingController(text: decision == 'verified' ? '' : (b['verification_notes'] ?? ''));
    bool locationVerified = b['location_verified'] == true;
    final hasPin = b['latitude'] != null;
    final ok = await FormDialog.show(
      context,
      title: switch (decision) { 'verified' => 'Verify business', 'rejected' => 'Reject verification', _ => 'Suspend business' },
      submitLabel: switch (decision) { 'verified' => 'Verify', 'rejected' => 'Reject', _ => 'Suspend' },
      onSubmit: () async {
        await ref.read(apiClientProvider).post('/businesses/$businessId/decision', {
          'decision': decision,
          'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
          'locationVerified': decision == 'verified' && locationVerified,
        });
      },
      builder: (context, setState) => [
        if (decision == 'verified') ...[
          const Text('Confirm that the documents match the business details and are valid.'),
          if (hasPin)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('The map location is also verified'),
              subtitle: const Text('Only verified pins are shown on public maps.'),
              value: locationVerified,
              onChanged: (v) => setState(() => locationVerified = v ?? false),
            ),
        ],
        formGap,
        TextFormField(
          controller: notes,
          maxLines: 3,
          decoration: InputDecoration(labelText: decision == 'verified' ? 'Notes (optional)' : 'Reason (shown to the employer)'),
          validator: (v) => decision != 'verified' && (v ?? '').trim().isEmpty ? 'Please give a reason' : null,
        ),
      ],
    );
    if (ok == true) {
      ref.invalidate(_businessProvider(businessId));
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Decision recorded: $decision')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_businessProvider(businessId));
    return AppShell(
      title: 'Verify business',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.canPop() ? context.pop() : context.go('/app/verification/businesses'),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to queue'),
          ),
        ),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'Business not found.' : e.toString()),
          data: (b) {
            final status = b['verification_status'] as String;
            final members = ((b['members'] as List?) ?? const []).cast<Json>();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(b['name'], style: Theme.of(context).textTheme.headlineSmall)),
                StatusChip(status),
              ]),
              if (b['verification_notes'] != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text('Last notes: ${b['verification_notes']}', style: const TextStyle(color: AppColors.textMuted)),
              ],
              const SizedBox(height: AppSpacing.md),
              Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: [
                if (status != 'verified')
                  FilledButton.icon(onPressed: () => _decide(context, ref, b, 'verified'), icon: const Icon(Icons.verified), label: const Text('Verify')),
                if (status == 'pending')
                  OutlinedButton.icon(onPressed: () => _decide(context, ref, b, 'rejected'), icon: const Icon(Icons.undo), label: const Text('Reject')),
                if (status != 'suspended')
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                    onPressed: () => _decide(context, ref, b, 'suspended'),
                    icon: const Icon(Icons.block),
                    label: const Text('Suspend'),
                  ),
              ]),
              const SizedBox(height: AppSpacing.md),
              BusinessDetails(business: b),
              const SizedBox(height: AppSpacing.md),
              DocumentsCard(documents: ((b['documents'] as List?) ?? const []).cast<Json>()),
              const SizedBox(height: AppSpacing.md),
              SectionCard(
                title: 'Account holders',
                child: Column(children: [
                  for (final m in members)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_outline),
                      title: Text(m['display_name']),
                      subtitle: Text([m['email'], m['position'], if (m['is_owner'] == true) 'owner'].where((s) => s != null).join(' · ')),
                    ),
                ]),
              ),
            ]);
          },
        ),
      ]),
    );
  }
}
