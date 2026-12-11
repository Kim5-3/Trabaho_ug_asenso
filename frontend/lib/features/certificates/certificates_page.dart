import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../shared/file_download.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart' show apiClientProvider;
import '../dashboard/app_shell.dart';
import '../profile/certificate_widgets.dart' show showCertificateDecisionDialog;
import '../profile/profile_controller.dart' show Json;

typedef CertQuery = ({String status, String q, bool withCopy, int page});
typedef TrainingCertQuery = ({String q, int page});

const _pageSize = 20;
const certificateQueueLabels = {'pending': 'To check', 'verified': 'Verified', 'rejected': 'Could not be verified'};

final residentCertificatesProvider = FutureProvider.autoDispose.family<Json, CertQuery>((ref, f) async =>
    await ref.read(apiClientProvider).get('/certificates/residents', query: {
      'status': f.status,
      if (f.q.isNotEmpty) 'q': f.q,
      if (f.withCopy) 'withCopy': 'true',
      'page': f.page,
      'pageSize': _pageSize,
    }) as Json);

final trainingCertificatesProvider = FutureProvider.autoDispose.family<Json, TrainingCertQuery>((ref, f) async =>
    await ref.read(apiClientProvider).get('/certificates/training', query: {
      if (f.q.isNotEmpty) 'q': f.q,
      'page': f.page,
      'pageSize': _pageSize,
    }) as Json);

String _date(String? iso) => iso == null ? '—' : DateFormat('MMM d, yyyy').format(DateTime.parse(iso).toLocal());
String _name(Json r) => '${r['first_name'] ?? ''} ${r['last_name'] ?? ''}'.trim();

/// PESO: residents' certificates waiting to be checked (and those already decided), plus training completion
/// certificates that providers uploaded.
class CertificatesPage extends StatelessWidget {
  const CertificatesPage({super.key, this.tab = 'residents'});
  final String tab;

  @override
  Widget build(BuildContext context) => AppShell(
        title: 'Certificates',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageHeader(title: 'Certificates', subtitle: 'Copies are opened through the system so each opening is recorded in the audit log. Do not save them elsewhere.'),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'residents', icon: Icon(Icons.badge_outlined), label: Text("Residents' certificates")),
                ButtonSegment(value: 'training', icon: Icon(Icons.workspace_premium_outlined), label: Text('Training completion')),
              ],
              selected: {tab},
              onSelectionChanged: (s) => context.go(s.first == 'training' ? '/app/certificates/training' : '/app/certificates'),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (tab == 'training') const _TrainingCertificates() else const _ResidentCertificates(),
        ]),
      );
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.label, required this.onSubmitted});
  final String label;
  final ValueChanged<String> onSubmitted;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 280,
        child: TextField(
          textInputAction: TextInputAction.search,
          onSubmitted: (s) => onSubmitted(s.trim()),
          decoration: InputDecoration(labelText: label, prefixIcon: const Icon(Icons.search)),
        ),
      );
}

class _Pager extends StatelessWidget {
  const _Pager({required this.page, required this.total, required this.onPage});
  final int page;
  final int total;
  final ValueChanged<int> onPage;
  @override
  Widget build(BuildContext context) {
    final pages = (total / _pageSize).ceil();
    if (pages <= 1) return const SizedBox.shrink();
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      IconButton(tooltip: 'Previous page', icon: const Icon(Icons.chevron_left), onPressed: page > 1 ? () => onPage(page - 1) : null),
      Text('Page $page of $pages'),
      IconButton(tooltip: 'Next page', icon: const Icon(Icons.chevron_right), onPressed: page < pages ? () => onPage(page + 1) : null),
    ]);
  }
}

class _ResidentCertificates extends ConsumerStatefulWidget {
  const _ResidentCertificates();
  @override
  ConsumerState<_ResidentCertificates> createState() => _ResidentCertificatesState();
}

class _ResidentCertificatesState extends ConsumerState<_ResidentCertificates> {
  CertQuery _q = (status: 'pending', q: '', withCopy: false, page: 1);

  Future<void> _check(Json c) async {
    final ok = await showCertificateDecisionDialog(context, ref, c['resident_id'] as String, c);
    if (ok) ref.invalidate(residentCertificatesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(residentCertificatesProvider(_q));
    final counts = (async.value?['counts'] as Json?) ?? const {};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            for (final e in certificateQueueLabels.entries) ButtonSegment(value: e.key, label: Text('${e.value} (${counts[e.key] ?? 0})')),
          ],
          selected: {_q.status},
          onSelectionChanged: (s) => setState(() => _q = (status: s.first, q: _q.q, withCopy: _q.withCopy, page: 1)),
        ),
        _SearchField(
          label: 'Resident, certificate or issuer',
          onSubmitted: (s) => setState(() => _q = (status: _q.status, q: s, withCopy: _q.withCopy, page: 1)),
        ),
        FilterChip(
          label: const Text('Only with an attached copy'),
          selected: _q.withCopy,
          onSelected: (v) => setState(() => _q = (status: _q.status, q: _q.q, withCopy: v, page: 1)),
        ),
      ]),
      const SizedBox(height: AppSpacing.md),
      async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => MessageBanner.error('Could not load certificates: $e'),
        data: (body) {
          final rows = (body['data'] as List).cast<Json>();
          if (rows.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text(_q.status == 'pending' ? 'No certificates are waiting to be checked.' : 'No certificates match.',
                  style: const TextStyle(color: AppColors.textMuted)),
            );
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final c in rows) _ResidentCertificateCard(cert: c, onCheck: () => _check(c)),
            _Pager(page: _q.page, total: (body['total'] as num).toInt(),
                onPage: (p) => setState(() => _q = (status: _q.status, q: _q.q, withCopy: _q.withCopy, page: p))),
          ]);
        },
      ),
    ]);
  }
}

