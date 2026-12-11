import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../profile/profile_controller.dart' show Json;

// ---------------------------------------------------------------- resident

final skillsGapProvider = FutureProvider.autoDispose.family<Json, String?>((ref, vacancyId) async {
  return await ref.read(apiClientProvider).get('/skills-gap/me', query: {'vacancyId': vacancyId}) as Json;
});

String _level(int? l) => l == null ? 'Not yet' : (proficiencyLabels[l] ?? '$l');

class SkillsGapPage extends ConsumerWidget {
  const SkillsGapPage({super.key, this.vacancyId});
  final String? vacancyId;

  String _basisText(Json b) => switch (b['basis']) {
    'vacancy' => 'For "${(b['vacancy'] as Json)['title']}".',
    'interests' => 'Based on ${b['targetCount']} open vacancies in the job categories you prefer or have worked in.',
    _ => 'Based on all ${b['targetCount']} open vacancies. Add preferred job categories to your profile to focus this list.',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(skillsGapProvider(vacancyId));
    return AppShell(
      title: 'Skills to learn',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Skills to learn', style: Theme.of(context).textTheme.headlineSmall)),
              if (vacancyId != null) TextButton(onPressed: () => context.go('/app/skills-gap'), child: const Text('All my target jobs')),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          async.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (b) {
              final skills = (b['skills'] as List).cast<Json>();
              final strengths = (b['strengths'] as List).cast<Json>();
              final hints = (b['hints'] as List).cast<String>();
              final edu = b['education'] as Json, exp = b['experience'] as Json;
              final target = b['targetCount'] as int;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_basisText(b), style: const TextStyle(color: AppColors.textMuted)),
                  const SizedBox(height: AppSpacing.sm),
                  if (target == 0)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('There are no open vacancies to compare with yet. Check back when new vacancies are approved.'),
                      ),
                    )
                  else ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'You already meet every strict requirement for ${b['readyCount']} of $target vacancies.',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            if ((edu['blocking'] as int) > 0) Text('• ${edu['blocking']} require a higher education level than you have recorded.'),
                            if ((exp['blocking'] as int) > 0) Text('• ${exp['blocking']} require more work experience than you have recorded.'),
                            if (strengths.isNotEmpty) ...[
                              const SizedBox(height: AppSpacing.sm),
                              const Text('Your in-demand skills', style: TextStyle(fontWeight: FontWeight.w600)),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final s in strengths)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: const Icon(Icons.check_circle, size: 16, color: AppColors.success),
                                      label: Text('${s['name']} · ${s['demandCount']} job${s['demandCount'] == 1 ? '' : 's'}'),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (hints.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: MessageBannerAction(
                          text: 'Your profile may be missing information: ${hints.join(' ')}',
                          action: 'Update my profile',
                          onPressed: () => context.go('/app/profile'),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.md),
                    if (skills.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('You already have every skill these vacancies list, at the level they ask for.'),
                        ),
                      )
                    else ...[
                      Text('Skills that would open the most doors', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: AppSpacing.sm),
                      for (final s in skills) _GapCard(skill: s, trainingOpen: b['trainingProgrammesOpen'] == true),
                    ],
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _GapCard extends StatelessWidget {
  const _GapCard({required this.skill, required this.trainingOpen});
  final Json skill;
  final bool trainingOpen;

  @override
  Widget build(BuildContext context) {
    final training = (skill['training'] as List).cast<Json>();
    final unlocks = skill['unlocks'] as int;
    final demand = skill['demandCount'] as int;
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(skill['name'], style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                if (unlocks > 0)
                  Chip(backgroundColor: AppColors.success.withValues(alpha: 0.12), label: Text('Opens $unlocks job${unlocks == 1 ? '' : 's'}')),
              ],
            ),
            Text('Your level: ${_level(skill['currentLevel'] as int?)}  →  needed: ${_level(skill['suggestedLevel'] as int)}'),
            Text(
              'Asked for by $demand vacanc${demand == 1 ? 'y' : 'ies'} (${skill['mandatoryCount']} as a strict requirement, ${skill['openings']} opening${skill['openings'] == 1 ? '' : 's'}).',
              style: const TextStyle(color: AppColors.textMuted),
            ),
            if (unlocks > 0)
              Text(
                'This is the only strict requirement you are missing for $unlocks of them.',
                style: const TextStyle(color: AppColors.success, fontWeight: FontWeight.w600),
              ),
            const SizedBox(height: AppSpacing.sm),
            if (training.isNotEmpty) ...[
              const Text('Where to learn it', style: TextStyle(fontWeight: FontWeight.w600)),
              for (final t in training)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  onTap: () => context.go('/training/${t['id']}'),
                  trailing: const Icon(Icons.chevron_right),
                  leading: const Icon(Icons.school_outlined),
                  title: Text(t['title']),
                  subtitle: Text(
                    [
                      t['provider_name'],
                      if (t['start_date'] != null) 'starts ${DateFormat('MMM d').format(DateTime.parse(t['start_date']))}',
                      (t['fee'] as num) == 0 ? 'free' : '₱${NumberFormat.decimalPattern('en_PH').format(t['fee'])}',
                      'apply by ${DateFormat('MMM d').format(DateTime.parse(t['application_deadline']))}',
                    ].whereType<String>().join(' · '),
                  ),
                ),
            ] else
              Text(
                trainingOpen
                    ? 'No open training programme lists this skill right now. PESO can advise on other options.'
                    : 'Training programmes will appear here once providers publish them and PESO approves them.',
                style: const TextStyle(color: AppColors.textMuted, fontStyle: FontStyle.italic),
              ),
          ],
        ),
      ),
    );
  }
}

