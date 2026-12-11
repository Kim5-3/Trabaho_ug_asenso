import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../auth/auth_controller.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart' show HoverLift;
import '../jobs/job_widgets.dart' show deadlineText, OrgInitials;
import '../map/map_widgets.dart' show PinPickerButton;
import '../profile/profile_controller.dart' show Json;

final livelihoodCategoriesProvider = FutureProvider<List<RefItem>>((ref) async {
  final body = await ref.read(apiClientProvider).get('/reference/program-categories', query: {'domain': 'livelihood'}) as Json;
  return [for (final e in (body['data'] as List).cast<Json>()) RefItem(e['id'] as int, e['name'] as String)];
});

const livelihoodProviderTypeLabels = {
  'lgu_office': 'LGU office',
  'national_agency': 'National government agency',
  'ngo': 'Non-government organisation',
  'cooperative': 'Cooperative',
  'financial_institution': 'Financial institution',
  'other': 'Other',
};

const assistanceTypeLabels = {
  'starter_kit': 'Starter kit',
  'grant': 'Grant',
  'loan': 'Loan',
  'training': 'Skills training',
  'equipment': 'Equipment',
  'market_access': 'Market access',
  'mentoring': 'Mentoring',
  'other': 'Other assistance',
};

const livelihoodStatusLabels = {
  'submitted': 'Submitted',
  'under_review': 'Under review',
  'eligibility_assessment': 'Eligibility assessment',
  'referred': 'Referred to the provider',
  'approved': 'Approved',
  'rejected': 'Not approved',
  'assistance_received': 'Assistance received',
  'completed': 'Completed',
  'withdrawn': 'Withdrawn',
};

/// Officer transitions from each status (mirrors the backend workflow).
const livelihoodNextSteps = <String, List<String>>{
  'submitted': ['under_review', 'rejected'],
  'under_review': ['eligibility_assessment', 'referred', 'approved', 'rejected'],
  'eligibility_assessment': ['referred', 'approved', 'rejected'],
  'referred': ['approved', 'rejected'],
  'approved': ['assistance_received'],
  'assistance_received': ['completed'],
};

const livelihoodWithdrawable = ['submitted', 'under_review', 'eligibility_assessment', 'referred'];

/// Same status codes as the "Who it's for" groups; the resident's employment status.
const beneficiaryLabels = employmentStatusLabels;

String targetsText(Json p) {
  final t = ((p['target_beneficiaries'] as List?) ?? const []).cast<String>();
  return t.isEmpty ? 'Open to all residents' : t.map((x) => labelOf(beneficiaryLabels, x)).join(', ');
}

String slotsLeftText(Json p) {
  final slots = p['slots'] as int?;
  if (slots == null) return 'No fixed number of slots';
  final left = slots - ((p['slots_taken'] as int?) ?? 0);
  return left <= 0 ? 'All $slots slots filled' : '$left of $slots slots open';
}

String livelihoodDeadlineText(Json p) =>
    p['application_deadline'] == null ? 'Open until further notice' : deadlineText(p['application_deadline']);

class _Meta extends StatelessWidget {
  const _Meta(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16, color: AppColors.textMuted),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: const TextStyle(color: AppColors.textMuted, fontSize: 13.5))),
      ]);
}

class LivelihoodCard extends StatelessWidget {
  const LivelihoodCard({super.key, required this.program, required this.onTap, this.trailing});
  final Json program;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = program;
    return HoverLift(
      child: Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md + 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              OrgInitials('${p['provider_name'] ?? ''}', size: MediaQuery.sizeOf(context).width < 600 ? 42 : 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p['title'], style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 17.5, fontFamily: AppFonts.heading, height: 1.25)),
                  const SizedBox(height: 2),
                  Text(p['provider_name'], style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700)),
                ]),
              ),
              ?trailing,
            ]),
            const SizedBox(height: AppSpacing.sm),
            Wrap(spacing: 16, runSpacing: 6, children: [
              _Meta(Icons.volunteer_activism_outlined, labelOf(assistanceTypeLabels, p['assistance_type'])),
              _Meta(Icons.groups_outlined, targetsText(p)),
              _Meta(Icons.event_seat_outlined, slotsLeftText(p)),
              _Meta(Icons.event_outlined, livelihoodDeadlineText(p)),
            ]),
          ]),
        ),
      ),
      ),
    );
  }
}

class LivelihoodDetailBody extends StatelessWidget {
  const LivelihoodDetailBody({super.key, required this.program});
  final Json program;

