import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/file_download.dart';
import '../../shared/form_helpers.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart' show apiClientProvider;
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

/// Statuses in which the resident may still add or remove documents (mirrors the server).
const livelihoodDocumentsEditable = {'submitted', 'under_review', 'eligibility_assessment', 'referred'};
const maxLivelihoodDocuments = 10;

List<Json> _docs(Json a) => ((a['documents'] as List?) ?? const []).cast<Json>();
List<String> _required(Json a) => ((a['required_documents'] as List?) ?? const []).cast<String>();

/// The resident's documents for one livelihood application: each required document with its uploads, plus others.
class ApplicationDocumentsCard extends ConsumerStatefulWidget {
  const ApplicationDocumentsCard({super.key, required this.application, required this.onChanged, this.apiBase});
  final Json application;

  /// API path of the application; defaults to the resident's own (`/livelihood/applications/<id>`). Staff acting for a
  /// staff-managed resident pass `/residents/<residentId>/livelihood-applications/<id>`.
  final String? apiBase;

  /// Called with the updated application after an upload or removal.
  final void Function(Json updated) onChanged;

  @override
  ConsumerState<ApplicationDocumentsCard> createState() => _ApplicationDocumentsCardState();
}

class _ApplicationDocumentsCardState extends ConsumerState<ApplicationDocumentsCard> {
  String? _busyLabel;

  String get _id => widget.application['id'] as String;
  String get _base => widget.apiBase ?? '/livelihood/applications/$_id';
  bool get _editable => livelihoodDocumentsEditable.contains(widget.application['status']);

  Future<void> _upload(String label) async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png']);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    setState(() => _busyLabel = label);
    try {
      final updated = await ref.read(apiClientProvider)
          .upload('$_base/documents', bytes: bytes, filename: f.name, fields: {'label': label}) as Json;
      widget.onChanged(updated);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busyLabel = null);
    }
  }

  Future<void> _remove(Json d) async {
    try {
      final updated = await ref.read(apiClientProvider).delete('$_base/documents/${d['id']}') as Json;
      widget.onChanged(updated);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _other() async {
    final label = TextEditingController();
    String? chosen;
    await FormDialog.show(
      context,
      title: 'Add another document',
      submitLabel: 'Choose file',
      builder: (context, setState) => [
        TextFormField(
          controller: label,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'What is this document?', hintText: 'e.g. Photo of fishing boat'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Say which document this is' : null,
        ),
      ],
      onSubmit: () async => chosen = label.text.trim(),
    );
    if (chosen != null) await _upload(chosen!);
  }

  Widget _docRow(Json d) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(fileIcon(d['mime_type'] as String?)),
        title: Text(d['original_name'] as String, overflow: TextOverflow.ellipsis),
        subtitle: Text('${((d['size_bytes'] as num) / 1024).ceil()} KB'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(tooltip: 'Download', icon: const Icon(Icons.download_outlined),
              onPressed: () => downloadFile(context, ref, d['file_id'] as String)),
          if (_editable)
            IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline), onPressed: () => _remove(d)),
        ]),
      );

  Widget _uploadButton(String label, {bool hasAny = false}) => _busyLabel == label
      ? const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
      : TextButton.icon(
          onPressed: _busyLabel != null ? null : () => _upload(label),
          icon: const Icon(Icons.upload_file, size: 18),
          label: Text(hasAny ? 'Add another page' : 'Upload'),
        );

  @override
  Widget build(BuildContext context) {
    final docs = _docs(widget.application);
    final required = _required(widget.application);
    final others = docs.where((d) => !required.contains(d['document_label'])).toList();
    final full = docs.length >= maxLivelihoodDocuments;
    return SectionCard(
      title: 'Documents',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          _editable
              ? 'Upload clear photos or scans (PDF, JPG or PNG, up to 5 MB each, at most $maxLivelihoodDocuments). '
                  'Only PESO livelihood officers can open them. Bring the originals if PESO asks.'
              : 'Documents can no longer be changed for this application.',
          style: const TextStyle(color: AppColors.textMuted),
        ),
        for (final label in required) ...[
          const SizedBox(height: AppSpacing.sm),
          Builder(builder: (context) {
            final mine = docs.where((d) => d['document_label'] == label).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Icon(mine.isEmpty ? Icons.radio_button_unchecked : Icons.check_circle,
                    size: 18, color: mine.isEmpty ? AppColors.textMuted : AppColors.success),
                Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (_editable && !full) _uploadButton(label, hasAny: mine.isNotEmpty),
              ]),
              for (final d in mine) _docRow(d),
            ]);
          }),
        ],
        if (others.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          const Text('Other documents', style: TextStyle(fontWeight: FontWeight.w600)),
          for (final d in others) ...[Text(d['document_label'] as String), _docRow(d)],
        ],
        if (_editable) ...[
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: full
                ? Text('You reached the limit of $maxLivelihoodDocuments documents. Remove one to add another.',
                    style: const TextStyle(color: AppColors.textMuted))
                : OutlinedButton.icon(
                    onPressed: _busyLabel != null ? null : _other,
                    icon: const Icon(Icons.add),
                    label: const Text('Add another document'),
                  ),
          ),
        ],
      ]),
    );
  }
}

/// Officers: the documents a resident attached to an application, with what is still missing.
Future<void> showApplicationDocumentsDialog(BuildContext context, WidgetRef ref, String applicationId, String residentName) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Documents — $residentName'),
        content: SizedBox(
          width: 520,
          child: FutureBuilder<dynamic>(
            future: ref.read(apiClientProvider).get('/livelihood/applications/$applicationId'),
            builder: (context, snap) {
              if (snap.hasError) return MessageBanner.error(snap.error.toString());
              if (!snap.hasData) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
              final a = snap.data as Json;
              final docs = _docs(a);
              final missing = _required(a).where((r) => !docs.any((d) => d['document_label'] == r)).toList();
              return SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (missing.isNotEmpty) MessageBanner.info('Not uploaded yet: ${missing.join(', ')}'),
                  if (docs.isEmpty)
                    const Padding(padding: EdgeInsets.only(top: 8), child: Text('No documents attached.'))
                  else
                    for (final d in docs)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(fileIcon(d['mime_type'] as String?)),
                        title: Text(d['document_label'] as String),
                        subtitle: Text('${d['original_name']} · ${((d['size_bytes'] as num) / 1024).ceil()} KB'),
                        trailing: IconButton(tooltip: 'Download', icon: const Icon(Icons.download_outlined),
                            onPressed: () => downloadFile(context, ref, d['file_id'] as String)),
                      ),
                  const SizedBox(height: AppSpacing.sm),
                  const Text('Opening a document is recorded in the audit log.', style: TextStyle(color: AppColors.textMuted)),
                ]),
              );
            },
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );
