import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Triggers a browser download from bytes fetched with the user's auth token.
Future<void> saveBytesAsFile(List<int> bytes, String filename, String contentType) async {
  final blob = web.Blob([Uint8List.fromList(bytes).toJS].toJS, web.BlobPropertyBag(type: contentType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename
    ..style.display = 'none';
  web.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
}

/// Opens the browser print dialog for the current page.
void printPage() => web.window.print();

/// Opens HTML produced by [load] in a new tab. The tab is opened before the download starts so the browser treats it as
/// part of the click (pop-up blockers); if it was blocked anyway, the page is saved as a file instead.
Future<void> openHtmlInNewTab(Future<List<int>> Function() load) async {
  final tab = web.window.open('', '_blank');
  try {
    final bytes = await load();
    final blob = web.Blob([Uint8List.fromList(bytes).toJS].toJS, web.BlobPropertyBag(type: 'text/html;charset=utf-8'));
    final url = web.URL.createObjectURL(blob);
    if (tab == null) {
      await saveBytesAsFile(bytes, 'report.html', 'text/html;charset=utf-8');
    } else {
      tab.location.href = url;
    }
  } catch (_) {
    tab?.close();
    rethrow;
  }
}
