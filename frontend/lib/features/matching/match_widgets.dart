import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../shared/labels.dart';
import '../profile/profile_controller.dart' show Json;

const componentLabels = {
  'skills': 'Skills',
  'education': 'Education',
  'experience': 'Experience',
  'location': 'Location',
  'preference': 'Your preferences',
};

const matchDisclaimer = 'Match scores are a guide based on the information in a profile. '
    'They are not a guarantee, and they never decide who is hired — people do.';

String pct(num x) => '${(x * 100).round()}%';

Color scoreColor(num s) => s >= 0.75 ? AppColors.success : s >= 0.5 ? AppColors.teal : AppColors.amber;

/// Round score badge.
class ScoreBadge extends StatelessWidget {
  const ScoreBadge(this.score, {super.key, this.size = 56});
  final num score;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Match score ${pct(score)}',
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: score.toDouble(),
                strokeWidth: 5,
                backgroundColor: AppColors.border,
                color: scoreColor(score),
              ),
            ),
            Text(pct(score), style: TextStyle(fontWeight: FontWeight.w800, fontSize: size / 4)),
          ]),
        ),
      );
}

/// Per-component bars, labelled with the weight used, so the arithmetic is visible.
class ComponentBars extends StatelessWidget {
  const ComponentBars({super.key, required this.components, required this.weights});
  final Json components;
  final Json weights;
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final k in componentLabels.keys)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(width: 170, child: Text('${componentLabels[k]} (${pct(weights[k] as num)} weight)', style: const TextStyle(fontSize: 13))),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (components[k] as num).toDouble(),
                    minHeight: 8,
                    backgroundColor: AppColors.border,
                    color: scoreColor(components[k] as num),
                  ),
                ),
              ),
              SizedBox(width: 44, child: Text(pct(components[k] as num), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13))),
            ]),
          ),
      ]);
}

String _skillLabel(Json s) {
  final req = proficiencyLabels[s['required']] ?? '';
  final have = s['have'] == null ? '' : ' · you: ${proficiencyLabels[s['have']]}';
  return '${s['name']}${(s['required'] as int) > 1 ? ' ($req+)' : ''}$have';
}

/// Matched / partial / missing skills and unmet mandatory requirements.
class SkillsExplanation extends StatelessWidget {
  const SkillsExplanation({super.key, required this.explanation});
  final Json explanation;
  @override
  Widget build(BuildContext context) {
    List<Json> list(String k) => ((explanation[k] as List?) ?? const []).cast<Json>();
    final unmet = ((explanation['unmetMandatory'] as List?) ?? const []).cast<String>();
    Widget chips(List<Json> items, IconData icon, Color color) => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in items)
            Chip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(icon, size: 16, color: color),
              label: Text(_skillLabel(s) + (s['mandatory'] == true ? ' · required' : '')),
            ),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (unmet.isNotEmpty)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          padding: const EdgeInsets.all(AppSpacing.sm),
          decoration: BoxDecoration(color: AppColors.amber.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Strict requirements not yet met', style: TextStyle(fontWeight: FontWeight.w700)),
            for (final u in unmet) Text('• $u'),
          ]),
        ),
      if (list('matchedSkills').isNotEmpty) ...[
        const Text('Skills you have', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        chips(list('matchedSkills'), Icons.check_circle, AppColors.success),
        const SizedBox(height: AppSpacing.sm),
      ],
      if (list('partialSkills').isNotEmpty) ...[
        const Text('Skills at a lower level than requested', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        chips(list('partialSkills'), Icons.trending_up, AppColors.amber),
        const SizedBox(height: AppSpacing.sm),
      ],
      if (list('missingSkills').isNotEmpty) ...[
        const Text('Skills you would need', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        chips(list('missingSkills'), Icons.school_outlined, AppColors.textMuted),
      ],
    ]);
  }
}

/// Full explanation: score, bars, skills and the plain-language reasons for each component.
class MatchBreakdown extends StatelessWidget {
  const MatchBreakdown({super.key, required this.match, required this.weights, this.showReasons = true});
  final Json match;
  final Json weights;
  final bool showReasons;
  @override
  Widget build(BuildContext context) {
    final explanation = match['explanation'] as Json;
    final reasons = (explanation['reasons'] as Json?) ?? const {};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ComponentBars(components: match['components'] as Json, weights: weights),
      const SizedBox(height: AppSpacing.md),
      SkillsExplanation(explanation: explanation),
      if (showReasons && reasons.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.sm),
        for (final k in componentLabels.keys)
          for (final r in ((reasons[k] as List?) ?? const []).cast<String>())
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('${componentLabels[k]}: $r', style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
            ),
      ],
    ]);
  }
}
