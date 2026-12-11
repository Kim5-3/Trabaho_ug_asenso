import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;
import 'business_shared.dart';
import 'org_staff_card.dart';

final myBusinessesProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  ref.watch(authControllerProvider.select((s) => s.user?.id));
  final body = await ref.read(apiClientProvider).get('/businesses/mine') as Json;
  final list = (body['data'] as List).cast<Json>();
  // The list endpoint is a summary; load full records (documents, members) for each.
  return Future.wait(list.map((b) async => await ref.read(apiClientProvider).get('/businesses/${b['id']}') as Json));
});

/// Employer: register and manage their business and its verification.
class MyBusinessPage extends ConsumerWidget {
  const MyBusinessPage({super.key});

  Future<void> _register(BuildContext context, WidgetRef ref) => showBusinessForm(context, ref, onSave: (body) async {
        await ref.read(apiClientProvider).post('/businesses', body);
        ref.invalidate(myBusinessesProvider);
      });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myBusinessesProvider);
    return AppShell(
      title: 'My business',
      child: async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => MessageBanner.error('Could not load your business: $e'),
        data: (list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('My business', style: Theme.of(context).textTheme.headlineSmall)),
            if (list.isNotEmpty)
              OutlinedButton.icon(onPressed: () => _register(context, ref), icon: const Icon(Icons.add), label: const Text('Register another')),
          ]),
          const SizedBox(height: AppSpacing.lg),
          if (list.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Register your business', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: AppSpacing.sm),
                  const Text('1. Enter your business details.\n'
                      '2. Upload supporting documents such as your DTI registration or business permit.\n'
                      '3. PESO reviews and verifies your business. You can then publish job vacancies.'),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(onPressed: () => _register(context, ref), icon: const Icon(Icons.storefront), label: const Text('Register business')),
                ]),
              ),
            ),
          for (final b in list) ...[_BusinessBlock(business: b), const SizedBox(height: AppSpacing.xl)],
        ]),
      ),
    );
  }
}

class _BusinessBlock extends ConsumerWidget {
  const _BusinessBlock({required this.business});
  final Json business;

  Future<void> _upload(BuildContext context, WidgetRef ref) async {
    String? docType;
    PlatformFile? picked;
    await FormDialog.show(
      context,
      title: 'Upload a verification document',
      submitLabel: 'Upload',
      onSubmit: () async {
        if (picked == null) throw ApiException(400, 'NO_FILE', 'Choose a file to upload');
        await ref.read(apiClientProvider).upload('/businesses/${business['id']}/documents',
            bytes: await picked!.readAsBytes(), filename: picked!.name, fields: {'documentType': docType!});
        ref.invalidate(myBusinessesProvider);
      },
      builder: (context, setState) => [
        SelectField<String>(label: 'Document type', value: docType, options: documentTypeLabels, required: true,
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
      await ref.read(apiClientProvider).delete('/businesses/${business['id']}/documents/${doc['id']}');
      ref.invalidate(myBusinessesProvider);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = business['verification_status'] as String;
    final suspended = status == 'suspended';
    final notes = business['verification_notes'] as String?;
    final owner = isOrgOwner(ref, business);
    final banner = switch (status) {
      'pending' => const MessageBanner.info('Awaiting PESO verification. Make sure you have uploaded your supporting documents.'),
      'verified' => const MessageBanner.info('Verified. You can publish job vacancies for this business.'),
      'rejected' => MessageBanner.error('Not verified: ${notes ?? 'see PESO notes'}. Update your details or documents to resubmit.'),
      _ => MessageBanner.error('Suspended: ${notes ?? ''} Please contact the PESO office.'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(business['trade_name'] ?? business['name'], style: Theme.of(context).textTheme.titleLarge)),
        StatusChip(status),
      ]),
      const SizedBox(height: AppSpacing.sm),
      banner,
      const SizedBox(height: AppSpacing.md),
      BusinessDetails(
        business: business,
        onEdit: suspended || !owner
            ? null
            : () => showBusinessForm(context, ref, existing: business, onSave: (body) async {
                  await ref.read(apiClientProvider).put('/businesses/${business['id']}', body);
                  ref.invalidate(myBusinessesProvider);
                }),
      ),
      const SizedBox(height: AppSpacing.md),
      DocumentsCard(
        documents: ((business['documents'] as List?) ?? const []).cast<Json>(),
        onUpload: suspended || !owner ? null : () => _upload(context, ref),
        onRemove: suspended || !owner ? null : (d) => _remove(context, ref, d),
      ),
      const SizedBox(height: AppSpacing.md),
      OrgStaffCard(org: business, apiBase: 'businesses', noun: 'business', onChanged: () => ref.invalidate(myBusinessesProvider)),
    ]);
  }
}
