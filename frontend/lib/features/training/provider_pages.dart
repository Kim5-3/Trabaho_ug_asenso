import 'package:file_picker/file_picker.dart';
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
import '../business/business_shared.dart' show StatusChip, DocumentsCard;
import '../business/org_staff_card.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;
import 'training_shared.dart';

final myProvidersProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  ref.watch(authControllerProvider.select((s) => s.user?.id));
  final body = await ref.read(apiClientProvider).get('/training-providers/mine') as Json;
  final list = (body['data'] as List).cast<Json>();
  // The list is a summary; load full records (with documents).
  return Future.wait(list.map((p) async => await ref.read(apiClientProvider).get('/training-providers/${p['id']}') as Json));
});

/// Training provider: register and manage the institution and its verification.
class MyInstitutionPage extends ConsumerWidget {
  const MyInstitutionPage({super.key});

  Future<void> _register(BuildContext context, WidgetRef ref) async {
    final ok = await showProviderForm(context, ref, onSave: (body) => ref.read(apiClientProvider).post('/training-providers', body));
    if (ok == true) ref.invalidate(myProvidersProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myProvidersProvider);
    return AppShell(
      title: 'My institution',
      child: async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => MessageBanner.error('Could not load your institution: $e'),
        data: (list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('My institution', style: Theme.of(context).textTheme.headlineSmall)),
            if (list.isNotEmpty && list.length < 3)
              OutlinedButton.icon(onPressed: () => _register(context, ref), icon: const Icon(Icons.add), label: const Text('Register another')),
          ]),
          const SizedBox(height: AppSpacing.lg),
          if (list.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Register your training institution', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: AppSpacing.sm),
                  const Text('1. Enter your institution details.\n'
                      '2. Upload supporting documents such as TESDA registration or a business permit.\n'
                      '3. PESO verifies your institution. You can then publish training programmes for residents.'),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(onPressed: () => _register(context, ref), icon: const Icon(Icons.school_outlined), label: const Text('Register institution')),
                ]),
              ),
            ),
          for (final p in list) ...[_ProviderBlock(provider: p), const SizedBox(height: AppSpacing.xl)],
        ]),
      ),
    );
  }
}

class _ProviderBlock extends ConsumerWidget {
  const _ProviderBlock({required this.provider});
  final Json provider;

  Future<void> _upload(BuildContext context, WidgetRef ref) async {
    String? docType;
    PlatformFile? picked;
    await FormDialog.show(
      context,
      title: 'Upload a verification document',
      submitLabel: 'Upload',
      onSubmit: () async {
        if (picked == null) throw ApiException(400, 'NO_FILE', 'Choose a file to upload');
        await ref.read(apiClientProvider).upload('/training-providers/${provider['id']}/documents',
            bytes: await picked!.readAsBytes(), filename: picked!.name, fields: {'documentType': docType!});
        ref.invalidate(myProvidersProvider);
      },
      builder: (context, setState) => [
        SelectField<String>(label: 'Document type', value: docType, options: providerDocumentLabels, required: true,
            onChanged: (v) => setState(() => docType = v)),
        formGap,
        OutlinedButton.icon(
          icon: const Icon(Icons.attach_file),
          label: Text(picked?.name ?? 'Choose file (PDF, JPG or PNG, max 5 MB)'),
          onPressed: () async {
            final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png']);
            if (f != null) setState(() => picked = f);
          },
        ),
      ],
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, Json doc) async {
    try {
      await ref.read(apiClientProvider).delete('/training-providers/${provider['id']}/documents/${doc['id']}');
      ref.invalidate(myProvidersProvider);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = provider['verification_status'] as String;
    final suspended = status == 'suspended';
    final notes = provider['verification_notes'] as String?;
    final owner = isOrgOwner(ref, provider);
    final banner = switch (status) {
      'pending' => const MessageBanner.info('Awaiting PESO verification. Make sure you have uploaded your supporting documents.'),
      'verified' => const MessageBanner.info('Verified. You can publish training programmes under Programmes.'),
      'rejected' => MessageBanner.error('Not verified: ${notes ?? 'see PESO notes'}. Update your details or documents to resubmit.'),
      _ => MessageBanner.error('Suspended: ${notes ?? ''} Please contact the PESO office.'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(provider['name'], style: Theme.of(context).textTheme.titleLarge)),
        StatusChip(status),
      ]),
      const SizedBox(height: AppSpacing.sm),
      banner,
      const SizedBox(height: AppSpacing.md),
      ProviderDetails(
        provider: provider,
        onEdit: suspended || !owner
            ? null
            : () async {
                final ok = await showProviderForm(context, ref, existing: provider,
                    onSave: (body) => ref.read(apiClientProvider).put('/training-providers/${provider['id']}', body));
                if (ok == true) ref.invalidate(myProvidersProvider);
              },
      ),
      const SizedBox(height: AppSpacing.md),
      DocumentsCard(
        documents: ((provider['documents'] as List?) ?? const []).cast<Json>(),
        typeLabels: providerDocumentLabels,
        onUpload: suspended || !owner ? null : () => _upload(context, ref),
        onRemove: suspended || !owner ? null : (d) => _remove(context, ref, d),
      ),
      const SizedBox(height: AppSpacing.md),
      OrgStaffCard(org: provider, apiBase: 'training-providers', noun: 'institution', onChanged: () => ref.invalidate(myProvidersProvider)),
    ]);
  }
}

// ---------------------------------------------------------------- PESO verification

typedef _Query = ({String? status, String q, int page});

final _queueProvider = FutureProvider.autoDispose.family<Json, _Query>((ref, f) async {
  return await ref.read(apiClientProvider).get('/training-providers', query: {'status': f.status, 'q': f.q, 'page': f.page, 'pageSize': 20}) as Json;
});

/// Switch between the business and training-provider verification queues.
class VerificationTabs extends StatelessWidget {
  const VerificationTabs({super.key, required this.current, required this.showBusinesses, required this.showProviders});
  final String current;
  final bool showBusinesses, showProviders;
  @override
  Widget build(BuildContext context) {
    if (!(showBusinesses && showProviders)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'businesses', icon: Icon(Icons.storefront_outlined), label: Text('Businesses')),
          ButtonSegment(value: 'providers', icon: Icon(Icons.school_outlined), label: Text('Training providers')),
        ],
        selected: {current},
        onSelectionChanged: (s) => context.go('/app/verification/${s.first}'),
      ),
    );
  }
}

/// PESO: queue of training providers to verify.
class ProviderVerificationListPage extends ConsumerStatefulWidget {
  const ProviderVerificationListPage({super.key});
  @override
  ConsumerState<ProviderVerificationListPage> createState() => _ListState();
}

