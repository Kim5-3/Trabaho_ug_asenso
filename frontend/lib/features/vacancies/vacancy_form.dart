import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../profile/profile_controller.dart' show Json;

/// Create (with [businesses]) or edit (with [existing]) a vacancy. [onSave] receives the body and whether to submit.
Future<bool?> showVacancyForm(
  BuildContext context,
  WidgetRef ref, {
  Json? existing,
  List<Json> businesses = const [],
  required Future<void> Function(Json body, bool submit) onSave,
}) async {
  final refs = await Future.wait([
    ref.read(jobCategoriesProvider.future),
    ref.read(educationLevelsProvider.future),
    ref.read(skillsProvider.future),
    ref.read(barangaysProvider.future),
  ]);
  if (!context.mounted) return null;
  final categories = refs[0], levels = refs[1], allSkills = refs[2], barangays = refs[3];
  final v = existing ?? const <String, dynamic>{};
  TextEditingController t(String k) => TextEditingController(text: v[k]?.toString() ?? '');
  final title = t('title'), description = t('description'), address = t('address');
  final salaryMin = TextEditingController(text: (v['salary_min'] as num?)?.round().toString() ?? '');
  final salaryMax = TextEditingController(text: (v['salary_max'] as num?)?.round().toString() ?? '');
  final openings = TextEditingController(text: '${v['openings'] ?? 1}');
  final expMonths = TextEditingController(text: '${v['min_experience_months'] ?? 0}');
  String? businessId = existing == null && businesses.length == 1 ? businesses.first['id'] : null;
  int? categoryId = v['category_id'];
  int? levelId = v['min_education_level_id'];
  bool eduRequired = v['education_mandatory'] ?? false;
  bool expRequired = v['experience_mandatory'] ?? false;
  String salaryPeriod = v['salary_period'] ?? 'monthly';
  String employmentType = v['employment_type'] ?? 'full_time';
  String arrangement = v['work_arrangement'] ?? 'onsite';
  int? barangayId = v['barangay_id'];
  String? deadline = v['application_deadline'];
  bool submit = false;
  final skills = <int, Json>{
    for (final s in ((v['skills'] as List?) ?? const []).cast<Json>())
      s['skill_id'] as int: {'isMandatory': s['is_mandatory'], 'minProficiency': s['min_proficiency']},
  };
  final skillNames = {for (final s in allSkills) s.id: s.name};
  int? num0(TextEditingController c) => int.tryParse(c.text.trim().replaceAll(',', ''));

  String? salaryValidator(String? s) {
    final txt = (s ?? '').trim();
    if (txt.isEmpty) return null;
    return int.tryParse(txt.replaceAll(',', '')) == null ? 'Enter a whole number' : null;
  }

  return FormDialog.show(
    context,
    title: existing == null ? 'Post a vacancy' : 'Edit vacancy',
    submitLabel: existing == null ? 'Save' : 'Save changes',
    onSubmit: () => onSave({
      if (existing == null) 'businessId': businessId,
      'title': title.text.trim(),
      'description': description.text.trim(),
      'categoryId': categoryId,
      'minEducationLevelId': levelId,
      'educationMandatory': levelId != null && eduRequired,
      'minExperienceMonths': num0(expMonths) ?? 0,
      'experienceMandatory': (num0(expMonths) ?? 0) > 0 && expRequired,
      'salaryMin': num0(salaryMin),
      'salaryMax': num0(salaryMax),
      'salaryPeriod': salaryPeriod,
      'employmentType': employmentType,
      'workArrangement': arrangement,
      'address': address.text.trim().isEmpty ? null : address.text.trim(),
      'barangayId': barangayId,
      'openings': num0(openings) ?? 1,
      'applicationDeadline': deadline,
      'skills': [for (final e in skills.entries) {'skillId': e.key, ...e.value}],
    }, submit),
    builder: (context, setState) => [
      if (existing?['status'] == 'approved')
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.md),
          child: Text('This vacancy is published. Saving changes hides it until PESO approves it again.',
              style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w600)),
        ),
      if (existing == null) ...[
        SelectField<String>(
          label: 'Business',
          value: businessId,
          required: true,
          options: {for (final b in businesses) b['id'] as String: (b['trade_name'] ?? b['name']) as String},
          onChanged: (x) => setState(() => businessId = x),
        ),
        formGap,
      ],
      TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Job title'), validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      FieldPair(
        SelectField<int>(label: 'Category', value: categoryId, required: true, options: {for (final c in categories) c.id: c.name},
            onChanged: (x) => setState(() => categoryId = x)),
        SelectField<String>(label: 'Employment type', value: employmentType, required: true,
            options: Map.fromEntries(employmentTypeLabels.entries.where((e) => e.key != 'self_employment')),
            onChanged: (x) => setState(() => employmentType = x ?? employmentType)),
      ),
      formGap,
      TextFormField(
        controller: description,
        maxLines: 6,
        maxLength: 8000,
        decoration: const InputDecoration(labelText: 'Job description', hintText: 'Duties, schedule, benefits, how applicants will be assessed'),
        validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null,
      ),
      Text('Requirements', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      FieldPair(
        SelectField<int>(label: 'Minimum education', value: levelId, options: {for (final l in levels) l.id: l.name},
            onChanged: (x) => setState(() => levelId = x)),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Education is strictly required'),
          value: eduRequired,
          onChanged: levelId == null ? null : (x) => setState(() => eduRequired = x ?? false),
        ),
      ),
      formGap,
      FieldPair(
        TextFormField(controller: expMonths, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Minimum experience (months)'),
            validator: (s) => int.tryParse((s ?? '').trim()) == null ? 'Enter a number (0 if none)' : null),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Experience is strictly required'),
          value: expRequired,
          onChanged: (x) => setState(() => expRequired = x ?? false),
        ),
      ),
      formGap,
      const Text('Skills — mark the ones that are strictly required. Unmarked skills are preferred.', style: TextStyle(color: AppColors.textMuted)),
      const SizedBox(height: AppSpacing.sm),
      Autocomplete<RefItem>(
        displayStringForOption: (o) => o.name,
        optionsBuilder: (val) {
          final q = val.text.toLowerCase().trim();
          return allSkills.where((s) => !skills.containsKey(s.id) && (q.isEmpty || s.name.toLowerCase().contains(q)));
        },
        onSelected: (o) => setState(() => skills[o.id] = {'isMandatory': false, 'minProficiency': 1}),
        fieldViewBuilder: (context, ctrl, focus, _) => TextField(
          controller: ctrl,
          focusNode: focus,
          decoration: const InputDecoration(labelText: 'Add a required or preferred skill', prefixIcon: Icon(Icons.search)),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final id in skills.keys.toList())
        Row(children: [
          Expanded(child: Text(skillNames[id] ?? 'Skill #$id')),
          SizedBox(
            width: 140,
            child: DropdownButtonFormField<int>(
              initialValue: skills[id]!['minProficiency'] as int,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Min. level', isDense: true),
              items: [for (final e in proficiencyLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (x) => setState(() => skills[id]!['minProficiency'] = x ?? 1),
            ),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Required'),
            selected: skills[id]!['isMandatory'] == true,
            onSelected: (x) => setState(() => skills[id]!['isMandatory'] = x),
          ),
          IconButton(tooltip: 'Remove skill', icon: const Icon(Icons.close), onPressed: () => setState(() => skills.remove(id))),
        ]),
      const SizedBox(height: AppSpacing.lg),
      Text('Pay, place and deadline', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      FieldPair(
        FieldPair(
          TextFormField(controller: salaryMin, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Salary from (₱)'), validator: salaryValidator),
          TextFormField(controller: salaryMax, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Salary to (₱)'),
              validator: (s) {
                final base = salaryValidator(s);
                if (base != null) return base;
                final lo = num0(salaryMin), hi = num0(salaryMax);
                return lo != null && hi != null && hi < lo ? 'Must be at least the minimum' : null;
              }),
        ),
        SelectField<String>(label: 'Per', value: salaryPeriod, required: true,
            options: const {'monthly': 'Month', 'daily': 'Day', 'hourly': 'Hour', 'project': 'Project'},
            onChanged: (x) => setState(() => salaryPeriod = x ?? salaryPeriod)),
      ),
      formGap,
      FieldPair(
        SelectField<String>(label: 'Work arrangement', value: arrangement, required: true,
            options: const {'onsite': 'On-site', 'hybrid': 'Hybrid', 'remote': 'Remote'},
            onChanged: (x) => setState(() => arrangement = x ?? arrangement)),
        TextFormField(controller: openings, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Number of openings'),
            validator: (s) => (int.tryParse((s ?? '').trim()) ?? 0) < 1 ? 'At least 1' : null),
      ),
      formGap,
      FieldPair(
        SelectField<int>(label: 'Workplace barangay', value: barangayId, options: {for (final b in barangays) b.id: b.name},
            onChanged: (x) => setState(() => barangayId = x)),
        TextFormField(controller: address, decoration: const InputDecoration(labelText: 'Workplace address (optional)')),
      ),
      formGap,
      DateField(
        label: 'Application deadline',
        value: deadline,
        required: true,
        firstDate: DateTime.now(),
        lastDate: DateTime.now().add(const Duration(days: 180)),
        onChanged: (x) => setState(() => deadline = x),
        validator: (x) => x != null && x.compareTo(DateFormat('yyyy-MM-dd').format(DateTime.now())) < 0 ? 'Cannot be in the past' : null,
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
