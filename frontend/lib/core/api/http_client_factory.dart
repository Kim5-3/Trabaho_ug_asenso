// Picks a browser client (sends the httpOnly refresh cookie) on web,
// and a plain client elsewhere (e.g. unit tests on the Dart VM).
export 'http_client_factory_io.dart' if (dart.library.js_interop) 'http_client_factory_web.dart';
