import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;

/// Chart tokens (validated single-series hue on the white surface; recessive grid and axis).
class _Chart {
  static const series = Color(0xFF257DE0);
  static const baseline = Color(0xFFC2C2C2);
  static const hiddenFill = Color(0xFFE7E7E7);
}

typedef AnalyticsQuery = ({String period, int? barangayId});

const _periods = {'30d': 'Last 30 days', '90d': 'Last 90 days', '12m': 'Last 12 months', 'ytd': 'This year'};

String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// Period → (from, to) in local dates (the API counts Philippine calendar days).
(String, String) periodRange(String period, DateTime today) {
  final t = DateTime(today.year, today.month, today.day);
  final from = switch (period) {
    '90d' => t.subtract(const Duration(days: 89)),
    '12m' => DateTime(t.year - 1, t.month, t.day).add(const Duration(days: 1)),
    'ytd' => DateTime(t.year, 1, 1),
    _ => t.subtract(const Duration(days: 29)),
  };
  return (_iso(from), _iso(t));
}

final _overviewProvider = FutureProvider.autoDispose.family<Json, AnalyticsQuery>((ref, q) async {
  final (from, to) = periodRange(q.period, DateTime.now());
  return await ref.read(apiClientProvider).get('/analytics/overview', query: {'from': from, 'to': to, 'barangayId': q.barangayId}) as Json;
});

final _trendsProvider = FutureProvider.autoDispose.family<Json, int?>((ref, barangayId) async {
  return await ref.read(apiClientProvider).get('/analytics/trends', query: {'months': 12, 'barangayId': barangayId}) as Json;
});

class AnalyticsPage extends ConsumerStatefulWidget {
  const AnalyticsPage({super.key});
  @override
  ConsumerState<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends ConsumerState<AnalyticsPage> {
  AnalyticsQuery _q = (period: '30d', barangayId: null);
  bool _table = false;

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).user;
    final citywide = user?.can('analytics.view_citywide') == true;
    final overview = ref.watch(_overviewProvider(_q));
    final trends = ref.watch(_trendsProvider(_q.barangayId));
    final barangays = citywide ? (ref.watch(barangaysProvider).value ?? const <RefItem>[]) : const <RefItem>[];
    final t = Theme.of(context).textTheme;

    return AppShell(
      title: 'Analytics',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Analytics', style: t.headlineSmall),
        const SizedBox(height: 4),
        const Text('Counted from the system\'s live records when you open this page. Nothing here is estimated.',
            style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        // Filters: one row above the charts.
        Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              segments: [for (final e in _periods.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {_q.period},
              onSelectionChanged: (s) => setState(() => _q = (period: s.first, barangayId: _q.barangayId)),
            ),
          ),
          if (citywide)
            SizedBox(
              width: 260,
              child: SelectField<int>(
                label: 'Barangay (all if empty)',
                value: _q.barangayId,
                options: {for (final b in barangays) b.id: b.name},
                onChanged: (v) => setState(() => _q = (period: _q.period, barangayId: v)),
              ),
            ),
        ]),
        const SizedBox(height: AppSpacing.md),
        overview.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (o) => o['note'] != null ? MessageBanner.info(o['note']) : _Overview(o: o),
        ),
        const SizedBox(height: AppSpacing.lg),
        Row(children: [
          Expanded(child: Text('Monthly trends (last 12 months)', style: t.titleLarge)),
          TextButton.icon(
            onPressed: () => setState(() => _table = !_table),
            icon: Icon(_table ? Icons.bar_chart : Icons.table_rows_outlined),
            label: Text(_table ? 'Show charts' : 'Show as table'),
          ),
        ]),
        const SizedBox(height: AppSpacing.sm),
        trends.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (tr) => (tr['months'] as List).isEmpty ? const SizedBox.shrink() : _Trends(tr: tr, table: _table),
        ),
        const SizedBox(height: AppSpacing.lg),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: () => context.go('/app/map/barangays'), icon: const Icon(Icons.location_city_outlined), label: const Text('Counts by barangay')),
          OutlinedButton.icon(onPressed: () => context.go('/app/skills-demand'), icon: const Icon(Icons.insights_outlined), label: const Text('Skills demand vs supply')),
        ]),
      ]),
    );
  }
}

String _fmt(Object? n, int threshold) => n == null ? '<$threshold' : NumberFormat.decimalPattern().format(n);

class _Overview extends StatelessWidget {
  const _Overview({required this.o});
  final Json o;

