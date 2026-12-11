import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart';
import '../profile/profile_controller.dart' show Json;
import 'match_widgets.dart';

// ---------------------------------------------------------------- resident: recommended jobs

final recommendationsProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/matching/me/jobs', query: {'limit': 30}) as Json,
);

class RecommendationsPage extends ConsumerWidget {
  const RecommendationsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(recommendationsProvider);
    return AppShell(
      title: 'Recommended jobs',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Recommended jobs', style: Theme.of(context).textTheme.headlineSmall)),
          IconButton(tooltip: 'Refresh', onPressed: () => ref.invalidate(recommendationsProvider), icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 4),
        const Text(matchDisclaimer, style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: AppSpacing.md),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final results = (body['results'] as List).cast<Json>();
            final hints = (body['hints'] as List).cast<String>();
            final weights = body['weights'] as Json;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (hints.isNotEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Improve your matches', style: TextStyle(fontWeight: FontWeight.w700)),
                      for (final h in hints) Text('• $h'),
                      const SizedBox(height: AppSpacing.sm),
                      OutlinedButton(onPressed: () => context.go('/app/profile'), child: const Text('Update my profile')),
                    ]),
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '${body['totalMatches']} of ${body['openVacancies']} open vacancies match you at ${pct(body['minScore'] as num)} or more.',
                style: const TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (results.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text((body['openVacancies'] as int) == 0
                        ? 'There are no open vacancies you have not applied to yet. New vacancies appear here once PESO approves them.'
                        : 'No vacancy matches your profile closely enough yet. Adding skills and experience can help.'),
                  ),
                ),
              for (final r in results) _RecommendationCard(result: r, weights: weights),
            ]);
          },
        ),
      ]),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.result, required this.weights});
  final Json result;
  final Json weights;

  @override
  Widget build(BuildContext context) {
    final v = result['vacancy'] as Json;
    final unmet = ((result['explanation'] as Json)['unmetMandatory'] as List).length;
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ScoreBadge(result['score'] as num),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v['title'], style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(v['business_trade_name'] ?? v['business_name'], style: const TextStyle(color: AppColors.textMuted)),
                const SizedBox(height: 4),
                Wrap(spacing: 12, runSpacing: 4, children: [
                  Text(salaryText(v)),
                  Text(locationText(v)),
                  Text(labelOf(employmentTypeLabels, v['employment_type'])),
                  Text(deadlineText(v['application_deadline'])),
                ]),
                if (unmet > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('$unmet strict requirement${unmet == 1 ? '' : 's'} not yet met',
                        style: const TextStyle(color: AppColors.amber, fontWeight: FontWeight.w600)),
                  ),
              ]),
            ),
            FilledButton.tonal(onPressed: () => context.go('/jobs/${v['id']}'), child: const Text('View')),
          ]),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Why this match?'),
            children: [MatchBreakdown(match: result, weights: weights)],
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- resident: "how you match" on a job page

final vacancyMatchProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/matching/me/jobs/$id') as Json,
);

class HowYouMatchCard extends ConsumerWidget {
  const HowYouMatchCard({super.key, required this.vacancyId});
  final String vacancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(vacancyMatchProvider(vacancyId));
    return async.maybeWhen(
      data: (m) => Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              ScoreBadge(m['score'] as num, size: 48),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text('How your profile matches', style: Theme.of(context).textTheme.titleLarge)),
            ]),
            const SizedBox(height: AppSpacing.md),
            MatchBreakdown(match: m, weights: m['weights'] as Json),
            if (((m['explanation'] as Json)['missingSkills'] as List).isNotEmpty || ((m['explanation'] as Json)['partialSkills'] as List).isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => context.go('/app/skills-gap?vacancyId=$vacancyId'),
                  icon: const Icon(Icons.school_outlined),
                  label: const Text('What to learn for this job'),
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
            const Text(matchDisclaimer, style: TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
          ]),
        ),
      ),
      // The match is a helpful extra; if it can't load the job page still works.
      orElse: () => const SizedBox.shrink(),
    );
  }
}

// ---------------------------------------------------------------- staff: matching residents for a vacancy

final _candidatesProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => await ref.read(apiClientProvider).get('/matching/vacancies/$id/candidates') as Json,
);