  @override
  Widget build(BuildContext context) {
    final p = program;
    final docs = ((p['required_documents'] as List?) ?? const []).cast<String>();
    final t = Theme.of(context).textTheme;
    Widget row(String k, String? val) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 170, child: Text(k, style: const TextStyle(color: AppColors.textMuted))),
            Expanded(child: Text((val == null || val.isEmpty) ? '—' : val, style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700))),
          ]),
        );
    final office = [p['provider_address'], p['provider_barangay_name'], p['provider_municipality']]
        .where((s) => s != null && s.toString().isNotEmpty)
        .join(', ');
    final contact = [p['provider_contact_email'], p['provider_contact_phone']].whereType<String>().join(' · ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            row('Provider', '${p['provider_name']} (${labelOf(livelihoodProviderTypeLabels, p['provider_type'])})'),
            row('Assistance', labelOf(assistanceTypeLabels, p['assistance_type'])),
            row('Category', p['category_name']),
            row('Who it is for', targetsText(p)),
            row('Slots', slotsLeftText(p)),
            row('Deadline', livelihoodDeadlineText(p)),
            row('Office', office),
            row('Contact', contact),
          ]),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('About the programme', style: t.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(p['description'] ?? ''),
            const SizedBox(height: AppSpacing.md),
            Text('Eligibility', style: t.titleMedium),
            const SizedBox(height: 4),
            SelectableText(p['eligibility'] ?? ''),
            const SizedBox(height: AppSpacing.md),
            Text('Documents to prepare', style: t.titleMedium),
            const SizedBox(height: 4),
            if (docs.isEmpty) const Text('None listed.') else for (final d in docs) Text('•  $d'),
          ]),
        ),
      ),
    ]);
  }
}

String? _n(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

/// Create or edit a livelihood provider (PESO).
Future<bool?> showLivelihoodProviderForm(BuildContext context, WidgetRef ref, {Json? existing, required Future<void> Function(Json body) onSave}) async {
  final barangays = await ref.read(barangaysProvider.future);
  if (!context.mounted) return null;
  final p = existing ?? const <String, dynamic>{};
  TextEditingController t(String key) => TextEditingController(text: p[key]?.toString() ?? '');
  final name = t('name'), desc = t('description'), email = t('contact_email'), phone = t('contact_phone'), address = t('address');
  final lat = TextEditingController(text: p['latitude']?.toString() ?? '');
  final lng = TextEditingController(text: p['longitude']?.toString() ?? '');
  String type = p['provider_type'] ?? 'lgu_office';
  int? barangayId = p['barangay_id'];
  bool inCity = (p['municipality'] ?? 'Cabadbaran City') == 'Cabadbaran City';
  final municipality = TextEditingController(text: inCity ? '' : p['municipality']);
  String? coord(String? v, double min, double max) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return (lat.text.trim().isEmpty == lng.text.trim().isEmpty) ? null : 'Enter both or neither';
    final d = double.tryParse(s);
    return d == null || d < min || d > max ? 'Must be between $min and $max' : null;
  }

  return FormDialog.show(
    context,
    title: existing == null ? 'Add a livelihood provider' : 'Edit provider',
    onSubmit: () => onSave({
      'name': name.text.trim(),
      'providerType': type,
      'description': _n(desc),
      'contactEmail': _n(email),
      'contactPhone': _n(phone),
      'address': _n(address),
      'barangayId': inCity ? barangayId : null,
      'municipality': inCity ? 'Cabadbaran City' : municipality.text.trim(),
      'latitude': double.tryParse(lat.text.trim()),
      'longitude': double.tryParse(lng.text.trim()),
    }),
    builder: (context, setState) => [
      const Text('Enter only real agencies or organisations you have confirmed. New providers start as "awaiting confirmation".',
          style: TextStyle(color: AppColors.textMuted)),
      formGap,
      TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Agency or organisation name'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      SelectField<String>(label: 'Type', value: type, options: livelihoodProviderTypeLabels, required: true,
          onChanged: (v) => setState(() => type = v ?? type)),
      formGap,
      TextFormField(controller: address, decoration: const InputDecoration(labelText: 'Office address (optional)')),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Office is in Cabadbaran City'), value: inCity,
          onChanged: (v) => setState(() => inCity = v)),
      inCity
          ? SelectField<int>(label: 'Barangay (optional)', value: barangayId, options: {for (final x in barangays) x.id: x.name},
              onChanged: (v) => setState(() => barangayId = v))
          : TextFormField(controller: municipality, decoration: const InputDecoration(labelText: 'City / municipality'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      FieldPair(
        TextFormField(controller: lat, decoration: const InputDecoration(labelText: 'Latitude (optional)'), validator: (v) => coord(v, 4.5, 21.5)),
        TextFormField(controller: lng, decoration: const InputDecoration(labelText: 'Longitude (optional)'), validator: (v) => coord(v, 116, 127)),
      ),
      const SizedBox(height: AppSpacing.sm),
      PinPickerButton(lat: lat, lng: lng, onChanged: () => setState(() {})),
      formGap,
      FieldPair(
        TextFormField(controller: email, decoration: const InputDecoration(labelText: 'Contact e-mail (optional)')),
        TextFormField(controller: phone, decoration: const InputDecoration(labelText: 'Contact phone (optional)')),
      ),
      formGap,
      TextFormField(controller: desc, maxLines: 3, maxLength: 3000, decoration: const InputDecoration(labelText: 'Description (optional)')),
    ],
  );
}

