import 'package:flutter_test/flutter_test.dart';
import 'package:trabaho_ug_asenso/core/api/api_client.dart';
import 'package:trabaho_ug_asenso/features/auth/session.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('providers retry only network failures, at most twice', () {
    final network = ApiException(0, 'NETWORK', 'offline');
    expect(providerRetry(0, network), const Duration(seconds: 1));
    expect(providerRetry(1, network), const Duration(seconds: 2));
    expect(providerRetry(2, network), isNull);
    expect(providerRetry(0, ApiException(404, 'NOT_FOUND', 'nope')), isNull);
    expect(providerRetry(0, StateError('bug')), isNull);
  });

  group('SessionUser', () {
    test('parses API session and permission checks', () {
      final u = SessionUser.fromJson({
        'id': 'u1',
        'email': 'a@b.test',
        'display_name': 'Ana Cruz',
        'role': 'resident',
        'permissions': ['jobs.apply'],
        'email_verified_at': null,
      });
      expect(u.can('jobs.apply'), isTrue);
      expect(u.can('jobs.approve'), isFalse);
      expect(u.emailVerified, isFalse);
      expect(u.roleLabel, 'Resident / Jobseeker');
    });
  });

  group('ApiClient', () {
    test('maps API validation errors to field errors', () async {
      final client = ApiClient(
        baseUrl: 'http://api.test',
        httpClient: MockClient((_) async => http.Response(
              '{"error":{"code":"BAD_REQUEST","message":"Some fields are invalid","details":[{"path":"email","message":"Enter a valid e-mail address"}]}}',
              400,
            )),
      );
      await expectLater(
        client.post('/auth/register', {}),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 400)
            .having((e) => e.fieldErrors['email'], 'email error', 'Enter a valid e-mail address')),
      );
    });

    test('refreshes once on 401 and retries the request with the new token', () async {
      var calls = 0;
      final client = ApiClient(
        baseUrl: 'http://api.test',
        httpClient: MockClient((req) async {
          calls++;
          if (req.url.path == '/api/auth/refresh') {
            return http.Response('{"accessToken":"new","user":{"id":"u1","email":"a@b.test","display_name":"A","role":"resident","permissions":[]}}', 200);
          }
          if (req.headers['Authorization'] == 'Bearer new') return http.Response('{"ok":true}', 200);
          return http.Response('{"error":{"code":"UNAUTHORIZED","message":"expired"}}', 401);
        }),
      )..accessToken = 'old';
      Map<String, dynamic>? session;
      client.onSessionChanged = (s) => session = s;
      final res = await client.get('/auth/me');
      expect(res, {'ok': true});
      expect(calls, 3);
      expect(session?['accessToken'], 'new');
    });

    test('reports network failures with a friendly message', () async {
      final client = ApiClient(baseUrl: 'http://api.test', httpClient: MockClient((_) => throw Exception('offline')));
      await expectLater(client.get('/health'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NETWORK')));
    });
  });
}