class VacancyCandidatesPage extends ConsumerWidget {
  const VacancyCandidatesPage({super.key, required this.vacancyId});
  final String vacancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_candidatesProvider(vacancyId));
    return AppShell(
      title: 'Matching residents',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.canPop() ? context.pop() : context.go('/jobs/$vacancyId'),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back'),
          ),
        ),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e is ApiException && e.statusCode == 404 ? 'This vacancy is not open.' : e.toString()),
          data: (body) {
            final v = body['vacancy'] as Json;
            final rows = (body['data'] as List).cast<Json>();
            final weights = body['weights'] as Json;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Residents matching "${v['title']}"', style: Theme.of(context).textTheme.headlineSmall),
              Text(v['business_trade_name'] ?? v['business_name'], style: const TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: AppSpacing.sm),
              const MessageBanner.info(
                'For referral support only. Lists residents who are open to work and within your assigned area. '
                'Do not share this list with employers; refer residents through PESO. This view is logged.',
              ),
              const SizedBox(height: AppSpacing.sm),
              Text('${rows.length} shown of ${body['residentsConsidered']} residents considered (minimum ${pct(body['minScore'] as num)}).',
                  style: const TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: AppSpacing.sm),
              if (rows.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No residents match closely enough.'))),
              for (final r in rows)
                Card(
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        ScoreBadge(r['score'] as num, size: 48),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${r['first_name']} ${r['last_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text([r['barangay_name'], labelOf(employmentStatusLabels, r['employment_status'])].whereType<String>().join(' · '),
                                style: const TextStyle(color: AppColors.textMuted)),
                          ]),
                        ),
                        if (r['has_applied'] == true) const Chip(label: Text('Already applied')),
                        if (r['meetsMandatory'] != true) const Chip(label: Text('Missing a strict requirement')),
                        IconButton(
                          tooltip: 'Open resident record',
                          onPressed: () => context.push('/app/residents/${r['resident_id']}'),
                          icon: const Icon(Icons.open_in_new),
                        ),
                      ]),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Breakdown'),
                        children: [MatchBreakdown(match: r, weights: weights, showReasons: false)],
                      ),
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

// ---------------------------------------------------------------- admin: weights

final _settingsProvider = FutureProvider.autoDispose<Json>((ref) async => await ref.read(apiClientProvider).get('/matching/settings') as Json);

class MatchingSettingsPage extends ConsumerStatefulWidget {
  const MatchingSettingsPage({super.key});
  @override
  ConsumerState<MatchingSettingsPage> createState() => _MatchingSettingsPageState();
}

class _MatchingSettingsPageState extends ConsumerState<MatchingSettingsPage> {
  Map<String, int>? _w; // whole percentages, so the 100% total is exact
  int _min = 30;
  bool _busy = false;
  String? _error;

  int get _total => _w!.values.fold(0, (a, b) => a + b);

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiClientProvider).put('/matching/settings', {
        'weights': {for (final e in _w!.entries) e.key: e.value / 100},
        'minScore': _min / 100,
      });
      ref.invalidate(_settingsProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Matching settings saved')));
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_settingsProvider);
    return AppShell(
      title: 'Matching settings',
      child: async.when(
        loading: () => const SkeletonList(),
        error: (e, _) => MessageBanner.error(e.toString()),
        data: (s) {
          if (_w == null) {
            // Load the stored values once; afterwards the sliders own the state.
            _w = {for (final k in componentLabels.keys) k: (((s['weights'] as Json)[k] as num) * 100).round()};
            _min = ((s['minScore'] as num) * 100).round();
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Matching settings', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text('Engine ${s['version']}. The default weights (40/20/15/15/10) are starting values, not proven optimal. '
                'Changes apply to new recommendations immediately and are recorded in the audit log.',
                style: const TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: AppSpacing.md),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final k in componentLabels.keys)
                    Row(children: [
                      SizedBox(width: 160, child: Text(componentLabels[k]!)),
                      Expanded(
                        child: Slider(
                          value: _w![k]!.toDouble(),
                          max: 100,
                          divisions: 100,
                          label: '${_w![k]}%',
                          onChanged: (x) => setState(() => _w![k] = x.round()),
                        ),
                      ),
                      SizedBox(width: 48, child: Text('${_w![k]}%', textAlign: TextAlign.right)),
                    ]),
                  const Divider(),
                  Text('Total: $_total%',
                      style: TextStyle(fontWeight: FontWeight.w700, color: _total == 100 ? AppColors.success : AppColors.danger)),
                  if (_total != 100) const Text('The weights must add up to exactly 100%.', style: TextStyle(color: AppColors.danger)),
                  const SizedBox(height: AppSpacing.md),
                  Row(children: [
                    const SizedBox(width: 160, child: Text('Minimum score to recommend')),
                    Expanded(
                      child: Slider(value: _min.toDouble(), max: 100, divisions: 20, label: '$_min%', onChanged: (x) => setState(() => _min = x.round())),
                    ),
                    SizedBox(width: 48, child: Text('$_min%', textAlign: TextAlign.right)),
                  ]),
                  if (_error != null) MessageBanner.error(_error!),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(spacing: AppSpacing.sm, children: [
                    BusyButton(busy: _busy, onPressed: _total == 100 ? _save : null, label: 'Save settings'),
                    TextButton(
                      onPressed: () => setState(() {
                        _w = {'skills': 40, 'education': 20, 'experience': 15, 'location': 15, 'preference': 10};
                        _min = 30;
                      }),
                      child: const Text('Reset to defaults'),
                    ),
                  ]),
                ]),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const KnnComparisonCard(),
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- admin: experimental KNN comparison

