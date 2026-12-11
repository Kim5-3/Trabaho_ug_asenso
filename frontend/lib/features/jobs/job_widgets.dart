import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../shared/labels.dart';
import '../../shared/public_site.dart';
import '../../shared/widgets.dart';
import '../profile/profile_controller.dart' show Json;

final _num = NumberFormat.decimalPattern('en_PH');

const salaryPeriodLabels = {'hourly': 'hour', 'daily': 'day', 'monthly': 'month', 'project': 'project'};

const vacancyStatusLabels = {
  'draft': 'Draft',
  'pending_approval': 'Awaiting approval',
  'approved': 'Published',
  'rejected': 'Needs changes',
  'closed': 'Closed',
  'expired': 'Expired',
};

const applicationStatusLabels = {
  'submitted': 'Submitted',
  'under_review': 'Under review',
  'shortlisted': 'Shortlisted',
  'interview': 'Interview / assessment',
  'hired': 'Hired',
  'not_selected': 'Not selected',
  'withdrawn': 'Withdrawn',
};

String salaryText(Json v) {
  final min = v['salary_min'] as num?, max = v['salary_max'] as num?;
  if (min == null && max == null) return 'Salary not stated';
  final per = salaryPeriodLabels[v['salary_period']] ?? 'month';
  if (min != null && max != null && min != max) return '₱${_num.format(min)} – ₱${_num.format(max)} / $per';
  return '₱${_num.format(max ?? min)} / $per';
}

String deadlineText(String iso) {
  final d = DateTime.parse(iso);
  final today = DateTime.now();
  final days = DateTime(d.year, d.month, d.day).difference(DateTime(today.year, today.month, today.day)).inDays;
  final date = DateFormat('MMM d, yyyy').format(d);
  if (days < 0) return 'Closed $date';
  if (days == 0) return 'Apply by today';
  if (days <= 7) return 'Apply by $date ($days day${days == 1 ? '' : 's'} left)';
  return 'Apply by $date';
}

String locationText(Json v) => [v['barangay_name'], v['municipality']].where((s) => s != null && s.toString().isNotEmpty).join(', ');

Color _statusColor(String? s) => switch (s) {
      'approved' || 'hired' || 'shortlisted' || 'interview' || 'accepted' || 'enrolled' || 'completed' || 'assistance_received' => AppColors.success,
      'rejected' || 'not_selected' || 'dropped' => AppColors.danger,
      'closed' || 'expired' || 'withdrawn' => AppColors.textMuted,
      'draft' => AppColors.navy,
      _ => AppColors.amber,
    };

class LabelChip extends StatelessWidget {
  const LabelChip(this.status, this.labels, {super.key});
  final String? status;
  final Map<String, String> labels;
  @override
  Widget build(BuildContext context) {
    final c = _statusColor(status);
    return StatusBadge(labelOf(labels, status), color: c);
  }
}

String? postedText(Object? iso) {
  if (iso == null) return null;
  final d = DateTime.parse(iso as String).toLocal();
  final days = DateTime.now().difference(d).inDays;
  if (days <= 0) return 'Posted today';
  if (days == 1) return 'Posted yesterday';
  if (days < 7) return 'Posted $days days ago';
  return 'Posted ${DateFormat('MMM d, yyyy').format(d)}';
}

/// Square with the organisation's initials, standing in for a logo (none are collected).
class OrgInitials extends StatelessWidget {
  const OrgInitials(this.name, {super.key, this.size = 48});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) {
    final words = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(w[0])).toList();
    final initials = words.take(2).map((w) => w[0].toUpperCase()).join();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.blueSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFD3E2F0))),
        child: Text(initials.isEmpty ? '•' : initials,
            style: TextStyle(fontFamily: AppFonts.heading, fontWeight: FontWeight.w700, color: AppColors.navy, fontSize: size * 0.34)),
      ),
    );
  }
}

/// A small labelled fact on a card (location, type, pay).
class MetaPill extends StatelessWidget {
  const MetaPill(this.icon, this.text, {super.key, this.color = AppColors.textMuted});
  final IconData icon;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 5),
        Flexible(child: Text(text, style: TextStyle(color: color == AppColors.textMuted ? AppColors.text : color, fontSize: 14))),
      ]);
}

