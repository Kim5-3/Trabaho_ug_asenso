import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_client.dart';
import '../core/file_saver.dart' show saveBytesAsFile;
import '../features/auth/auth_controller.dart' show apiClientProvider;

/// Authorised download of an uploaded file (the server decides who may open it, and records staff access).
Future<void> downloadFile(BuildContext context, WidgetRef ref, String fileId) async {
  try {
    final f = await ref.read(apiClientProvider).download('/files/$fileId/download');
    await saveBytesAsFile(f.bytes, f.filename, f.contentType);
  } on ApiException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// File-type icon for a stored file.
IconData fileIcon(String? mime) => mime == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.image_outlined;
