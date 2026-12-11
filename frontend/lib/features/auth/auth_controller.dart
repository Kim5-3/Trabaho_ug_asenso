import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import 'session.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

final authControllerProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  ApiClient get _api => ref.read(apiClientProvider);

  @override
  AuthState build() {
    _api.onSessionChanged = (session) {
      state = session == null
          ? AuthState.signedOut
          : AuthState(AuthStatus.signedIn, SessionUser.fromJson(session['user'] as Map<String, dynamic>));
    };
    // Try to resume a previous session from the httpOnly refresh cookie.
    Future.microtask(_api.refreshSession);
    return AuthState.unknown;
  }

  Future<void> login(String email, String password) async {
    final body = await _api.post('/auth/login', {'email': email, 'password': password}) as Map<String, dynamic>;
    _api.accessToken = body['accessToken'] as String;
    state = AuthState(AuthStatus.signedIn, SessionUser.fromJson(body['user'] as Map<String, dynamic>));
  }

  /// Returns the API message plus how the verification e-mail went ('sent' / 'skipped_not_configured' / 'failed').
  Future<Map<String, dynamic>> register(Map<String, dynamic> payload) async {
    return await _api.post('/auth/register', payload) as Map<String, dynamic>;
  }

  Future<void> logout() async {
    try {
      await _api.post('/auth/logout');
    } on ApiException {
      // Sign out locally even if the server call fails.
    }
    _api.accessToken = null;
    state = AuthState.signedOut;
  }

  Future<void> reloadUser() async {
    final body = await _api.get('/auth/me') as Map<String, dynamic>;
    state = AuthState(AuthStatus.signedIn, SessionUser.fromJson(body['user'] as Map<String, dynamic>));
  }
}