final _knnStatusProvider = FutureProvider.autoDispose<Json>((ref) async => await ref.read(apiClientProvider).get('/matching/knn/status') as Json);

const _metricLabels = <String, (String, String)>{
  'overlapAtK': ('Overlap of top results', 'Share of the KNN top-k that the weighted engine also ranks in its top-k.'),
  'top1Agreement': ('Same first choice', 'Share of residents whose first recommendation is the same in both methods.'),
  'meanWeightedScoreOfWeightedTopK': ('Weighted score — weighted picks', 'Average explainable score of the weighted engine\'s top-k.'),
  'meanWeightedScoreOfKnnTopK': ('Weighted score — KNN picks', 'Average explainable score of the KNN\'s top-k, judged by the weighted engine.'),
  'mandatoryMetRateWeightedTopK': ('Strict requirements met — weighted', 'Share of weighted top-k where the resident meets every strict requirement.'),
  'mandatoryMetRateKnnTopK': ('Strict requirements met — KNN', 'Share of KNN top-k where the resident meets every strict requirement.'),
  'meanKnnSimilarity': ('Average KNN similarity', 'Cosine similarity of the KNN\'s picks (0–100%).'),
};

class KnnComparisonCard extends ConsumerStatefulWidget {
  const KnnComparisonCard({super.key});
  @override
  ConsumerState<KnnComparisonCard> createState() => _KnnComparisonCardState();
}

class _KnnComparisonCardState extends ConsumerState<KnnComparisonCard> {
  int _k = 5;
  bool _busy = false;
  String? _error;
  Json? _result;

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(apiClientProvider).post('/matching/evaluate', {'k': _k}) as Json;
      setState(() => _result = r);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(_knnStatusProvider);
    final r = _result;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.sm, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Experimental KNN comparison', style: Theme.of(context).textTheme.titleLarge),
            status.when(
              loading: () => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              error: (_, _) => const Chip(label: Text('Status unknown')),
              data: (s) => Tooltip(
                message: s['available'] == true ? '${s['algorithm']} ${s['version']}' : (s['reason'] ?? ''),
                child: Chip(
                  avatar: Icon(s['available'] == true ? Icons.check_circle : Icons.cloud_off,
                      size: 18, color: s['available'] == true ? AppColors.success : AppColors.textMuted),
                  label: Text(s['available'] == true ? 'ML service online' : 'ML service offline'),
                ),
              ),
            ),
            IconButton(tooltip: 'Check again', onPressed: () => ref.invalidate(_knnStatusProvider), icon: const Icon(Icons.refresh)),
          ]),
          const SizedBox(height: 4),
          const Text(
            'Compares the weighted engine with an experimental nearest-neighbour model (Python service) over all residents and '
            'open vacancies. Only anonymous features are sent to the service, and only totals are shown here. Residents always '
            'see the explainable weighted results — the KNN is for evaluation only.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(spacing: AppSpacing.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('Top-k:'),
            DropdownButton<int>(
              value: _k,
              items: [for (final k in const [1, 3, 5, 10, 20]) DropdownMenuItem(value: k, child: Text('$k'))],
              onChanged: (x) => setState(() => _k = x ?? 5),
            ),
            BusyButton(busy: _busy, onPressed: status.value?['available'] == true ? _run : null, label: 'Run comparison'),
          ]),
          if (_error != null) ...[const SizedBox(height: AppSpacing.sm), MessageBanner.error(_error!)],
          if (r != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text('${r['evaluated']} residents compared · ${r['openVacancies']} open vacancies'
                '${r['skippedInsufficientProfile'] != null ? ' · ${r['skippedInsufficientProfile']} skipped (no skills or job categories yet)' : ''}'
                '${r['knnLatencyMs'] != null ? ' · KNN took ${r['knnLatencyMs']} ms' : ''}'),
            if (r['metrics'] != null)
              for (final e in _metricLabels.entries)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.value.$1),
                  subtitle: Text(e.value.$2),
                  trailing: Text(
                    (r['metrics'] as Json)[e.key] == null ? '—' : pct((r['metrics'] as Json)[e.key] as num),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
            if (r['note'] != null) MessageBanner.info(r['note']),
          ],
        ]),
      ),
    );
  }
}
