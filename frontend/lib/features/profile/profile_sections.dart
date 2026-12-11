import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../shared/labels.dart';
import 'profile_controller.dart';

String fmtDate(String? iso) => iso == null ? '' : DateFormat('MMM yyyy').format(DateTime.parse(iso));
final _peso = NumberFormat.currency(locale: 'en_PH', symbol: '₱', decimalDigits: 0);

/// Card with a title, optional action button, and content.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.actionLabel,
    this.actionIcon = Icons.edit_outlined,
    this.onAction,
  });
  final String title;
  final Widget child;
  final String? actionLabel;
  final IconData actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title left, action right; on a narrow screen the action moves under the title instead of overflowing.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                if (onAction != null)
                  TextButton.icon(
                    onPressed: onAction,
                    icon: Icon(actionIcon, size: 18),
                    label: Text(actionLabel ?? 'Edit'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(text, style: const TextStyle(color: AppColors.textMuted)),
  );
}

class _KV extends StatelessWidget {
  const _KV(this.label, this.value);
  final String label;
  final String? value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: LayoutBuilder(
      builder: (context, c) {
        final v = Text(
          (value == null || value!.isEmpty) ? '—' : value!,
          style: const TextStyle(fontWeight: FontWeight.w500),
        );
        final l = Text(label, style: const TextStyle(color: AppColors.textMuted));
        return c.maxWidth < 420
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [l, v])
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 210, child: l),
                  Expanded(child: v),
                ],
              );
      },
    ),
  );
}

class CompletenessCard extends StatelessWidget {
  const CompletenessCard({super.key, required this.profile, this.compact = false, this.onOpen});
  final ResidentProfile profile;
  final bool compact;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final pct = profile.completenessPercent;
    final color = pct >= 80 ? AppColors.success : (pct >= 50 ? AppColors.teal : AppColors.amber);
    final hints = profile.missingHints;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Profile completeness', style: Theme.of(context).textTheme.titleLarge)),
                Text(
                  '$pct%',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Semantics(
              label: 'Profile $pct percent complete',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: pct / 100,
                  minHeight: 10,
                  color: color,
                  backgroundColor: AppColors.border,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (hints.isEmpty)
              const Text('Your profile is complete. Better-filled profiles get more accurate job matches.')
            else ...[
              const Text('A complete profile gives you more accurate job matches. Next steps:'),
              const SizedBox(height: 6),
              for (final h in compact ? hints.take(3) : hints)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.radio_button_unchecked, size: 16, color: AppColors.textMuted),
                      const SizedBox(width: 8),
                      Expanded(child: Text(h)),
                    ],
                  ),
                ),
            ],
            if (onOpen != null) ...[
              const SizedBox(height: AppSpacing.md),
              FilledButton.tonal(onPressed: onOpen, child: const Text('Complete my profile')),
            ],
          ],
        ),
      ),
    );
  }
}

class BasicsSection extends StatelessWidget {
  const BasicsSection({super.key, required this.profile, this.onEdit, this.showPrivate = true});
  final ResidentProfile profile;
  final VoidCallback? onEdit;
  final bool showPrivate;

  @override
  Widget build(BuildContext context) {
    final p = profile.profile;
    final types = ((p['preferred_employment_types'] as List?) ?? const [])
        .map((t) => labelOf(employmentTypeLabels, t))
        .join(', ');
    return SectionCard(
      title: 'Basic information',
      onAction: onEdit,
      child: Column(
        children: [
          _KV('Name', profile.fullName),
          _KV('Headline', p['headline']),
          _KV('Current situation', labelOf(employmentStatusLabels, p['employment_status'])),
          _KV('Highest education', p['education_level_name']),
          _KV('Barangay', p['barangay_name']),
          if (showPrivate) _KV('Street / purok (private)', p['street_address']),
          _KV(
            'Birth date',
            p['birth_date'] == null ? null : DateFormat('MMMM d, yyyy').format(DateTime.parse(p['birth_date'])),
          ),
          _KV('Mobile number', p['phone']),
          _KV('E-mail', p['email']),
          const Divider(height: 24),
          _KV('Preferred location', labelOf(preferredLocationLabels, p['preferred_location'])),
          _KV('Work arrangement', labelOf(workArrangementLabels, p['work_arrangement'])),
          _KV('Employment types', types),
          _KV(
            'Expected minimum salary',
            p['expected_salary_min'] == null ? null : '${_peso.format(p['expected_salary_min'])} / month',
          ),
          _KV('Open to work', p['open_to_work'] == true ? 'Yes' : 'No'),
          _KV('Profile shared with employers I apply to', p['share_profile_with_employers'] == true ? 'Yes' : 'No'),
        ],
      ),
    );
  }
}

class SkillsSection extends StatelessWidget {
  const SkillsSection({super.key, required this.profile, this.onEdit});
  final ResidentProfile profile;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Skills',
    onAction: onEdit,
    actionLabel: 'Edit skills',
    child: profile.skills.isEmpty
        ? const _Empty('No skills added yet.')
        : Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in profile.skills)
                Tooltip(
                  message: s['source'] == 'self_declared'
                      ? 'Self-declared'
                      : 'From ${s['source'].toString().replaceAll('_', ' ')}',
                  child: Chip(
                    avatar: Icon(
                      s['source'] == 'self_declared' ? Icons.person_outline : Icons.verified_outlined,
                      size: 18,
                      color: AppColors.teal,
                    ),
                    label: Text('${s['name']} · ${proficiencyLabels[s['proficiency']]}'),
                  ),
                ),
            ],
          ),
  );
}

class CategoriesSection extends StatelessWidget {
  const CategoriesSection({super.key, required this.profile, this.onEdit});
  final ResidentProfile profile;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Kinds of work I am interested in',
    onAction: onEdit,
    child: profile.preferredCategories.isEmpty
        ? const _Empty('None selected yet.')
        : Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final c in profile.preferredCategories) Chip(label: Text(c['name']))],
          ),
  );
}

/// A list section (education / experience / certifications) with per-row edit and delete.
class EntryListSection extends StatelessWidget {
  const EntryListSection({
    super.key,
    required this.title,
    required this.entries,
    required this.emptyText,
    required this.titleOf,
    required this.subtitleOf,
    this.trailingOf,
    this.onAdd,
    this.onEdit,
    this.onDelete,
  });
  final String title, emptyText;
  final List<Json> entries;
  final String Function(Json) titleOf, subtitleOf;
  final Widget? Function(Json)? trailingOf;
  final VoidCallback? onAdd;
  final void Function(Json)? onEdit, onDelete;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: title,
    onAction: onAdd,
    actionLabel: 'Add',
    actionIcon: Icons.add,
    child: entries.isEmpty
        ? _Empty(emptyText)
        : Column(
            children: [
              for (final e in entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(titleOf(e), style: const TextStyle(fontWeight: FontWeight.w600)),
                  // The badge sits under the text so the row fits on phones.
                  subtitle: trailingOf?.call(e) == null
                      ? Text(subtitleOf(e))
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [Text(subtitleOf(e)), trailingOf!(e)!],
                        ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (onEdit != null)
                        IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => onEdit!(e)),
                      if (onDelete != null)
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => onDelete!(e),
                        ),
                    ],
                  ),
                ),
            ],
          ),
  );
}

String educationSubtitle(Json e) => [
  e['education_level_name'],
  if (e['course'] != null) e['course'],
  [e['year_started'], e['year_ended']].where((y) => y != null).join('–'),
  if (e['is_completed'] == false) 'not completed',
].where((s) => s != null && s.toString().isNotEmpty).join(' · ');

String experienceSubtitle(Json e) {
  final months = (e['months'] as num?)?.toInt() ?? 0;
  final duration = months >= 12 ? '${months ~/ 12} yr ${months % 12} mo' : '$months mo';
  return [
    if (e['employer_name'] != null) e['employer_name'],
    '${fmtDate(e['start_date'])} – ${e['is_current'] == true ? 'Present' : fmtDate(e['end_date'])} ($duration)',
    if (e['category_name'] != null) e['category_name'],
  ].join(' · ');
}

String certificationSubtitle(Json e) => [
  if (e['issuing_body'] != null) e['issuing_body'],
  if (e['issued_date'] != null) 'Issued ${fmtDate(e['issued_date'])}',
  if (e['expiry_date'] != null) 'Expires ${fmtDate(e['expiry_date'])}',
].join(' · ');

Widget verificationChip(Json e) {
  final status = e['verification_status'] as String? ?? 'pending';
  final color = status == 'verified'
      ? AppColors.success
      : (status == 'rejected' ? AppColors.danger : AppColors.textMuted);
  return Padding(
    padding: const EdgeInsets.only(right: 4),
    child: Text(
      labelOf(verificationLabels, status),
      style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w600),
    ),
  );
}
