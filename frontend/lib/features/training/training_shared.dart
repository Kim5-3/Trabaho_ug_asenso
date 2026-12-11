import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart' show HoverLift;
import '../jobs/job_widgets.dart' show deadlineText, OrgInitials;
import '../map/map_widgets.dart' show PinPickerButton;
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

const providerTypeLabels = {
  'tvi_private': 'Private training institution (TVI)',
  'tvi_public': 'Public training institution (TVI)',
  'school': 'School',
  'university': 'College / university',
  'government_agency': 'Government agency',
  'ngo': 'Non-government organisation',
  'enterprise_based': 'Enterprise-based training',
  'other': 'Other',
};

const providerDocumentLabels = {
  'tesda_registration': 'TESDA programme registration / accreditation',
  'deped_ched_recognition': 'DepEd / CHED recognition',
  'dti_registration': 'DTI registration',
  'sec_registration': 'SEC registration',
  'cda_registration': 'CDA registration',
  'mayors_permit': "Mayor's / business permit",
  'bir_registration': 'BIR registration',
  'other': 'Other supporting document',
};

const deliveryModeLabels = {'in_person': 'In person', 'online': 'Online', 'blended': 'Blended'};

const enrollmentStatusLabels = {
  'applied': 'Applied',
  'under_review': 'Under review',
  'waitlisted': 'Waiting list',
  'accepted': 'Accepted',
  'rejected': 'Not accepted',
  'enrolled': 'Enrolled',
  'completed': 'Completed',
  'dropped': 'Dropped',
  'withdrawn': 'Withdrawn',
};

/// Provider transitions allowed from each status (mirrors the backend workflow).
const enrollmentNextSteps = <String, List<String>>{
  'applied': ['under_review', 'waitlisted', 'accepted', 'rejected'],
  'under_review': ['waitlisted', 'accepted', 'rejected'],
  'waitlisted': ['accepted', 'rejected'],
  'accepted': ['enrolled', 'dropped'],
  'enrolled': ['completed', 'dropped'],
};

const enrollmentWithdrawable = ['applied', 'under_review', 'waitlisted'];

/// "Number 2 on the waiting list", or null when the enrollment is not waiting.
String? waitlistText(Json e) {
  final n = e['waitlist_position'];
  return e['status'] == 'waitlisted' && n is int ? 'Number $n on the waiting list' : null;
}

final _peso = NumberFormat.decimalPattern('en_PH');
final _date = DateFormat('MMM d, yyyy');

String feeText(Object? fee) {
  final f = num.tryParse('${fee ?? 0}') ?? 0;
  return f == 0 ? 'Free' : '₱${_peso.format(f)}';
}

String scheduleText(Json p) {
  final s = p['start_date'] as String?, e = p['end_date'] as String?;
  final dates = s == null
      ? 'Dates to be announced'
      : e == null || e == s
          ? 'Starts ${_date.format(DateTime.parse(s))}'
          : '${_date.format(DateTime.parse(s))} – ${_date.format(DateTime.parse(e))}';
  final hours = p['duration_hours'] == null ? '' : ' · ${p['duration_hours']} hours';
  return '$dates$hours';
}

String slotsText(Json p) {
  final slots = p['slots'] as int, taken = (p['slots_taken'] as int?) ?? 0;
  final left = slots - taken;
  return left <= 0 ? 'All $slots slots filled' : '$left of $slots slots open';
}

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

/// Summary card for a training programme.
class ProgramCard extends StatelessWidget {
  const ProgramCard({super.key, required this.program, required this.onTap, this.trailing});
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
                  Row(children: [
                    Flexible(child: Text(p['provider_name'], style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700))),
                    if (p['provider_verification_status'] == 'verified') ...[
                      const SizedBox(width: 4),
                      const Tooltip(message: 'Verified training provider', child: Icon(Icons.verified, size: 16, color: AppColors.blue)),
                    ],
                  ]),
                ]),
              ),
              ?trailing,
            ]),
            const SizedBox(height: AppSpacing.sm),
            Wrap(spacing: 16, runSpacing: 6, children: [
              _Meta(Icons.calendar_month_outlined, scheduleText(p)),
              _Meta(Icons.laptop_chromebook_outlined, labelOf(deliveryModeLabels, p['delivery_mode'])),
              _Meta(Icons.payments_outlined, feeText(p['fee'])),
              _Meta(Icons.event_seat_outlined, slotsText(p)),
              _Meta(Icons.event_outlined, deadlineText(p['application_deadline'])),
            ]),
          ]),
        ),
      ),
      ),
    );
  }
}