  @override
  Widget build(BuildContext context) {
    final th = o['threshold'] as int;
    final r = o['residents'] as Json, j = o['jobs'] as Json, tr = o['training'] as Json, l = o['livelihood'] as Json;
    final ref = o['referrals'] as Json, out = o['outcomes'] as Json;
    String v(Object? n) => _fmt(n, th);
    final rate = ref['successRate'] as num?;
    final excluded = r['excludedNonLive'] as int;

    Widget section(String title, List<Widget> tiles) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: tiles),
          ]),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MessageBanner.info([
        o['scope'] == 'citywide' ? 'City-wide figures.' : 'Figures for the selected barangay(s).',
        '"<$th" means fewer than $th — hidden to protect privacy'
            '${o['scope'] == 'citywide' ? ' (in breakdowns)' : ''}.',
        if (excluded > 0) '$excluded demo/test resident record${excluded == 1 ? '' : 's'} excluded.',
      ].join(' ')),
      const SizedBox(height: AppSpacing.md),
      section('Residents', [
        StatTile(label: 'Registered residents', value: v(r['registered'])),
        StatTile(label: 'Open to work', value: v(r['jobseekers'])),
        StatTile(label: 'New in period', value: v(r['newInPeriod'])),
      ]),
      section('Jobs', [
        StatTile(label: 'Open vacancies', value: v(j['openVacancies']), caption: '${v(j['openings'])} openings'),
        StatTile(label: 'Verified employers', value: v(j['verifiedEmployers'])),
        StatTile(label: 'Vacancies published', value: v(j['vacanciesPublished']), caption: 'in period'),
        StatTile(label: 'Job applications', value: v(j['applications']), caption: 'in period'),
        StatTile(label: 'Hires reported by employers', value: v(j['hiresReported']), caption: 'in period'),
      ]),
      section('Training & livelihood', [
        StatTile(label: 'Open training programmes', value: v(tr['openProgrammes'])),
        StatTile(label: 'Training applications', value: v(tr['applications']), caption: 'in period'),
        StatTile(label: 'Courses completed', value: v(tr['completions']), caption: 'in period'),
        StatTile(label: 'Open livelihood programmes', value: v(l['openProgrammes']), caption: 'city-wide'),
        StatTile(label: 'Livelihood applications', value: v(l['applications']), caption: 'in period'),
        StatTile(label: 'Assistance received', value: v(l['assisted']), caption: 'in period'),
      ]),
      section('Referrals & outcomes', [
        StatTile(label: 'Referrals made', value: v(ref['created']), caption: 'in period'),
        StatTile(label: 'Active referrals', value: v(ref['active']), caption: 'now'),
        StatTile(
          label: 'Referral success',
          value: rate == null ? '—' : '${(rate * 100).round()}%',
          caption: rate == null
              ? 'needs at least $th closed in period'
              : '${v(ref['closedSuccess'])} of ${v(ref['closedInPeriod'])} closed',
        ),
        StatTile(label: 'Confirmed outcomes', value: v(out['confirmedTotal']), caption: 'in period'),
        StatTile(label: 'Outcomes awaiting review', value: v(out['pendingReview']), caption: 'now'),
      ]),
      Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.md, children: [
        SizedBox(
          width: 520,
          child: BreakdownCard(
            title: 'Registered residents by situation',
            threshold: th,
            rows: [for (final x in (r['byEmploymentStatus'] as List).cast<Json>()) (labelOf(employmentStatusLabels, x['key']), x['count'] as int?)],
          ),
        ),
        SizedBox(
          width: 520,
          child: BreakdownCard(
            title: 'Confirmed outcomes in period, by type',
            threshold: th,
            rows: [for (final x in (out['confirmedByType'] as List).cast<Json>()) (labelOf(_outcomeLabels, x['key']), x['count'] as int?)],
          ),
        ),
      ]),
    ]);
  }
}

const _outcomeLabels = {
  'hired': 'Hired', 'self_employed': 'Self-employed', 'livelihood_started': 'Livelihood started',
  'training_completed': 'Training completed', 'other': 'Other',
};

/// Headline number.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.caption});
  final String label, value;
  final String? caption;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 200,
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: AppColors.navy)),
              if (caption != null) Text(caption!, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ]),
          ),
        ),
      );
}