/// Info banner with an action button.
class MessageBannerAction extends StatelessWidget {
  const MessageBannerAction({super.key, required this.text, required this.action, required this.onPressed});
  final String text, action;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(AppSpacing.sm),
    decoration: BoxDecoration(color: AppColors.teal.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
    child: Row(
      children: [
        const Icon(Icons.lightbulb_outline, color: AppColors.teal),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text)),
        TextButton(onPressed: onPressed, child: Text(action)),
      ],
    ),
  );
}

// ---------------------------------------------------------------- staff overview

final _overviewProvider = FutureProvider.autoDispose.family<Json, int?>((ref, barangayId) async {
  return await ref.read(apiClientProvider).get('/skills-gap/overview', query: {'barangayId': barangayId}) as Json;
});

class SkillsDemandPage extends ConsumerStatefulWidget {
  const SkillsDemandPage({super.key});
  @override
  ConsumerState<SkillsDemandPage> createState() => _SkillsDemandPageState();
}

class _SkillsDemandPageState extends ConsumerState<SkillsDemandPage> {
  int? _barangay;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_overviewProvider(_barangay));
    final barangays = ref.watch(barangaysProvider).value ?? const <RefItem>[];
    return AppShell(
      title: 'Skills demand',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Skills demand and supply', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 4),
          const Text(
            'Skills asked for by open vacancies, compared with open-to-work residents who have the skill at the lowest level any vacancy asks for. '
            'Use it to plan training. Counts are live from the registry.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.md),
          async.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => MessageBanner.error(e.toString()),
            data: (b) {
              final rows = (b['rows'] as List).cast<Json>();
              final scope = b['barangays'];
              final allowed = scope == 'all' ? barangays : barangays.where((x) => _barangay == x.id || (scope as List).contains(x.id)).toList();
              final threshold = b['threshold'];
              String n(Json r, String k, String sup) => r[sup] == true ? '<$threshold' : '${r[k]}';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (b['note'] != null) MessageBanner.info(b['note']),
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (scope == 'all' || (scope as List).isNotEmpty)
                        SizedBox(
                          width: 280,
                          child: DropdownButtonFormField<int?>(
                            initialValue: _barangay,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Residents from'),
                            items: [
                              DropdownMenuItem(
                                value: null,
                                child: Text(scope == 'all' ? 'Whole city' : 'All my barangays', overflow: TextOverflow.ellipsis),
                              ),
                              for (final x in allowed)
                                DropdownMenuItem(
                                  value: x.id,
                                  child: Text(x.name, overflow: TextOverflow.ellipsis),
                                ),
                            ],
                            onChanged: (x) => setState(() => _barangay = x),
                          ),
                        ),
                      Text(
                        '${b['openVacancies']} open vacancies · '
                        '${b['totalJobseekersSuppressed'] == true ? '<$threshold' : b['totalJobseekers']} open-to-work residents',
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (rows.isEmpty && b['note'] == null)
                    const Card(
                      child: Padding(padding: EdgeInsets.all(24), child: Text('No open vacancy lists specific skills yet.')),
                    )
                  else if (rows.isNotEmpty)
                    Card(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('Skill')),
                            DataColumn(label: Text('Vacancies\n(strict)'), numeric: true),
                            DataColumn(label: Text('Openings'), numeric: true),
                            DataColumn(label: Text('Lowest level\nasked')),
                            DataColumn(label: Text('Qualified\nresidents'), numeric: true),
                            DataColumn(label: Text('Open training\nprogrammes'), numeric: true),
                          ],
                          rows: [
                            for (final r in rows)
                              DataRow(
                                cells: [
                                  DataCell(Text(r['name'])),
                                  DataCell(Text('${r['vacancies']} (${r['mandatoryVacancies']})')),
                                  DataCell(Text('${r['openings']}')),
                                  DataCell(Text(proficiencyLabels[r['minLevel']] ?? '')),
                                  DataCell(Text(n(r, 'qualifiedResidents', 'qualifiedSuppressed'))),
                                  DataCell(Text('${r['trainingProgrammes']}')),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Counts of residents between 1 and ${threshold - 1} are shown as "<$threshold" to protect privacy.',
                    style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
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