class _ListState extends ConsumerState<ProviderVerificationListPage> {
  String? _status = 'pending';
  String _q = '';
  int _page = 1;

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).user;
    final async = ref.watch(_queueProvider((status: _status, q: _q, page: _page)));
    return AppShell(
      title: 'Provider verification',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        VerificationTabs(current: 'providers', showBusinesses: user?.can('business.verify') ?? false, showProviders: true),
        Text('Training provider verification', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        const Text('Only verified providers can publish training programmes, and declared accreditation is shown only after verification.',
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
            final pages = ((body['total'] as int) / 20).ceil();
            if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No training providers in this list.')));
            return Column(children: [
              Card(
                child: Column(children: [
                  for (final p in rows) ...[
                    ListTile(
                      title: Text(p['name']),
                      subtitle: Text([
                        labelOf(providerTypeLabels, p['provider_type']),
                        [p['barangay_name'], p['municipality']].where((s) => s != null).join(', '),
                        '${p['document_count']} document(s)',
                        'updated ${DateFormat('MMM d').format(DateTime.parse(p['updated_at']).toLocal())}',
                        if (p['data_origin'] != 'live') '${p['data_origin']} record',
                      ].join(' · ')),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [StatusChip(p['verification_status']), const Icon(Icons.chevron_right)]),
                      onTap: () async {
                        await context.push('/app/verification/providers/${p['id']}');
                        ref.invalidate(_queueProvider);
                      },
                    ),
                    if (p != rows.last) const Divider(height: 1),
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

final _providerProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/training-providers/$id') as Json,
);

/// PESO: review one training provider and record a decision.
class ProviderVerificationDetailPage extends ConsumerWidget {
  const ProviderVerificationDetailPage({super.key, required this.providerId});
  final String providerId;

  Future<void> _decide(BuildContext context, WidgetRef ref, Json p, String decision) async {
    final notes = TextEditingController(text: decision == 'verified' ? '' : (p['verification_notes'] ?? ''));
    bool locationVerified = p['location_verified'] == true;
    final hasPin = p['latitude'] != null;
    final ok = await FormDialog.show(
      context,
      title: switch (decision) { 'verified' => 'Verify training provider', 'rejected' => 'Reject verification', _ => 'Suspend training provider' },
      submitLabel: switch (decision) { 'verified' => 'Verify', 'rejected' => 'Reject', _ => 'Suspend' },
      onSubmit: () => ref.read(apiClientProvider).post('/training-providers/$providerId/decision', {
        'decision': decision,
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
        'locationVerified': decision == 'verified' && locationVerified,
      }),
      builder: (context, setState) => [
        if (decision == 'verified') ...[
          const Text('Confirm that the documents match the institution and support any accreditation it declares. '
              'The declared accreditation becomes visible to the public.'),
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
          decoration: InputDecoration(labelText: decision == 'verified' ? 'Notes (optional)' : 'Reason (shown to the provider)'),
          validator: (v) => decision != 'verified' && (v ?? '').trim().isEmpty ? 'Please give a reason' : null,
        ),
      ],
    );
    if (ok == true) {
      ref.invalidate(_providerProvider(providerId));
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Decision recorded: $decision')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_providerProvider(providerId));
    return AppShell(
      title: 'Verify training provider',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.canPop() ? context.pop() : context.go('/app/verification/providers'),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to queue'),
          ),
        ),
        async.when(
          loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'Training provider not found.' : e.toString()),
          data: (p) {
            final status = p['verification_status'] as String;
            final owner = p['owner'] as Json?;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(p['name'], style: Theme.of(context).textTheme.headlineSmall)),
                StatusChip(status),
              ]),
              if (p['verification_notes'] != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text('Last notes: ${p['verification_notes']}', style: const TextStyle(color: AppColors.textMuted)),
              ],
              const SizedBox(height: AppSpacing.md),
              Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: [
                if (status != 'verified')
                  FilledButton.icon(onPressed: () => _decide(context, ref, p, 'verified'), icon: const Icon(Icons.verified), label: const Text('Verify')),
                if (status == 'pending')
                  OutlinedButton.icon(onPressed: () => _decide(context, ref, p, 'rejected'), icon: const Icon(Icons.undo), label: const Text('Reject')),
                if (status != 'suspended')
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                    onPressed: () => _decide(context, ref, p, 'suspended'),
                    icon: const Icon(Icons.block),
                    label: const Text('Suspend'),
                  ),
              ]),
              const SizedBox(height: AppSpacing.md),
              ProviderDetails(provider: p),
              const SizedBox(height: AppSpacing.md),
              DocumentsCard(documents: ((p['documents'] as List?) ?? const []).cast<Json>(), typeLabels: providerDocumentLabels),
              if (owner != null) ...[
                const SizedBox(height: AppSpacing.md),
                SectionCard(
                  title: 'Account holder',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.person_outline),
                    title: Text(owner['display_name'] ?? '—'),
                    subtitle: Text(owner['email'] ?? ''),
                  ),
                ),
              ],
            ]);
          },
        ),
      ]),
    );
  }
}
