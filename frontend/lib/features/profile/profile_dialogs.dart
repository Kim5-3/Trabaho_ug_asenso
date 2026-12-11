import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import 'profile_controller.dart';

String? _req(String? v, String label) => (v == null || v.trim().isEmpty) ? '$label is required' : null;
String? _nullIfEmpty(String s) => s.trim().isEmpty ? null : s.trim();
Map<int, String> _refMap(List<RefItem> items) => {for (final i in items) i.id: i.name};

/// Waits for reference lists before opening a form that needs them.
Future<Map<String, List<RefItem>>> _loadRefs(
  WidgetRef ref,
  List<FutureProvider<List<RefItem>>> providers,
  List<String> keys,
) async {
  final lists = await Future.wait(providers.map((p) => ref.read(p.future)));
  return {for (var i = 0; i < keys.length; i++) keys[i]: lists[i]};
}

// ------------------------------------------------------------------ Basic information
Future<void> editBasics(BuildContext context, WidgetRef ref, ResidentProfile current, {String? residentId}) async {
  final refs = await _loadRefs(ref, [barangaysProvider, educationLevelsProvider], ['barangays', 'levels']);
  if (!context.mounted) return;
  final p = current.profile;
  final first = TextEditingController(text: p['first_name']);
  final middle = TextEditingController(text: p['middle_name'] ?? '');
  final last = TextEditingController(text: p['last_name']);
  final suffix = TextEditingController(text: p['suffix'] ?? '');
  final phone = TextEditingController(text: p['phone'] ?? '');
  final street = TextEditingController(text: p['street_address'] ?? '');
  final headline = TextEditingController(text: p['headline'] ?? '');
  final salary = TextEditingController(
    text: p['expected_salary_min'] == null ? '' : (p['expected_salary_min'] as num).round().toString(),
  );
  String? birthDate = p['birth_date'];
  String? sex = p['sex'];
  int? barangayId = p['barangay_id'];
  int? levelId = p['education_level_id'];
  String status = p['employment_status'];
  String location = p['preferred_location'];
  String arrangement = p['work_arrangement'];
  final types = <String>{...((p['preferred_employment_types'] as List?) ?? const []).cast<String>()};
  bool openToWork = p['open_to_work'] ?? true;
  bool share = p['share_profile_with_employers'] ?? true;

  await FormDialog.show(
    context,
    title: 'Edit basic information',
    onSubmit: () => ref.read(profileEditorProvider(residentId).notifier).updateBasics({
      'firstName': first.text.trim(),
      'middleName': _nullIfEmpty(middle.text),
      'lastName': last.text.trim(),
      'suffix': _nullIfEmpty(suffix.text),
      'birthDate': birthDate,
      'sex': sex,
      'phone': _nullIfEmpty(phone.text),
      'barangayId': barangayId,
      'streetAddress': _nullIfEmpty(street.text),
      'employmentStatus': status,
      'educationLevelId': levelId,
      'headline': _nullIfEmpty(headline.text),
      'preferredLocation': location,
      'expectedSalaryMin': salary.text.trim().isEmpty ? null : num.parse(salary.text.trim()),
      'workArrangement': arrangement,
      'preferredEmploymentTypes': types.toList(),
      'openToWork': openToWork,
      'shareProfileWithEmployers': share,
    }),
    builder: (context, setState) => [
      Text('Personal details', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      FieldPair(
        TextFormField(
          controller: first,
          decoration: const InputDecoration(labelText: 'First name'),
          validator: (v) => _req(v, 'First name'),
        ),
        TextFormField(
          controller: middle,
          decoration: const InputDecoration(labelText: 'Middle name (optional)'),
        ),
      ),
      formGap,
      FieldPair(
        TextFormField(
          controller: last,
          decoration: const InputDecoration(labelText: 'Last name'),
          validator: (v) => _req(v, 'Last name'),
        ),
        TextFormField(
          controller: suffix,
          decoration: const InputDecoration(labelText: 'Suffix (optional)', hintText: 'Jr., III'),
        ),
      ),
      formGap,
      FieldPair(
        DateField(
          label: 'Birth date',
          value: birthDate,
          lastDate: DateTime.now(),
          onChanged: (v) => setState(() => birthDate = v),
        ),
        SelectField<String>(
          label: 'Sex (optional)',
          value: sex,
          options: sexLabels,
          onChanged: (v) => setState(() => sex = v),
        ),
      ),
      formGap,
      TextFormField(
        controller: phone,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(labelText: 'Mobile number', hintText: '09171234567'),
        validator: (v) {
          final t = v?.trim() ?? '';
          return t.isEmpty || RegExp(r'^(\+63|0)9\d{9}$').hasMatch(t)
              ? null
              : 'Use a PH mobile number like 09171234567';
        },
      ),
      formGap,
      FieldPair(
        SelectField<int>(
          label: 'Barangay',
          value: barangayId,
          options: _refMap(refs['barangays']!),
          required: true,
          onChanged: (v) => setState(() => barangayId = v),
        ),
        TextFormField(
          controller: street,
          decoration: const InputDecoration(
            labelText: 'Street / purok (optional)',
            helperText: 'Private. Never shown on maps or to employers.',
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      Text('Work and education', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      FieldPair(
        SelectField<String>(
          label: 'Current situation',
          value: status,
          options: employmentStatusLabels,
          required: true,
          onChanged: (v) => setState(() => status = v ?? status),
        ),
        SelectField<int>(
          label: 'Highest educational attainment',
          value: levelId,
          options: _refMap(refs['levels']!),
          onChanged: (v) => setState(() => levelId = v),
        ),
      ),
      formGap,
      TextFormField(
        controller: headline,
        maxLength: 160,
        decoration: const InputDecoration(
          labelText: 'Headline',
          hintText: 'e.g. Experienced cook, skilled in baking and food safety',
          helperText: 'A short sentence about what you can do. Helpful if you have no resume.',
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      Text('Job preferences', style: Theme.of(context).textTheme.titleMedium),
      formGap,
      FieldPair(
        SelectField<String>(
          label: 'Preferred work location',
          value: location,
          options: preferredLocationLabels,
          required: true,
          onChanged: (v) => setState(() => location = v ?? location),
        ),
        SelectField<String>(
          label: 'Work arrangement',
          value: arrangement,
          options: workArrangementLabels,
          required: true,
          onChanged: (v) => setState(() => arrangement = v ?? arrangement),
        ),
      ),
      formGap,
      TextFormField(
        controller: salary,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Expected minimum monthly salary (₱)', hintText: '12000'),
        validator: (v) {
          final t = v?.trim() ?? '';
          if (t.isEmpty) return null;
          final n = num.tryParse(t);
          return n == null || n < 0 ? 'Enter a number, e.g. 12000' : null;
        },
      ),
      formGap,
      const Text('Types of employment you are open to'),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final e in employmentTypeLabels.entries)
            FilterChip(
              label: Text(e.value),
              selected: types.contains(e.key),
              onSelected: (on) => setState(() => on ? types.add(e.key) : types.remove(e.key)),
            ),
        ],
      ),
      formGap,
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Open to work'),
        subtitle: const Text('Show me job recommendations and opportunities'),
        value: openToWork,
        onChanged: (v) => setState(() => openToWork = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Share my profile with employers I apply to'),
        subtitle: const Text('Only employers of vacancies you apply to can see it. Your address is never shared.'),
        value: share,
        onChanged: (v) => setState(() => share = v),
      ),
    ],
  );
}

// ------------------------------------------------------------------ Skills
Future<void> editSkills(BuildContext context, WidgetRef ref, ResidentProfile current, {String? residentId}) async {
  final all = await ref.read(skillsProvider.future);
  if (!context.mounted) return;
  // skillId -> {proficiency, yearsExperience}
  final selected = <int, Json>{
    for (final s in current.skills)
      s['skill_id'] as int: {'proficiency': s['proficiency'], 'yearsExperience': s['years_experience']},
  };
  final names = {for (final s in all) s.id: s.name};

  await FormDialog.show(
    context,
    title: 'Edit skills',
    onSubmit: () => ref.read(profileEditorProvider(residentId).notifier).setSkills([
      for (final e in selected.entries) {'skillId': e.key, ...e.value},
    ]),
    builder: (context, setState) => [
      const Text(
        'Add skills you have, including ones learned informally. Choose how well you can do each.',
        style: TextStyle(color: AppColors.textMuted),
      ),
      formGap,
      Autocomplete<RefItem>(
        displayStringForOption: (o) => o.name,
        optionsBuilder: (v) {
          final q = v.text.toLowerCase().trim();
          return all.where(
            (s) =>
                !selected.containsKey(s.id) &&
                (q.isEmpty || s.name.toLowerCase().contains(q) || (s.group ?? '').toLowerCase().contains(q)),
          );
        },
        onSelected: (o) => setState(() => selected[o.id] = {'proficiency': 2, 'yearsExperience': null}),
        fieldViewBuilder: (context, ctrl, focus, _) => TextField(
          controller: ctrl,
          focusNode: focus,
          decoration: const InputDecoration(labelText: 'Search and add a skill', prefixIcon: Icon(Icons.search)),
          onSubmitted: (_) => ctrl.clear(),
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260, maxWidth: 540),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final o in options)
                    ListTile(
                      dense: true,
                      title: Text(o.name),
                      subtitle: Text(o.group ?? ''),
                      onTap: () => onSelected(o),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      formGap,
      if (selected.isEmpty) const Text('No skills added yet.', style: TextStyle(color: AppColors.textMuted)),
      for (final id in selected.keys.toList())
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Text(names[id] ?? 'Skill #$id', style: const TextStyle(fontWeight: FontWeight.w500)),
              ),
              SizedBox(
                width: 150,
                child: DropdownButtonFormField<int>(
                  initialValue: selected[id]!['proficiency'] as int,
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Level', isDense: true),
                  items: [
                    for (final e in proficiencyLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => selected[id]!['proficiency'] = v ?? 2),
                ),
              ),
              IconButton(
                tooltip: 'Remove skill',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => selected.remove(id)),
              ),
            ],
          ),
        ),
    ],
  );
}

// ------------------------------------------------------------------ Preferred categories
Future<void> editPreferredCategories(
  BuildContext context,
  WidgetRef ref,
  ResidentProfile current, {
  String? residentId,
}) async {
  final all = await ref.read(jobCategoriesProvider.future);
  if (!context.mounted) return;
  final chosen = <int>{for (final c in current.preferredCategories) c['id'] as int};
  await FormDialog.show(
    context,
    title: 'Kinds of work you are interested in',
    onSubmit: () => ref.read(profileEditorProvider(residentId).notifier).setPreferredCategories(chosen.toList()),
    builder: (context, setState) => [
      Text('Choose up to 10. (${chosen.length} selected)', style: const TextStyle(color: AppColors.textMuted)),
      formGap,
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final c in all)
            FilterChip(
              label: Text(c.name),
              selected: chosen.contains(c.id),
              onSelected: (on) => setState(() {
                if (!on) {
                  chosen.remove(c.id);
                } else if (chosen.length < 10) {
                  chosen.add(c.id);
                }
              }),
            ),
        ],
      ),
    ],
  );
}

