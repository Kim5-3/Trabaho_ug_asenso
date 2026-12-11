import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/file_download.dart';
import '../auth/auth_controller.dart' show apiClientProvider;
import '../profile/profile_controller.dart' show Json;

/// Provider side, on a completed enrollee: upload, replace, open or remove the certificate of completion.
class CompletionCertificateRow extends ConsumerStatefulWidget {
  const CompletionCertificateRow({super.key, required this.enrollment, required this.onChanged});
  final Json enrollment;
  final VoidCallback onChanged;

  @override
  ConsumerState<CompletionCertificateRow> createState() => _CompletionCertificateRowState();
}

class _CompletionCertificateRowState extends ConsumerState<CompletionCertificateRow> {
  bool _busy = false;

  String get _id => widget.enrollment['id'] as String;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png']);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    await _run(() => ref.read(apiClientProvider).upload('/enrollments/$_id/certificate', bytes: bytes, filename: f.name));
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.enrollment;
    final fileId = e['certificate_file_id'] as String?;
    if (_busy) {
      return const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    return Wrap(spacing: 4, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: [
      const Icon(Icons.workspace_premium_outlined, size: 18, color: AppColors.textMuted),
      if (fileId == null) ...[
        const Text('No certificate uploaded', style: TextStyle(color: AppColors.textMuted)),
        TextButton.icon(
          onPressed: _upload,
          icon: const Icon(Icons.upload_file, size: 18),
          label: const Text('Upload certificate'),
        ),
      ] else ...[
        TextButton.icon(
          onPressed: () => downloadFile(context, ref, fileId),
          icon: Icon(fileIcon(e['certificate_type'] as String?), size: 18),
          label: Text(e['certificate_name'] as String? ?? 'Certificate', overflow: TextOverflow.ellipsis),
        ),
        TextButton(onPressed: _upload, child: const Text('Replace')),
        TextButton(
          onPressed: () => _run(() => ref.read(apiClientProvider).delete('/enrollments/$_id/certificate')),
          child: const Text('Remove'),
        ),
      ],
    ]);
  }
}
