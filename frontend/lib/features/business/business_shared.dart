import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/file_saver.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart' show StatusBadge;
import '../auth/auth_controller.dart';
import '../map/map_widgets.dart' show PinPickerButton;
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

const businessTypeLabels = {
  'sole_proprietorship': 'Sole proprietorship',
  'partnership': 'Partnership',
  'corporation': 'Corporation',
  'cooperative': 'Cooperative',
  'government': 'Government office',
  'ngo': 'Non-government organisation',
  'other': 'Other',
};

const documentTypeLabels = {
  'dti_registration': 'DTI business name registration',
  'sec_registration': 'SEC registration',
  'cda_registration': 'CDA registration (cooperative)',
  'mayors_permit': "Mayor's / business permit",
  'bir_registration': 'BIR registration (Form 2303)',
  'other': 'Other supporting document',
};

const verificationStatusLabels = {
  'pending': 'Awaiting verification',
  'verified': 'Verified',
  'rejected': 'Needs attention',
  'suspended': 'Suspended',
};

Color statusColor(String? status) => switch (status) {
      'verified' => AppColors.success,
      'rejected' => AppColors.danger,
      'suspended' => AppColors.danger,
      _ => AppColors.amber,
    };

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key, this.labels = verificationStatusLabels});
  final String? status;
  final Map<String, String> labels;
  @override
  Widget build(BuildContext context) {
    final c = statusColor(status);
    return StatusBadge(labelOf(labels, status), color: c);
  }
}

class _KV extends StatelessWidget {
  const _KV(this.label, this.value);
  final String label;
  final String? value;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 180, child: Text(label, style: const TextStyle(color: AppColors.textMuted))),
          Expanded(child: Text((value == null || value!.isEmpty) ? '—' : value!, style: const TextStyle(fontWeight: FontWeight.w500))),
        ]),
      );
}

class BusinessDetails extends StatelessWidget {
  const BusinessDetails({super.key, required this.business, this.onEdit});
  final Json business;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final b = business;
    final hasPin = b['latitude'] != null;
    return SectionCard(
      title: 'Business details',
      onAction: onEdit,
      child: Column(children: [
        _KV('Registered name', b['name']),
        _KV('Trade name', b['trade_name']),
        _KV('Type', labelOf(businessTypeLabels, b['business_type'])),
        _KV('Industry', b['industry']),
        _KV('Registration no.', b['registration_number']),
        _KV('Address', [b['address'], b['barangay_name'], b['municipality']].where((s) => s != null).join(', ')),
        _KV('Map location', hasPin
            ? '${(b['latitude'] as num).toStringAsFixed(5)}, ${(b['longitude'] as num).toStringAsFixed(5)}'
                '${b['location_verified'] == true ? ' (verified)' : ' (not yet verified — not shown on public maps)'}'
            : 'Not provided'),
        _KV('Contact e-mail', b['contact_email']),
        _KV('Contact number', b['contact_phone']),
        _KV('Website', b['website']),
        _KV('Description', b['description']),
      ]),
    );
  }
}

/// Uploaded verification documents with authorised download and optional removal.
class DocumentsCard extends ConsumerWidget {
  const DocumentsCard({super.key, required this.documents, this.onUpload, this.onRemove, this.typeLabels = documentTypeLabels});
  final List<Json> documents;
  final Map<String, String> typeLabels;
  final VoidCallback? onUpload;
  final void Function(Json doc)? onRemove;

  Future<void> _download(BuildContext context, WidgetRef ref, Json d) async {
    try {
      final f = await ref.read(apiClientProvider).download('/files/${d['file_id']}/download');
      await saveBytesAsFile(f.bytes, f.filename, f.contentType);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => SectionCard(
        title: 'Verification documents',
        onAction: onUpload,
        actionLabel: 'Upload',
        actionIcon: Icons.upload_file,
        child: documents.isEmpty
            ? const Text('No documents uploaded yet. At least one is required before verification.',
                style: TextStyle(color: AppColors.textMuted))
            : Column(children: [
                for (final d in documents)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(d['mime_type'] == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.image_outlined),
                    title: Text(labelOf(typeLabels, d['document_type'])),
                    // The status sits under the file details so the row fits a phone screen.
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${d['original_name']} · ${((d['size_bytes'] as num) / 1024).ceil()} KB · '
                          '${DateFormat('MMM d, yyyy').format(DateTime.parse(d['created_at']).toLocal())}'),
                      const SizedBox(height: 4),
                      StatusChip(d['review_status']),
                    ]),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(tooltip: 'Download', icon: const Icon(Icons.download_outlined), onPressed: () => _download(context, ref, d)),
                      if (onRemove != null && d['review_status'] == 'pending')
                        IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline), onPressed: () => onRemove!(d)),
                    ]),
                  ),
              ]),
      );
}

