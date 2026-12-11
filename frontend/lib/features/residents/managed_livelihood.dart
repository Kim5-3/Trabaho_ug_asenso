import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../auth/auth_controller.dart' show apiClientProvider;
import '../jobs/job_widgets.dart' show LabelChip;
import '../livelihood/livelihood_shared.dart';
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

final managedLivelihoodProvider = FutureProvider.autoDispose.family<Json, String>((ref, residentId) async =>
    await ref.read(apiClientProvider).get('/residents/$residentId/livelihood-applications', query: {'pageSize': 100}) as Json);

/// Livelihood applications of a staff-managed resident, kept by staff: list, apply for them, open one to add documents.
class ManagedLivelihoodSection extends ConsumerWidget {
  const ManagedLivelihoodSection({super.key, required this.residentId, required this.residentName});
  final String residentId;
  final String residentName;

  Future<void> _apply(BuildContext context, WidgetRef ref) async {
    final api = ref.read(apiClientProvider);
    final programs = ((await api.get('/livelihood/programs', query: {'pageSize': 100, 'sort': 'deadline'}) as Json)['data'] as List)
        .cast<Json>();
    if (!context.mounted) return;
    String? programId;
    var confirmed = false;
    final idea = TextEditingController();
    Json? created;
    final ok = await FormDialog.show(
      context,
      title: 'Apply for $residentName',
      submitLabel: 'Submit application',
      builder: (context, setState) => [
        if (programs.isEmpty)
          const Text('No livelihood programme is open for applications right now.')
        else ...[
          SelectField<String>(
            label: 'Programme',
            value: programId,
            required: true,
            options: {for (final p in programs) p['id'] as String: '${p['title']} — ${p['provider_name']}'},
            onChanged: (v) => setState(() => programId = v),
          ),
          if (programId != null) ...[
            const SizedBox(height: 4),
            Builder(builder: (_) {
              final p = programs.firstWhere((x) => x['id'] == programId);
              final docs = ((p['required_documents'] as List?) ?? const []).cast<String>();
              return Text([
                if (p['eligibility'] != null) 'Who can apply: ${p['eligibility']}',
                if (docs.isNotEmpty) 'Documents to prepare: ${docs.join(', ')}',
              ].join('\n'), style: const TextStyle(color: AppColors.textMuted));
            }),
          ],
          formGap,
          TextFormField(
            controller: idea,
            maxLines: 3,
            maxLength: 3000,
            decoration: const InputDecoration(labelText: 'Business idea or plan (optional)', helperText: "In the resident's own words."),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: confirmed,
            onChanged: (v) => setState(() => confirmed = v ?? false),
            title: Text('$residentName asked me to apply for them, and I explained what the programme offers.'),
          ),
        ],
      ],
      onSubmit: () async {
        if (programId == null) throw ApiException(400, 'NO_PROGRAM', 'Choose a programme');
        if (!confirmed) throw ApiException(400, 'NOT_CONFIRMED', 'Tick the confirmation first');
        created = await api.post('/residents/$residentId/livelihood-applications', {
          'programId': programId,
          if (idea.text.trim().isNotEmpty) 'businessIdea': idea.text.trim(),
        }) as Json;
      },
    );
    if (ok != true || created == null) return;
    ref.invalidate(managedLivelihoodProvider(residentId));
    if (context.mounted) context.go('/app/residents/$residentId/livelihood/${created!['id']}');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(managedLivelihoodProvider(residentId));
    return SectionCard(
      title: 'Livelihood applications',
      onAction: () => _apply(context, ref),
      actionLabel: 'Apply for a programme',
      actionIcon: Icons.volunteer_activism_outlined,
      child: async.when(
        loading: () => const LinearProgressIndicator(),
        error: (e, _) => Text('Could not load applications: $e'),
        data: (body) {
          final rows = (body['data'] as List).cast<Json>();
          if (rows.isEmpty) {
            return const Text('None yet. Apply here when the resident wants to join a programme, then upload the documents they show you.',
                style: TextStyle(color: AppColors.textMuted));
          }
          return Column(children: [
            for (final a in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(a['title'] as String),
                // Status under the details so the row fits a phone screen.
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a['provider_name']} · ${labelOf(assistanceTypeLabels, a['assistance_type'])}'),
                  const SizedBox(height: 4),
                  LabelChip(a['status'], livelihoodStatusLabels),
                ]),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/app/residents/$residentId/livelihood/${a['id']}'),
              ),
          ]);
        },
      ),
    );
  }
}
