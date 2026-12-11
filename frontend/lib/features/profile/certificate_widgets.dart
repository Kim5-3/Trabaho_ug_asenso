import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/file_download.dart';
import '../../shared/form_helpers.dart';
import '../auth/auth_controller.dart' show apiClientProvider;
import 'profile_controller.dart';
import 'profile_sections.dart' show verificationChip;

/// Under a certification: its verification status, the attached copy (download), and — where allowed — attach,
/// replace or remove the copy ([editable], through the profile editor for [editorId]) or PESO's decision ([onDecide]).
class CertificateDetails extends ConsumerStatefulWidget {
  const CertificateDetails({super.key, required this.cert, this.editorId, this.editable = false, this.onDecide});
  final Json cert;

  /// Argument of [profileEditorProvider]: null for the signed-in resident, else a staff-managed resident's id.
  final String? editorId;
  final bool editable;
  final VoidCallback? onDecide;

  @override
  ConsumerState<CertificateDetails> createState() => _CertificateDetailsState();
}

class _CertificateDetailsState extends ConsumerState<CertificateDetails> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _attach() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png']);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    await _run(() => ref.read(profileEditorProvider(widget.editorId).notifier)
        .attachCertificateFile(widget.cert['id'] as String, bytes, f.name));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cert;
    final hasFile = c['file_id'] != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      verificationChip(c),
      Wrap(spacing: 4, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (hasFile)
          TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), visualDensity: VisualDensity.compact),
            onPressed: () => downloadFile(context, ref, c['file_id'] as String),
            icon: Icon(fileIcon(c['file_type'] as String?), size: 18),
            label: Text(c['file_name'] as String? ?? 'Copy', overflow: TextOverflow.ellipsis),
          )
        else if (!widget.editable)
          const Text('No copy attached', style: TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
        if (widget.editable && _busy)
          const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
        else if (widget.editable) ...[
          TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: _attach,
            icon: Icon(hasFile ? Icons.sync : Icons.attach_file, size: 18),
            label: Text(hasFile ? 'Replace copy' : 'Attach a copy (PDF, JPG or PNG)'),
          ),
          if (hasFile)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => _run(() =>
                  ref.read(profileEditorProvider(widget.editorId).notifier).removeCertificateFile(c['id'] as String)),
              child: const Text('Remove copy'),
            ),
        ],
        if (widget.onDecide != null)
          TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: widget.onDecide,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Check certificate'),
          ),
      ]),
    ]);
  }
}

/// PESO records whether a certificate was verified (against the original or with the issuer). Returns true if saved.
Future<bool> showCertificateDecisionDialog(BuildContext context, WidgetRef ref, String residentId, Json cert) async {
  String? decision;
  final note = TextEditingController();
  final ok = await FormDialog.show(
    context,
    title: 'Check certificate',
    submitLabel: 'Save',
    builder: (context, setState) => [
      Text('"${cert['name']}"${cert['issuing_body'] != null ? ' — ${cert['issuing_body']}' : ''}',
          style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(cert['file_id'] != null
          ? 'Open the attached copy and compare it with the original or confirm it with the issuer.'
          : 'No copy is attached. Verify only against the original shown to you, or with the issuer.'),
      formGap,
      SelectField<String>(
        label: 'Result',
        value: decision,
        options: const {'verified': 'Verified', 'rejected': 'Could not be verified'},
        required: true,
        onChanged: (v) => setState(() => decision = v),
      ),
      formGap,
      TextFormField(
        controller: note,
        maxLines: 2,
        maxLength: 300,
        decoration: InputDecoration(
          labelText: decision == 'rejected' ? 'Reason (shown to the resident)' : 'Note to the resident (optional)',
        ),
        validator: (v) => decision == 'rejected' && (v ?? '').trim().isEmpty ? 'Tell the resident why' : null,
      ),
    ],
    onSubmit: () async {
      await ref.read(apiClientProvider).post('/residents/$residentId/certifications/${cert['id']}/decision', {
        'decision': decision,
        if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
      });
    },
  );
  return ok == true;
}