// ------------------------------------------------------------------ Education
Future<void> editEducation(BuildContext context, WidgetRef ref, [Json? entry, String? residentId]) async {
  final levels = await ref.read(educationLevelsProvider.future);
  if (!context.mounted) return;
  int? levelId = entry?['education_level_id'];
  final school = TextEditingController(text: entry?['school_name'] ?? '');
  final course = TextEditingController(text: entry?['course'] ?? '');
  final start = TextEditingController(text: entry?['year_started']?.toString() ?? '');
  final end = TextEditingController(text: entry?['year_ended']?.toString() ?? '');
  bool completed = entry?['is_completed'] ?? true;

  String? yearValidator(String? v) {
    final t = v?.trim() ?? '';
    if (t.isEmpty) return null;
    final y = int.tryParse(t);
    return y == null || y < 1940 || y > DateTime.now().year + 6 ? 'Enter a valid year' : null;
  }

  await FormDialog.show(
    context,
    title: entry == null ? 'Add education' : 'Edit education',
    onSubmit: () => ref.read(profileEditorProvider(residentId).notifier).saveEntry('education', entry?['id'], {
      'educationLevelId': levelId,
      'schoolName': school.text.trim(),
      'course': _nullIfEmpty(course.text),
      'yearStarted': int.tryParse(start.text.trim()),
      'yearEnded': int.tryParse(end.text.trim()),
      'isCompleted': completed,
    }),
    builder: (context, setState) => [
      SelectField<int>(
        label: 'Level',
        value: levelId,
        options: _refMap(levels),
        required: true,
        onChanged: (v) => setState(() => levelId = v),
      ),
      formGap,
      TextFormField(
        controller: school,
        decoration: const InputDecoration(labelText: 'School / institution'),
        validator: (v) => _req(v, 'School name'),
      ),
      formGap,
      TextFormField(
        controller: course,
        decoration: const InputDecoration(labelText: 'Course / strand / track (optional)'),
      ),
      formGap,
      FieldPair(
        TextFormField(
          controller: start,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Year started'),
          validator: yearValidator,
        ),
        TextFormField(
          controller: end,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Year ended / expected'),
          validator: (v) {
            final base = yearValidator(v);
            if (base != null) return base;
            final s = int.tryParse(start.text.trim()), e = int.tryParse(v?.trim() ?? '');
            return s != null && e != null && e < s ? 'Cannot be before the start year' : null;
          },
        ),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('Completed / graduated'),
        value: completed,
        onChanged: (v) => setState(() => completed = v ?? true),
      ),
    ],
  );
}

