// Browser helpers: save downloaded bytes as a file and print the page; no-ops elsewhere (tests).
export 'file_saver_stub.dart' if (dart.library.js_interop) 'file_saver_web.dart';