/// Create or edit a business. [onSave] receives the request body.
Future<void> showBusinessForm(BuildContext context, WidgetRef ref, {Json? existing, required Future<void> Function(Json body) onSave}) async {
  final barangays = await ref.read(barangaysProvider.future);
  if (!context.mounted) return;
  final b = existing ?? const <String, dynamic>{};
  TextEditingController t(String key) => TextEditingController(text: b[key]?.toString() ?? '');
  final name = t('name'), trade = t('trade_name'), industry = t('industry'), reg = t('registration_number');
  final desc = t('description'), email = t('contact_email'), phone = t('contact_phone'), website = t('website');
  final address = t('address'), position = TextEditingController();
  final lat = TextEditingController(text: b['latitude']?.toString() ?? '');
  final lng = TextEditingController(text: b['longitude']?.toString() ?? '');
  String type = b['business_type'] ?? 'sole_proprietorship';
  int? barangayId = b['barangay_id'];
  bool inCity = (b['municipality'] ?? 'Cabadbaran City') == 'Cabadbaran City';
  final municipality = TextEditingController(text: inCity ? '' : b['municipality']);
  String? n(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  String? coordValidator(String? v, double min, double max) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return (lat.text.trim().isEmpty == lng.text.trim().isEmpty) ? null : 'Enter both or neither';
    final d = double.tryParse(s);
    return d == null || d < min || d > max ? 'Must be between $min and $max' : null;
  }

  await FormDialog.show(
    context,
    title: existing == null ? 'Register your business' : 'Edit business details',
    submitLabel: existing == null ? 'Submit for verification' : 'Save',
    onSubmit: () => onSave({
      'name': name.text.trim(),
      'tradeName': n(trade),
      'businessType': type,
      'industry': n(industry),
      'registrationNumber': n(reg),
      'description': n(desc),
      'contactEmail': n(email),
      'contactPhone': n(phone),
      'website': n(website),
      'address': address.text.trim(),
      'barangayId': inCity ? barangayId : null,
      'municipality': inCity ? 'Cabadbaran City' : municipality.text.trim(),
      if (existing == null) 'position': n(position),
      'latitude': double.tryParse(lat.text.trim()),
      'longitude': double.tryParse(lng.text.trim()),
    }),
    builder: (context, setState) => [
      if (existing?['verification_status'] == 'verified')
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.md),
          child: Text('Changing the name, type, registration number or address will require PESO to verify your business again.',
              style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w600)),
        ),
      TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Registered business name'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
      formGap,
      FieldPair(
        TextFormField(controller: trade, decoration: const InputDecoration(labelText: 'Trade name (optional)')),
        SelectField<String>(label: 'Business type', value: type, options: businessTypeLabels, required: true,
            onChanged: (v) => setState(() => type = v ?? type)),
      ),
      formGap,
      FieldPair(
        TextFormField(controller: industry, decoration: const InputDecoration(labelText: 'Industry (optional)', hintText: 'e.g. Food, Retail')),
        TextFormField(controller: reg, decoration: const InputDecoration(labelText: 'DTI / SEC / CDA number (optional)')),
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
            validator: (v) => coordValidator(v, 4.5, 21.5)),
        TextFormField(controller: lng, decoration: const InputDecoration(labelText: 'Longitude', hintText: 'e.g. 125.53'),
            validator: (v) => coordValidator(v, 116, 127)),
      ),
      const SizedBox(height: AppSpacing.sm),
      PinPickerButton(lat: lat, lng: lng, onChanged: () => setState(() {})),
      formGap,
      FieldPair(
        TextFormField(controller: email, decoration: const InputDecoration(labelText: 'Business e-mail (optional)')),
        TextFormField(controller: phone, decoration: const InputDecoration(labelText: 'Business phone (optional)')),
      ),
      formGap,
      TextFormField(controller: website, decoration: const InputDecoration(labelText: 'Website (optional)', hintText: 'https://')),
      formGap,
      TextFormField(controller: desc, maxLines: 3, maxLength: 3000, decoration: const InputDecoration(labelText: 'About the business (optional)')),
      if (existing == null)
        TextFormField(controller: position, decoration: const InputDecoration(labelText: 'Your position (optional)', hintText: 'Owner, HR officer')),
    ],
  );
}