/// Full programme details (public page, provider and reviewer views).
class ProgramDetailBody extends StatelessWidget {
  const ProgramDetailBody({super.key, required this.program});
  final Json program;

  @override
  Widget build(BuildContext context) {
    final p = program;
    final skills = ((p['skills'] as List?) ?? const []).cast<Json>();
    final t = Theme.of(context).textTheme;
    Widget row(String k, String? val) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 170, child: Text(k, style: const TextStyle(color: AppColors.textMuted))),
            Expanded(child: Text((val == null || val.isEmpty) ? '—' : val, style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700))),
          ]),
        );
    final place = [p['address'], p['barangay_name']].where((s) => s != null && s.toString().isNotEmpty).join(', ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            row('Provider', '${p['provider_name']}${p['provider_verification_status'] == 'verified' ? '  ✓ verified by PESO' : ''}'),
            if (p['provider_accreditation'] != null) row('Accreditation (as declared)', p['provider_accreditation']),
            row('Schedule', scheduleText(p)),
            if (p['schedule_text'] != null) row('Class times', p['schedule_text']),
            row('Delivery', labelOf(deliveryModeLabels, p['delivery_mode'])),
            row('Venue', p['delivery_mode'] == 'online' ? 'Online' : (place.isEmpty ? 'To be announced' : place)),
            row('Fee', feeText(p['fee'])),
            row('Slots', slotsText(p)),
            row('Category', p['category_name']),
            row('Deadline', deadlineText(p['application_deadline'])),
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
          ]),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Who can join and what you will learn', style: t.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            row('Education', p['min_education_level_name'] == null ? 'No minimum stated' : '${p['min_education_level_name']} or higher'),
            row('Eligibility', p['eligibility'] ?? 'No other requirements stated'),
            const SizedBox(height: AppSpacing.sm),
            const Text('Skills taught', style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final s in skills) Chip(label: Text(s['name']))]),
          ]),
        ),
      ),
    ]);
  }
}

/// Institution details card.
class ProviderDetails extends StatelessWidget {
  const ProviderDetails({super.key, required this.provider, this.onEdit});
  final Json provider;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final p = provider;
    final hasPin = p['latitude'] != null;
    Widget kv(String k, String? v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 180, child: Text(k, style: const TextStyle(color: AppColors.textMuted))),
            Expanded(child: Text((v == null || v.isEmpty) ? '—' : v, style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700))),
          ]),
        );
    return SectionCard(
      title: 'Institution details',
      onAction: onEdit,
      child: Column(children: [
        kv('Name', p['name']),
        kv('Type', labelOf(providerTypeLabels, p['provider_type'])),
        kv('Accreditation (declared)', p['accreditation_claim']),
        kv('Address', [p['address'], p['barangay_name'], p['municipality']].where((s) => s != null).join(', ')),
        kv('Map location', hasPin
            ? '${(p['latitude'] as num).toStringAsFixed(5)}, ${(p['longitude'] as num).toStringAsFixed(5)}'
                '${p['location_verified'] == true ? ' (verified)' : ' (not yet verified — not shown on public maps)'}'
            : 'Not provided'),
        kv('Contact e-mail', p['contact_email']),
        kv('Contact number', p['contact_phone']),
        kv('Description', p['description']),
      ]),
    );
  }
}

