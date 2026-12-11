import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/file_saver.dart' show saveBytesAsFile, openHtmlInNewTab;
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/widgets.dart';
import '../analytics/analytics_pages.dart' show periodRange;
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

typedef ReportQuery = ({String type, String period, int? barangayId});

const _periods = {'30d': 'Last 30 days', '90d': 'Last 90 days', '12m': 'Last 12 months', 'ytd': 'This year'};

Map<String, dynamic> _params(ReportQuery q) {
  final (from, to) = periodRange(q.period, DateTime.now());
  return {'from': from, 'to': to, 'barangayId': q.barangayId};
}

final _catalogProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/reports') as Json;
  return (res['data'] as List).cast<Json>();
});

final _reportProvider = FutureProvider.autoDispose.family<Json, ReportQuery>((ref, q) async {
  return await ref.read(apiClientProvider).get('/reports/${q.type}', query: _params(q)) as Json;
});

/// PESO reports: pick a report and period, preview it, download it as CSV or open a printable page.
class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});
  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  ReportQuery _q = (type: 'summary', period: '30d', barangayId: null);
  bool _busy = false;

  Future<void> _export(String format) async {
    setState(() => _busy = true);
    final api = ref.read(apiClientProvider);
    try {
      Future<({List<int> bytes, String filename, String contentType})> fetch() =>
          api.download('/reports/${_q.type}', query: {..._params(_q), 'format': format});
      if (format == 'csv') {
        final f = await fetch();
        await saveBytesAsFile(f.bytes, f.filename, f.contentType);
      } else {
        await openHtmlInNewTab(() async => (await fetch()).bytes);
      }
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(_catalogProvider);
    final report = ref.watch(_reportProvider(_q));
    final barangays = ref.watch(barangaysProvider).value ?? const <RefItem>[];
    final t = Theme.of(context).textTheme;
    final periodBased = _q.type != 'skills_demand';

    return AppShell(
      title: 'Reports',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Reports', style: t.headlineSmall),
        const SizedBox(height: 4),
        const Text('Built from the system\'s live records when you generate them. Every report you open or download is recorded in the audit log.',
            style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        catalog.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (list) => Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in list)
              ChoiceChip(
                label: Text(c['title'] as String),
                avatar: c['personalData'] == true ? const Icon(Icons.lock_outline, size: 16) : null,
                selected: _q.type == c['type'],
                onSelected: (_) => setState(() => _q = (type: c['type'] as String, period: _q.period, barangayId: _q.barangayId)),
              ),
          ]),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (periodBased)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<String>(
                segments: [for (final e in _periods.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {_q.period},
                onSelectionChanged: (s) => setState(() => _q = (type: _q.type, period: s.first, barangayId: _q.barangayId)),
              ),
            ),
          SizedBox(
            width: 260,
            child: SelectField<int>(
              label: 'Barangay (all if empty)',
              value: _q.barangayId,
              options: {for (final b in barangays) b.id: b.name},
              onChanged: (v) => setState(() => _q = (type: _q.type, period: _q.period, barangayId: v)),
            ),
          ),
          FilledButton.icon(
            onPressed: _busy ? null : () => _export('csv'),
            icon: const Icon(Icons.download_outlined),
            label: const Text('Download CSV'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _export('html'),
            icon: const Icon(Icons.print_outlined),
            label: const Text('Printable view'),
          ),
        ]),
        const SizedBox(height: AppSpacing.md),
        report.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (r) => ReportPreview(report: r),
        ),
      ]),
    );
  }
}

/// Report header, privacy note and table (the API caps the preview; downloads always have every row).
class ReportPreview extends StatelessWidget {
  const ReportPreview({super.key, required this.report});
  final Json report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final t = Theme.of(context).textTheme;
    final columns = (r['columns'] as List).cast<String>();
    final rows = (r['rows'] as List).cast<List>();
    final period = r['period'] as Json?;
    final meta = [
      period == null ? 'Current as of now' : 'Period: ${period['from']} to ${period['to']}',
      r['barangay'] == null ? 'All barangays' : 'Barangay: ${r['barangay']}',
      'Generated ${DateFormat('d MMM yyyy, h:mm a').format(DateTime.parse(r['generatedAt'] as String).toLocal())}',
    ].join(' · ');
    final numeric = [
      for (var i = 0; i < columns.length; i++) rows.isNotEmpty && rows.every((row) => row[i] == null || row[i] is num),
    ];

    return SectionCard(
      title: r['title'] as String,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(r['description'] as String),
        const SizedBox(height: 4),
        Text(meta, style: t.bodySmall?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.sm),
        r['personalData'] == true ? MessageBanner.error(r['note'] as String) : MessageBanner.info(r['note'] as String),
        const SizedBox(height: AppSpacing.sm),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text('No records for this period.', style: TextStyle(color: AppColors.textMuted)),
          )
        else ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 40,
              dataRowMinHeight: 36,
              dataRowMaxHeight: 64,
              columns: [for (var i = 0; i < columns.length; i++) DataColumn(label: Text(columns[i]), numeric: numeric[i])],
              rows: [
                for (final row in rows)
                  DataRow(cells: [
                    for (final cell in row)
                      DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 280), child: Text(cell == null ? '' : '$cell'))),
                  ]),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            r['truncated'] == true
                ? 'Showing the first ${rows.length} of ${r['totalRows']} rows. Download the CSV or open the printable view for all of them.'
                : '${rows.length} row${rows.length == 1 ? '' : 's'}',
            style: t.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ],
      ]),
    );
  }
}
