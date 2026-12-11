Future<void> saveBytesAsFile(List<int> bytes, String filename, String contentType) async {}

/// Opens the browser print dialog (no-op outside the browser).
void printPage() {}

/// Opens HTML produced by [load] in a new browser tab (no-op outside the browser, apart from running [load]).
Future<void> openHtmlInNewTab(Future<List<int>> Function() load) async {
  await load();
}