class _ResidentCertificateCard extends ConsumerWidget {
  const _ResidentCertificateCard({required this.cert, required this.onCheck});
  final Json cert;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = cert;
    final fileId = c['file_id'] as String?;
    final status = c['verification_status'] as String;
    final details = [
      if (c['issuing_body'] != null) 'Issued by ${c['issuing_body']}',
      if (c['credential_number'] != null) 'No. ${c['credential_number']}',
      if (c['issued_date'] != null) 'Issued ${_date(c['issued_date'])}',
      if (c['expiry_date'] != null) 'Expires ${_date(c['expiry_date'])}',
    ].join(' · ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(c['name'] as String, style: Theme.of(context).textTheme.titleMedium),
          if (details.isNotEmpty) Text(details),
          const SizedBox(height: 4),
          Text('${_name(c)} · ${c['barangay_name'] ?? 'No barangay'}${c['staff_managed'] == true ? ' · Staff-managed' : ''}',
              style: const TextStyle(color: AppColors.textMuted)),
          Text(
            switch (status) {
              'pending' => fileId == null ? 'No copy attached' : 'Copy attached ${_date(c['file_uploaded_at'])}',
              'verified' => 'Verified ${_date(c['verified_at'])}${c['verified_by_name'] != null ? ' by ${c['verified_by_name']}' : ''}',
              _ => 'Could not be verified (${_date(c['verified_at'])})${c['verified_by_name'] != null ? ' by ${c['verified_by_name']}' : ''}',
            },
            style: const TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(spacing: AppSpacing.sm, runSpacing: 4, children: [
            if (fileId != null)
              OutlinedButton.icon(
                onPressed: () => downloadFile(context, ref, fileId),
                icon: Icon(fileIcon(c['file_type'] as String?), size: 18),
                label: const Text('Open copy'),
              ),
            if (status == 'pending')
              FilledButton.icon(onPressed: onCheck, icon: const Icon(Icons.fact_check_outlined, size: 18), label: const Text('Check certificate'))
            else
              TextButton(onPressed: onCheck, child: const Text('Change result')),
            TextButton(onPressed: () => context.push('/app/residents/${c['resident_id']}'), child: const Text('Open record')),
          ]),
        ]),
      ),
    );
  }
}

class _TrainingCertificates extends ConsumerStatefulWidget {
  const _TrainingCertificates();
  @override
  ConsumerState<_TrainingCertificates> createState() => _TrainingCertificatesState();
}

class _TrainingCertificatesState extends ConsumerState<_TrainingCertificates> {
  TrainingCertQuery _q = (q: '', page: 1);

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(trainingCertificatesProvider(_q));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Certificates of completion uploaded by verified training providers for learners they marked completed.',
          style: TextStyle(color: AppColors.textMuted)),
      const SizedBox(height: AppSpacing.sm),
      Align(
        alignment: Alignment.centerLeft,
        child: _SearchField(label: 'Resident, programme or provider', onSubmitted: (s) => setState(() => _q = (q: s, page: 1))),
      ),
      const SizedBox(height: AppSpacing.md),
      async.when(
        loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => MessageBanner.error('Could not load certificates: $e'),
        data: (body) {
          final rows = (body['data'] as List).cast<Json>();
          if (rows.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Text('No training certificates yet.', style: TextStyle(color: AppColors.textMuted)),
            );
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final e in rows)
              Card(
                child: ListTile(
                  leading: Icon(fileIcon(e['file_type'] as String?)),
                  title: Text('${e['program_title']} — ${e['provider_name']}'),
                  subtitle: Text('${_name(e)} · ${e['barangay_name'] ?? 'No barangay'}\n'
                      'Completed ${_date(e['completed_at'])} · uploaded ${_date(e['file_uploaded_at'])}'),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'Open certificate',
                    icon: const Icon(Icons.download_outlined),
                    onPressed: () => downloadFile(context, ref, e['file_id'] as String),
                  ),
                ),
              ),
            _Pager(page: _q.page, total: (body['total'] as num).toInt(), onPage: (p) => setState(() => _q = (q: _q.q, page: p))),
          ]);
        },
      ),
    ]);
  }
}