/// Summary card for a vacancy in search results and lists: who, what, where, pay (when stated), skills, dates.
class JobCard extends StatelessWidget {
  const JobCard({super.key, required this.vacancy, required this.onTap, this.trailing});
  final Json vacancy;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final v = vacancy;
    final employer = (v['business_trade_name'] ?? v['business_name'] ?? '') as String;
    final hasPay = v['salary_min'] != null || v['salary_max'] != null;
    final skills = ((v['skills'] as List?) ?? const []).cast<Map>();
    final posted = postedText(v['published_at']);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return HoverLift(
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md + 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                OrgInitials(employer, size: narrow ? 42 : 48),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(v['title'], style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 17.5, fontFamily: AppFonts.heading, height: 1.25)),
                    const SizedBox(height: 3),
                    Row(children: [
                      Flexible(child: Text(employer, style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700))),
                      if (v['business_verification_status'] == 'verified') ...[
                        const SizedBox(width: 5),
                        const Tooltip(message: 'Employer verified by PESO', child: Icon(Icons.verified, size: 16, color: AppColors.blue)),
                      ],
                    ]),
                  ]),
                ),
                ?trailing,
              ]),
              const SizedBox(height: 14),
              Wrap(spacing: 18, runSpacing: 8, children: [
                if (locationText(v).isNotEmpty) MetaPill(Icons.place_outlined, locationText(v)),
                MetaPill(Icons.work_outline, labelOf(employmentTypeLabels, v['employment_type'])),
                if (hasPay) MetaPill(Icons.payments_outlined, salaryText(v), color: AppColors.successText),
              ]),
              if (skills.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final sk in skills.take(5))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                      child: Text('${sk['name']}', style: const TextStyle(fontSize: 13, color: AppColors.text)),
                    ),
                  if (skills.length > 5) Padding(padding: const EdgeInsets.only(top: 4), child: Text('+${skills.length - 5} more', style: const TextStyle(fontSize: 13, color: AppColors.textMuted))),
                ]),
              ],
              const SizedBox(height: 14),
              const Divider(),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: Wrap(spacing: 14, runSpacing: 4, children: [
                    if (posted != null) Text(posted, style: const TextStyle(color: AppColors.textMuted, fontSize: 13.5)),
                    if (v['application_deadline'] != null) Text(deadlineText(v['application_deadline']), style: const TextStyle(color: AppColors.textMuted, fontSize: 13.5)),
                  ]),
                ),
                if (!narrow)
                  const Text('View details', style: TextStyle(color: AppColors.blue, fontWeight: FontWeight.w700)),
                if (!narrow) const Icon(Icons.arrow_forward, size: 18, color: AppColors.blue),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Status history (oldest first) as a vertical timeline.
class StatusTimeline extends StatelessWidget {
  const StatusTimeline({super.key, required this.history, required this.labels});
  final List<Json> history;
  final Map<String, String> labels;

  static final _fmt = DateFormat('MMM d, yyyy · h:mm a');

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Progress', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            for (final (i, h) in history.indexed)
              IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Column(children: [
                    Icon(i == history.length - 1 ? Icons.radio_button_checked : Icons.check_circle,
                        size: 20, color: i == history.length - 1 ? AppColors.teal : AppColors.success),
                    if (i < history.length - 1) Expanded(child: Container(width: 2, color: AppColors.border)),
                  ]),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(labelOf(labels, h['to_status']), style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(_fmt.format(DateTime.parse(h['changed_at']).toLocal()), style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
                        if (h['note'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(h['note'])),
                      ]),
                    ),
                  ),
                ]),
              ),
          ]),
        ),
      );
}

/// Frame for the website pages (jobs, training, livelihood, map): sticky site navigation, the page, the site footer.
class PublicScaffold extends StatelessWidget {
  const PublicScaffold({super.key, required this.child, this.maxWidth = siteMaxWidth});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: const PublicNavBar(),
        endDrawer: const PublicNavDrawer(),
        // The footer sits at the bottom of the window on short pages, and after the content on long ones.
        body: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.xxl),
                  child: Constrained(maxWidth: maxWidth, padding: EdgeInsets.symmetric(horizontal: siteGutter(context)), child: child),
                ),
                const SiteFooter(),
              ]),
            ),
          ),
        ),
      );
}