// ------------------------------------------------------------------ Work experience
Future<void> editExperience(BuildContext context, WidgetRef ref, [Json? entry, String? residentId]) async {
  final categories = await ref.read(jobCategoriesProvider.future);
  if (!context.mounted) return;
  final title = TextEditingController(text: entry?['job_title'] ?? '');
  final employer = TextEditingController(text: entry?['employer_name'] ?? '');
  final desc = TextEditingController(text: entry?['description'] ?? '');
  int? categoryId = entry?['category_id'];
  String? startDate = entry?['start_date'];
  String? endDate = entry?['end_date'];
  bool current = entry?['is_current'] ?? false;

  await FormDialog.show(
    context,
    title: entry == null ? 'Add work experience' : 'Edit work experience',
    onSubmit: () => ref.read(profileEditorProvider(residentId).notifier).saveEntry('experience', entry?['id'], {
      'jobTitle': title.text.trim(),
      'employerName': _nullIfEmpty(employer.text),
      'categoryId': categoryId,
      'startDate': startDate,
      'endDate': current ? null : endDate,
      'isCurrent': current,
      'description': _nullIfEmpty(desc.text),
    }),
    builder: (context, setState) => [
      const Text(
        'Informal work counts too — farming, helping in a family business, part-time or seasonal work.',
        style: TextStyle(color: AppColors.textMuted),
      ),
      formGap,
      TextFormField(
        controller: title,
        decoration: const InputDecoration(labelText: 'Job title / type of work'),
        validator: (v) => _req(v, 'Job title'),
      ),
      formGap,
      FieldPair(
        TextFormField(
          controller: employer,
          decoration: const InputDecoration(labelText: 'Employer / place (optional)'),
        ),
        SelectField<int>(
          label: 'Category (optional)',
          value: categoryId,
          options: _refMap(categories),
          onChanged: (v) => setState(() => categoryId = v),
        ),
      ),
      formGap,
      FieldPair(
        DateField(
          label: 'Start date',
          value: startDate,
          required: true,
          lastDate: DateTime.now(),
          onChanged: (v) => setState(() => startDate = v),
        ),
        current
            ? const InputDecorator(
                decoration: InputDecoration(labelText: 'End date'),
                child: Text('Present'),
              )
            : DateField(
                label: 'End date',
                value: endDate,
                required: true,
                lastDate: DateTime.now(),
                onChanged: (v) => setState(() => endDate = v),
                validator: (v) => v != null && startDate != null && v.compareTo(startDate!) < 0
                    ? 'Cannot be before the start date'
                    : null,
              ),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('I currently do this work'),
        value: current,
        onChanged: (v) => setState(() => current = v ?? false),
      ),
      TextFormField(
        controller: desc,
        maxLines: 3,
        maxLength: 2000,
        decoration: const InputDecoration(labelText: 'What did you do? (optional)'),
      ),
    ],
  );
}