/// Horizontal bars, one hue, fixed category order. Hidden (small) values show "<n" with no bar.
class BreakdownCard extends StatelessWidget {
  const BreakdownCard({super.key, required this.title, required this.rows, required this.threshold});
  final String title;
  final List<(String, int?)> rows;
  final int threshold;

  @override
  Widget build(BuildContext context) {
    final max = rows.fold<int>(0, (m, r) => (r.$2 ?? 0) > m ? r.$2! : m);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          for (final (label, n) in rows)
            Tooltip(
              message: n == null ? '$label: fewer than $threshold (hidden for privacy)' : '$label: $n',
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  SizedBox(width: 160, child: Text(label, overflow: TextOverflow.ellipsis)),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) => Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          height: 14,
                          width: n == null || max == 0 ? 0 : (c.maxWidth * n / max).clamp(2, c.maxWidth),
                          decoration: const BoxDecoration(
                            color: _Chart.series,
                            borderRadius: BorderRadius.horizontal(right: Radius.circular(4)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 48, child: Text(_fmt(n, threshold), textAlign: TextAlign.right)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

const _trendTitles = {
  'registrations': 'New resident registrations',
  'applications': 'Job applications',
  'hires': 'Hires reported by employers',
  'referrals': 'Referrals made',
  'confirmed_outcomes': 'Outcomes confirmed by PESO',
  'vacancies_published': 'Vacancies published',
};

class _Trends extends StatelessWidget {
  const _Trends({required this.tr, required this.table});
  final Json tr;
  final bool table;

  @override
  Widget build(BuildContext context) {
    final months = (tr['months'] as List).cast<String>();
    final series = tr['series'] as Json;
    final th = tr['threshold'] as int;
    String label(String ym) => DateFormat('MMM yy').format(DateTime.parse('$ym-01'));
    if (table) {
      return Card(
        margin: EdgeInsets.zero,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: [const DataColumn(label: Text('Month')), for (final k in _trendTitles.keys) DataColumn(label: Text(_trendTitles[k]!), numeric: true)],
            rows: [
              for (final (i, m) in months.indexed)
                DataRow(cells: [
                  DataCell(Text(label(m))),
                  for (final k in _trendTitles.keys) DataCell(Text(_fmt((series[k] as List)[i], th))),
                ]),
            ],
          ),
        ),
      );
    }
    // Small multiples: one measure per chart, each on its own scale (never two y-axes on one chart).
    return Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.md, children: [
      for (final k in _trendTitles.keys)
        SizedBox(
          width: 340,
          child: MonthlyBars(title: _trendTitles[k]!, months: months.map(label).toList(), values: (series[k] as List).cast<int?>(), threshold: th),
        ),
    ]);
  }
}

/// Column chart for one monthly series: 4px rounded tops on a baseline, 2px gaps, per-bar tooltip.
class MonthlyBars extends StatelessWidget {
  const MonthlyBars({super.key, required this.title, required this.months, required this.values, required this.threshold});
  final String title;
  final List<String> months;
  final List<int?> values;
  final int threshold;

  @override
  Widget build(BuildContext context) {
    final max = values.fold<int>(0, (m, v) => (v ?? 0) > m ? v! : m);
    final total = values.fold<int>(0, (a, v) => a + (v ?? 0));
    final anyHidden = values.any((v) => v == null);
    const plotHeight = 96.0;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('Total ${NumberFormat.decimalPattern().format(total)}${anyHidden ? ' + hidden months' : ''} · highest month $max',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: plotHeight,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final (i, v) in values.indexed)
                Expanded(
                  child: Tooltip(
                    message: v == null ? '${months[i]}: fewer than $threshold (hidden)' : '${months[i]}: $v',
                    child: Container(
                      // Hit target is the full column height, larger than the bar itself.
                      color: Colors.transparent,
                      height: plotHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 1), // 2px gap between bars
                      alignment: Alignment.bottomCenter,
                      child: v == null
                          ? Container(height: 6, color: _Chart.hiddenFill)
                          : Container(
                              height: max == 0 ? 0 : (plotHeight * v / max).clamp(v > 0 ? 2.0 : 0.0, plotHeight),
                              decoration: const BoxDecoration(
                                color: _Chart.series,
                                borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
                              ),
                            ),
                    ),
                  ),
                ),
            ]),
          ),
          Container(height: 1, color: _Chart.baseline),
          const SizedBox(height: 4),
          Row(children: [
            Text(months.first, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
            const Spacer(),
            Text(months.last, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          ]),
        ]),
      ),
    );
  }
}