String? _n(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

String? _coordValidator(String? v, TextEditingController lat, TextEditingController lng, double min, double max) {
  final s = v?.trim() ?? '';
  if (s.isEmpty) return (lat.text.trim().isEmpty == lng.text.trim().isEmpty) ? null : 'Enter both or neither';
  final d = double.tryParse(s);
  return d == null || d < min || d > max ? 'Must be between $min and $max' : null;
}

/// Register or edit a training institution.
Future<bool?> showProviderForm(BuildContext context, WidgetRef ref, {Json? existing, required Future<void> Function(Json body) onSave}) async {
  final barangays = await ref.read(barangaysProvider.future);
  if (!context.mounted) return null;
  final p = existing ?? const <String, dynamic>{};
  TextEditingController t(String key) => TextEditingController(text: p[key]?.toString() ?? '');
  final name = t('name'), accreditation = t('accreditation_claim'), desc = t('description');
  final email = t('contact_email'), phone = t('contact_phone'), address = t('address');
  final lat = TextEditingController(text: p['latitude']?.toString() ?? '');
  final lng = TextEditingController(text: p['longitude']?.toString() ?? '');
  String type = p['provider_type'] ?? 'tvi_private';
  int? barangayId = p['barangay_id'];
  bool inCity = (p['municipality'] ?? 'Cabadbaran City') == 'Cabadbaran City';
  final municipality = TextEditingController(text: inCity ? '' : p['municipality']);

  return FormDialog.show(
    context,
    title: existing == null ? 'Register your training institution' : 'Edit institution details',
    submitLabel: existing == null ? 'Submit for verification' : 'Save',
    onSubmit: () => onSave({
      'name': name.text.trim(),
      'providerType': type,
      'accreditationClaim': _n(accreditation),
      'description': _n(desc),
      'contactEmail': _n(email),
      'contactPhone': _n(phone),
      'address': address.text.trim(),
      'barangayId': inCity ? barangayId : null,
      'municipality': inCity ? 'Cabadbaran City' : municipality.text.trim(),
      'latitude': double.tryParse(lat.text.trim()),
      'longitude': double.tryParse(lng.text.trim()),
    }),
    builder: (context, setState) => [
      if (existing?['verification_status'] == 'verified')
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.md),
          child: Text('Changing the name, type, accreditation or address will require PESO to verify your institution again.',
              style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w600)),
        ),
      TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Institution name'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      SelectField<String>(label: 'Type of institution', value: type, options: providerTypeLabels, required: true,
          onChanged: (v) => setState(() => type = v ?? type)),
      formGap,
      TextFormField(
        controller: accreditation,
        maxLines: 2,
        maxLength: 1000,
        decoration: const InputDecoration(
          labelText: 'Accreditation or registration (optional)',
          hintText: 'e.g. TESDA-registered programmes and registration numbers',
          helperText: 'Shown to the public only after PESO verifies your documents.',
        ),
      ),
      formGap,
      TextFormField(controller: address, decoration: const InputDecoration(labelText: 'Street address'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Located in Cabadbaran City'),
        value: inCity,
        onChanged: (v) => setState(() => inCity = v),
      ),
      inCity
          ? SelectField<int>(label: 'Barangay', value: barangayId, required: true,
              options: {for (final x in barangays) x.id: x.name}, onChanged: (v) => setState(() => barangayId = v))
          : TextFormField(controller: municipality, decoration: const InputDecoration(labelText: 'City / municipality'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      const Text('Map location (optional). Pins are shown on public maps only after PESO verifies them.',
          style: TextStyle(color: AppColors.textMuted)),
      formGap,
      FieldPair(
        TextFormField(controller: lat, decoration: const InputDecoration(labelText: 'Latitude', hintText: 'e.g. 9.12'),
            validator: (v) => _coordValidator(v, lat, lng, 4.5, 21.5)),
        TextFormField(controller: lng, decoration: const InputDecoration(labelText: 'Longitude', hintText: 'e.g. 125.53'),
            validator: (v) => _coordValidator(v, lat, lng, 116, 127)),
      ),
      const SizedBox(height: AppSpacing.sm),
      PinPickerButton(lat: lat, lng: lng, onChanged: () => setState(() {})),
      formGap,
      FieldPair(
        TextFormField(controller: email, decoration: const InputDecoration(labelText: 'Contact e-mail (optional)')),
        TextFormField(controller: phone, decoration: const InputDecoration(labelText: 'Contact phone (optional)')),
      ),
      formGap,
      TextFormField(controller: desc, maxLines: 3, maxLength: 3000, decoration: const InputDecoration(labelText: 'About the institution (optional)')),
    ],
  );
}

