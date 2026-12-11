import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../admin/admin_pages.dart' show showSetupLinkDialog;
import '../auth/auth_controller.dart' show apiClientProvider;
import '../auth/privacy_notice.dart';
import '../profile/profile_controller.dart' show Json;

/// How staff obtained the resident's consent to the privacy notice (RA 10173). Stored with the consent.
const consentMethodLabels = {
  'in_person': 'Read or shown to the resident; they agreed in person',
  'paper_form': 'Resident signed the paper consent form (kept by the office)',
};

String? _nullIfEmpty(String s) => s.trim().isEmpty ? null : s.trim();

/// Staff-assisted registration of a resident who cannot register online. Returns the new resident's id.
/// The server checks the staff member's barangays and refuses anything outside them.
Future<String?> showAssistedRegisterDialog(BuildContext context, WidgetRef ref) async {
  final first = TextEditingController(), middle = TextEditingController(), last = TextEditingController();
  final suffix = TextEditingController(), street = TextEditingController();
  final email = TextEditingController(), phone = TextEditingController();
  String? birthDate, sex, consentMethod;
  String? status;
  bool consent = false, possibleDuplicate = false, notDuplicate = false;
  Json? created;

  // Offer only the barangays this staff member works with (the server enforces the same rule).
  final api = ref.read(apiClientProvider);
  final all = await ref.read(barangaysProvider.future);
  final scope = await api.get('/residents/scope') as Json;
  final allowed = (scope['barangayIds'] as List?)?.cast<int>().toSet();
  final barangays = allowed == null ? all : all.where((b) => allowed.contains(b.id)).toList();
  if (!context.mounted) return null;
  if (barangays.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('You have no assigned barangays yet. Ask the system administrator to assign yours.')));
    return null;
  }
  int? barangayId = barangays.length == 1 ? barangays.first.id : null;
  StateSetter? refresh;

  final ok = await FormDialog.show(
    context,
    title: 'Register a resident',
    submitLabel: 'Register',
    builder: (context, setState) {
      refresh = setState;
      return [
        const Text('For residents who cannot register online themselves. Enter only what the resident tells you or shows '
            'you. The profile stays staff-managed until the resident gets online access with their own e-mail.'),
        formGap,
        FieldPair(
          TextFormField(
            controller: first,
            decoration: const InputDecoration(labelText: 'First name'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'First name is required' : null,
          ),
          TextFormField(controller: middle, decoration: const InputDecoration(labelText: 'Middle name (optional)')),
        ),
        formGap,
        FieldPair(
          TextFormField(
            controller: last,
            decoration: const InputDecoration(labelText: 'Last name'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Last name is required' : null,
          ),
          TextFormField(
            controller: suffix,
            decoration: const InputDecoration(labelText: 'Suffix (optional)', hintText: 'Jr., III'),
          ),
        ),
        formGap,
        FieldPair(
          DateField(
            label: 'Birth date (optional)',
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
        FieldPair(
          SelectField<int>(
            label: 'Barangay',
            value: barangayId,
            options: {for (final b in barangays) b.id: b.name},
            required: true,
            onChanged: (v) => setState(() => barangayId = v),
          ),
          TextFormField(
            controller: street,
            decoration: const InputDecoration(labelText: 'Street / purok (optional)', helperText: 'Never shown on maps'),
          ),
        ),
        formGap,
        SelectField<String>(
          label: 'Current situation',
          value: status,
          options: employmentStatusLabels,
          required: true,
          onChanged: (v) => setState(() => status = v),
        ),
        formGap,
        FieldPair(
          TextFormField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Mobile number (optional)', hintText: '09171234567'),
            validator: (v) {
              final t = v?.trim() ?? '';
              return t.isEmpty || RegExp(r'^(\+63|0)9\d{9}$').hasMatch(t) ? null : 'Use a PH mobile number like 09171234567';
            },
          ),
          TextFormField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: "Resident's own e-mail (optional)",
              helperText: 'Only if the resident has one and wants to sign in',
            ),
            validator: (v) {
              final t = v?.trim() ?? '';
              return t.isEmpty || RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t) ? null : 'Enter a valid e-mail address';
            },
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text('Privacy consent (Data Privacy Act of 2012)', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => showPrivacyNotice(context),
            icon: const Icon(Icons.privacy_tip_outlined),
            label: const Text('Open the privacy notice to read with the resident'),
          ),
        ),
        SelectField<String>(
          label: 'How the resident gave consent',
          value: consentMethod,
          options: consentMethodLabels,
          required: true,
          onChanged: (v) => setState(() => consentMethod = v),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: consent,
          onChanged: (v) => setState(() => consent = v ?? false),
          title: const Text('The resident was informed of the privacy notice and agreed to register.'),
        ),
        if (possibleDuplicate) ...[
          formGap,
          MessageBanner.info('A resident with the same name is already registered in this barangay. Search the '
              'registry first. Register anyway only if you are sure this is a different person.'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: notDuplicate,
            onChanged: (v) => setState(() => notDuplicate = v ?? false),
            title: const Text('I checked: this is a different person.'),
          ),
        ],
      ];
    },
    onSubmit: () async {
      if (consentMethod == null || !consent) {
        throw ApiException(422, 'CONSENT', 'Record how the resident gave consent and confirm that they agreed.');
      }
      try {
        created = await api.post('/residents', {
          'firstName': first.text.trim(),
          'middleName': _nullIfEmpty(middle.text),
          'lastName': last.text.trim(),
          'suffix': _nullIfEmpty(suffix.text),
          'birthDate': birthDate,
          'sex': sex,
          'barangayId': barangayId,
          'streetAddress': _nullIfEmpty(street.text),
          'employmentStatus': status,
          'email': _nullIfEmpty(email.text),
          'phone': _nullIfEmpty(phone.text),
          'consentMethod': consentMethod,
          'consentConfirmed': true,
          'allowDuplicate': notDuplicate,
        }) as Json;
      } on ApiException catch (e) {
        if (e.code == 'POSSIBLE_DUPLICATE') refresh?.call(() => possibleDuplicate = true);
        rethrow;
      }
    },
  );
  if (ok != true || created == null || !context.mounted) return null;
  if (created!['setupLink'] != null) {
    await showSetupLinkDialog(context, created!, purpose: 'resident');
  }
  return created!['id'] as String;
}

/// Sets the resident's own e-mail and issues a one-time link to choose a password. Afterwards the resident manages
/// the profile and staff can no longer edit it.
Future<bool> showOnlineAccessDialog(BuildContext context, WidgetRef ref, String residentId, String name) async {
  final email = TextEditingController();
  Json? result;
  final ok = await FormDialog.show(
    context,
    title: 'Give online access',
    submitLabel: 'Issue link',
    builder: (context, setState) => [
      Text('$name will choose their own password with a one-time link and can then sign in, apply and update the '
          'profile themselves. After that, staff can no longer edit this profile.'),
      formGap,
      TextFormField(
        controller: email,
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(labelText: "Resident's own e-mail address"),
        validator: (v) =>
            RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'Enter a valid e-mail address',
      ),
    ],
    onSubmit: () async {
      result = await ref.read(apiClientProvider).post('/residents/$residentId/online-access', {'email': email.text.trim()})
          as Json;
    },
  );
  if (ok != true || result == null || !context.mounted) return false;
  await showSetupLinkDialog(context, result!, purpose: 'resident');
  return true;
}