// ------------------------------------------------------------------ Certifications
Future<void> editCertification(BuildContext context, WidgetRef ref, [Json? entry, String? residentId]) async {
  final name = TextEditingController(text: entry?['name'] ?? '');
  final body = TextEditingController(text: entry?['issuing_body'] ?? '');
  final number = TextEditingController(text: entry?['credential_number'] ?? '');
  String? issued = entry?['issued_date'];
  String? expiry = entry?['expiry_date'];

  await FormDialog.show(
    context,
    title: entry == null ? 'Add certification' : 'Edit certification',
    onSubmit: () => ref.read(profileEditorProvider(residentId).notifier).saveEntry('certifications', entry?['id'], {
      'name': name.text.trim(),
      'issuingBody': _nullIfEmpty(body.text),
      'credentialNumber': _nullIfEmpty(number.text),
      'issuedDate': issued,
      'expiryDate': expiry,
    }),
    builder: (context, setState) => [
      const Text(
        'Certificates are shown as "not yet verified" until checked by authorised personnel. Editing one resets its verification.',
        style: TextStyle(color: AppColors.textMuted),
      ),
      formGap,
      TextFormField(
        controller: name,
        decoration: const InputDecoration(labelText: 'Certificate name', hintText: 'e.g. Cookery NC II'),
        validator: (v) => _req(v, 'Certificate name'),
      ),
      formGap,
      FieldPair(
        TextFormField(
          controller: body,
          decoration: const InputDecoration(labelText: 'Issued by (optional)'),
        ),
        TextFormField(
          controller: number,
          decoration: const InputDecoration(labelText: 'Certificate number (optional)'),
        ),
      ),
      formGap,
      FieldPair(
        DateField(
          label: 'Date issued',
          value: issued,
          lastDate: DateTime.now(),
          onChanged: (v) => setState(() => issued = v),
        ),
        DateField(
          label: 'Expiry date',
          value: expiry,
          onChanged: (v) => setState(() => expiry = v),
          validator: (v) =>
              v != null && issued != null && v.compareTo(issued!) < 0 ? 'Cannot be before the issue date' : null,
        ),
      ),
    ],
  );
}