/// Create (with [providers]) or edit (with [existing]) a training programme. [onSave] receives the body and whether to submit.
Future<bool?> showProgramForm(
  BuildContext context,
  WidgetRef ref, {
  Json? existing,
  List<Json> providers = const [],
  required Future<void> Function(Json body, bool submit) onSave,
}) async {
  final refs = await Future.wait([
    ref.read(trainingCategoriesProvider.future),
    ref.read(educationLevelsProvider.future),
    ref.read(skillsProvider.future),
    ref.read(barangaysProvider.future),
  ]);
  if (!context.mounted) return null;
  final categories = refs[0], levels = refs[1], allSkills = refs[2], barangays = refs[3];
  final p = existing ?? const <String, dynamic>{};
  TextEditingController t(String k) => TextEditingController(text: p[k]?.toString() ?? '');
  final title = t('title'), description = t('description'), eligibility = t('eligibility');
  final schedule = t('schedule_text'), address = t('address'), hours = t('duration_hours');
  final slots = TextEditingController(text: '${p['slots'] ?? ''}');
  final fee = TextEditingController(text: p['fee'] == null ? '0' : '${num.parse('${p['fee']}').round()}');
  String? providerId = existing == null && providers.length == 1 ? providers.first['id'] : null;
  int? categoryId = p['category_id'];
  int? levelId = p['min_education_level_id'];
  String mode = p['delivery_mode'] ?? 'in_person';
  int? barangayId = p['barangay_id'];
  String? deadline = p['application_deadline'], start = p['start_date'], end = p['end_date'];
  bool submit = false;
  final skills = <int>{for (final s in ((p['skills'] as List?) ?? const []).cast<Json>()) s['skill_id'] as int};
  final skillNames = {for (final s in allSkills) s.id: s.name};
  final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

  return FormDialog.show(
    context,
    title: existing == null ? 'New training programme' : 'Edit training programme',
    submitLabel: existing == null ? 'Save' : 'Save changes',
    onSubmit: () async {
      if (skills.isEmpty) throw ApiException(400, 'NO_SKILLS', 'List at least one skill the programme teaches');
      await onSave({
        if (existing == null) 'providerId': providerId,
        'title': title.text.trim(),
        'description': description.text.trim(),
        'categoryId': categoryId,
        'eligibility': _n(eligibility),
        'minEducationLevelId': levelId,
        'durationHours': int.tryParse(hours.text.trim()),
        'scheduleText': _n(schedule),
        'startDate': start,
        'endDate': end,
        'deliveryMode': mode,
        'address': _n(address),
        'barangayId': barangayId,
        'slots': int.tryParse(slots.text.trim()),
        'fee': num.tryParse(fee.text.trim().replaceAll(',', '')) ?? 0,
        'applicationDeadline': deadline,
        'skills': skills.toList(),
      }, submit);
    },
    builder: (context, setState) => [
      if (existing?['status'] == 'approved')
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.md),
          child: Text('This programme is published. Saving changes hides it until PESO approves it again.',
              style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w600)),
        ),
      if (existing == null) ...[
        SelectField<String>(
          label: 'Institution',
          value: providerId,
          required: true,
          options: {for (final x in providers) x['id'] as String: x['name'] as String},
          onChanged: (x) => setState(() => providerId = x),
        ),
        formGap,
      ],
      TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Programme title', hintText: 'e.g. Bread and Pastry Production NC II'),
          validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      FieldPair(
        SelectField<int>(label: 'Category', value: categoryId, required: true, options: {for (final c in categories) c.id: c.name},
            onChanged: (x) => setState(() => categoryId = x)),
        SelectField<String>(label: 'Delivery', value: mode, required: true, options: deliveryModeLabels,
            onChanged: (x) => setState(() => mode = x ?? mode)),
      ),
      formGap,
      TextFormField(
        controller: description,
        maxLines: 5,
        maxLength: 8000,
        decoration: const InputDecoration(labelText: 'Description', hintText: 'What learners will do, assessment, certificate given, what to bring'),
        validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null,
      ),
      Text('Skills taught', style: Theme.of(context).textTheme.titleMedium),
      const Text('Learners who complete the programme get these skills added to their profile at beginner level.',
          style: TextStyle(color: AppColors.textMuted)),
      const SizedBox(height: AppSpacing.sm),
      Autocomplete<RefItem>(
        displayStringForOption: (o) => o.name,
        optionsBuilder: (val) {
          final q = val.text.toLowerCase().trim();
          return allSkills.where((s) => !skills.contains(s.id) && (q.isEmpty || s.name.toLowerCase().contains(q)));
        },
        onSelected: (o) => setState(() => skills.add(o.id)),
        fieldViewBuilder: (context, ctrl, focus, _) => TextField(
          controller: ctrl,
          focusNode: focus,
          decoration: const InputDecoration(labelText: 'Add a skill', prefixIcon: Icon(Icons.search)),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final id in skills) InputChip(label: Text(skillNames[id] ?? 'Skill #$id'), onDeleted: () => setState(() => skills.remove(id))),
      ]),
      const SizedBox(height: AppSpacing.lg),
      Text('Who can join', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      SelectField<int>(label: 'Minimum education (optional)', value: levelId, options: {for (final l in levels) l.id: l.name},
          onChanged: (x) => setState(() => levelId = x)),
      formGap,
      TextFormField(controller: eligibility, maxLines: 2, decoration: const InputDecoration(labelText: 'Other eligibility (optional)', hintText: 'e.g. 18 years old and above')),
      const SizedBox(height: AppSpacing.lg),
      Text('Schedule, place and slots', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      FieldPair(
        DateField(label: 'Start date (optional)', value: start, onChanged: (x) => setState(() => start = x),
            firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 540)),
            validator: (x) => x != null && deadline != null && x.compareTo(deadline!) < 0 ? 'Must be on or after the deadline' : null),
        DateField(label: 'End date (optional)', value: end, onChanged: (x) => setState(() => end = x),
            firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 900)),
            validator: (x) => x != null && start != null && x.compareTo(start!) < 0 ? 'Cannot be before the start date' : null),
      ),
      formGap,
      FieldPair(
        TextFormField(controller: hours, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Total hours (optional)'),
            validator: (s) => (s ?? '').trim().isEmpty || (int.tryParse(s!.trim()) ?? 0) >= 1 ? null : 'Enter a whole number'),
        TextFormField(controller: schedule, decoration: const InputDecoration(labelText: 'Class times (optional)', hintText: 'e.g. Mon–Fri, 8 AM–5 PM')),
      ),
      formGap,
      if (mode != 'online') ...[
        FieldPair(
          SelectField<int>(label: 'Venue barangay', value: barangayId, options: {for (final b in barangays) b.id: b.name},
              onChanged: (x) => setState(() => barangayId = x)),
          TextFormField(controller: address, decoration: const InputDecoration(labelText: 'Venue address (optional)')),
        ),
        formGap,
      ],
      FieldPair(
        TextFormField(controller: slots, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Number of slots'),
            validator: (s) => (int.tryParse((s ?? '').trim()) ?? 0) < 1 ? 'At least 1' : null),
        TextFormField(controller: fee, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fee (₱, 0 if free)'),
            validator: (s) => num.tryParse((s ?? '').trim().replaceAll(',', '')) == null ? 'Enter an amount' : null),
      ),
      formGap,
      DateField(
        label: 'Application deadline',
        value: deadline,
        required: true,
        firstDate: DateTime.now(),
        lastDate: DateTime.now().add(const Duration(days: 180)),
        onChanged: (x) => setState(() => deadline = x),
        validator: (x) => x != null && x.compareTo(today) < 0 ? 'Cannot be in the past' : null,
      ),
      if (existing == null || existing['status'] == 'draft' || existing['status'] == 'rejected')
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Submit to PESO for approval now'),
          subtitle: const Text('Leave unchecked to save as a draft.'),
          value: submit,
          onChanged: (x) => setState(() => submit = x ?? false),
        ),
    ],
  );
}