/// Create (with [providers]) or edit (with [existing]) a livelihood programme. [onSave] receives the body and whether to publish.
Future<bool?> showLivelihoodProgramForm(
  BuildContext context,
  WidgetRef ref, {
  Json? existing,
  List<Json> providers = const [],
  required Future<void> Function(Json body, bool publish) onSave,
}) async {
  final categories = await ref.read(livelihoodCategoriesProvider.future);
  if (!context.mounted) return null;
  final p = existing ?? const <String, dynamic>{};
  TextEditingController t(String k) => TextEditingController(text: p[k]?.toString() ?? '');
  final title = t('title'), description = t('description'), eligibility = t('eligibility');
  final slots = TextEditingController(text: p['slots']?.toString() ?? '');
  final docs = TextEditingController(text: ((p['required_documents'] as List?) ?? const []).join('\n'));
  String? providerId = existing == null && providers.length == 1 ? providers.first['id'] : null;
  int? categoryId = p['category_id'];
  String assistance = p['assistance_type'] ?? 'starter_kit';
  String? deadline = p['application_deadline'];
  final targets = <String>{...((p['target_beneficiaries'] as List?) ?? const []).cast<String>()};
  bool publish = false;
  final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
  final verified = {for (final x in providers) x['id']: x['verification_status'] == 'verified'};

  return FormDialog.show(
    context,
    title: existing == null ? 'New livelihood programme' : 'Edit livelihood programme',
    onSubmit: () => onSave({
      if (existing == null) 'providerId': providerId,
      'title': title.text.trim(),
      'description': description.text.trim(),
      'categoryId': categoryId,
      'assistanceType': assistance,
      'eligibility': eligibility.text.trim(),
      'requiredDocuments': docs.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      'targetBeneficiaries': targets.toList(),
      'applicationDeadline': deadline,
      'slots': int.tryParse(slots.text.trim()),
    }, publish),
    builder: (context, setState) => [
      if (existing == null) ...[
        SelectField<String>(
          label: 'Provider',
          value: providerId,
          required: true,
          options: {
            for (final x in providers)
              x['id'] as String: '${x['name']}${x['verification_status'] == 'verified' ? '' : ' (awaiting confirmation)'}',
          },
          onChanged: (x) => setState(() => providerId = x),
        ),
        formGap,
      ],
      TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Programme title'),
          validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      FieldPair(
        SelectField<int>(label: 'Category', value: categoryId, required: true, options: {for (final c in categories) c.id: c.name},
            onChanged: (x) => setState(() => categoryId = x)),
        SelectField<String>(label: 'Type of assistance', value: assistance, required: true, options: assistanceTypeLabels,
            onChanged: (x) => setState(() => assistance = x ?? assistance)),
      ),
      formGap,
      TextFormField(controller: description, maxLines: 5, maxLength: 8000, decoration: const InputDecoration(labelText: 'Description'),
          validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
      TextFormField(controller: eligibility, maxLines: 3, maxLength: 3000, decoration: const InputDecoration(labelText: 'Eligibility'),
          validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
      TextFormField(controller: docs, maxLines: 4, decoration: const InputDecoration(labelText: 'Documents to prepare (one per line, optional)')),
      formGap,
      Text('Who it is for', style: Theme.of(context).textTheme.titleMedium),
      const Text('Leave all unselected if the programme is open to every resident.', style: TextStyle(color: AppColors.textMuted)),
      const SizedBox(height: AppSpacing.sm),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in beneficiaryLabels.entries)
          FilterChip(
            label: Text(e.value),
            selected: targets.contains(e.key),
            onSelected: (x) => setState(() => x ? targets.add(e.key) : targets.remove(e.key)),
          ),
      ]),
      formGap,
      FieldPair(
        TextFormField(controller: slots, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Slots (optional)'),
            validator: (s) => (s ?? '').trim().isEmpty || (int.tryParse(s!.trim()) ?? 0) >= 1 ? null : 'At least 1, or leave blank'),
        DateField(
          label: 'Application deadline (optional)',
          value: deadline,
          firstDate: DateTime.now(),
          lastDate: DateTime.now().add(const Duration(days: 730)),
          onChanged: (x) => setState(() => deadline = x),
          validator: (x) => x != null && x.compareTo(today) < 0 ? 'Cannot be in the past' : null,
        ),
      ),
      if (existing == null || existing['status'] == 'draft')
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Publish now'),
          subtitle: Text(existing == null && providerId != null && verified[providerId] != true
              ? 'Confirm the provider first; until then save as a draft.'
              : 'Leave unchecked to save as a draft.'),
          value: publish,
          onChanged: existing == null && providerId != null && verified[providerId] != true ? null : (x) => setState(() => publish = x ?? false),
        ),
    ],
  );
}
