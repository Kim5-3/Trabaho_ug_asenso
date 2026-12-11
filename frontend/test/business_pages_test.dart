import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trabaho_ug_asenso/core/api/api_client.dart';
import 'package:trabaho_ug_asenso/features/auth/auth_controller.dart';
import 'package:trabaho_ug_asenso/features/business/my_business_page.dart';
import 'package:trabaho_ug_asenso/features/business/verification_pages.dart';
import 'package:trabaho_ug_asenso/features/map/map_widgets.dart' show mapTilesEnabledProvider;

Map<String, dynamic> businessJson({String status = 'pending', String? notes}) => {
      'id': 'b1', 'name': 'Test Bakery', 'trade_name': null, 'business_type': 'sole_proprietorship', 'industry': 'Food',
      'registration_number': 'DTI-1', 'description': null, 'contact_email': null, 'contact_phone': null, 'website': null,
      'address': 'Test St', 'barangay_id': 1, 'barangay_name': 'Calamba', 'municipality': 'Cabadbaran City',
      'location_verified': false, 'verification_status': status, 'verification_notes': notes, 'latitude': 9.12, 'longitude': 125.53,
      'data_origin': 'test', 'created_at': '2026-12-01T00:00:00Z', 'updated_at': '2026-12-01T00:00:00Z',
      'documents': [
        {'id': 'd1', 'document_type': 'dti_registration', 'review_status': 'pending', 'file_id': 'f1',
         'original_name': 'permit.pdf', 'mime_type': 'application/pdf', 'size_bytes': 2048, 'created_at': '2026-12-01T00:00:00Z'},
      ],
      'members': [
        {'id': 'u1', 'display_name': 'Owner Person', 'email': 'owner@example.test', 'position': 'Owner', 'is_owner': true},
      ],
    };

Future<List<http.Request>> pumpWith(WidgetTester tester, {required String role, required List<String> perms, required String location,
    required Widget Function(GoRouterState) page, required String routePath, required http.Response Function(http.Request) handler}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final requests = <http.Request>[];
  final api = ApiClient(
    baseUrl: 'http://api.test',
    httpClient: MockClient((req) async {
      requests.add(req);
      if (req.url.path == '/api/auth/refresh') {
        return http.Response(jsonEncode({'accessToken': 't', 'user': {'id': 'u1', 'email': 'x@example.test', 'display_name': 'X',
            'role': role, 'permissions': perms, 'email_verified_at': '2026-01-01'}}), 200);
      }
      if (req.url.path == '/api/health') return http.Response('{"database":{"connected":true}}', 200);
      return handler(req);
    }),
  );
  final router = GoRouter(initialLocation: location, routes: [GoRoute(path: routePath, builder: (_, s) => page(s))]);
  await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(api), mapTilesEnabledProvider.overrideWithValue(false)], child: MaterialApp.router(routerConfig: router)));
  await tester.pumpAndSettle();
  return requests;
}

void main() {
  testWidgets('employer sees rejection reason, details and documents', (tester) async {
    await pumpWith(
      tester,
      role: 'employer',
      perms: ['business.manage_own'],
      location: '/app/business',
      routePath: '/app/business',
      page: (_) => const MyBusinessPage(),
      handler: (req) => switch (req.url.path) {
        '/api/businesses/mine' => http.Response(jsonEncode({'data': [businessJson(status: 'rejected', notes: 'Permit expired')]}), 200),
        '/api/businesses/b1' => http.Response(jsonEncode(businessJson(status: 'rejected', notes: 'Permit expired')), 200),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.textContaining('Not verified: Permit expired'), findsOneWidget);
    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.text('DTI business name registration'), findsOneWidget);
    expect(find.textContaining('not yet verified — not shown on public maps'), findsOneWidget);
    expect(find.text('Upload'), findsOneWidget);
  });

  testWidgets('employer with no business sees registration steps', (tester) async {
    await pumpWith(
      tester,
      role: 'employer',
      perms: ['business.manage_own'],
      location: '/app/business',
      routePath: '/app/business',
      page: (_) => const MyBusinessPage(),
      handler: (req) => http.Response(jsonEncode({'data': []}), 200),
    );
    expect(find.text('Register business'), findsOneWidget);
  });

  testWidgets('PESO verifies a business including its map location', (tester) async {
    final requests = await pumpWith(
      tester,
      role: 'peso_officer',
      perms: ['business.verify'],
      location: '/app/verification/businesses/b1',
      routePath: '/app/verification/businesses/:id',
      page: (s) => BusinessVerificationDetailPage(businessId: s.pathParameters['id']!),
      handler: (req) => switch ((req.method, req.url.path)) {
        ('GET', '/api/businesses/b1') => http.Response(jsonEncode(businessJson()), 200),
        ('POST', '/api/businesses/b1/decision') => http.Response(jsonEncode(businessJson(status: 'verified')), 200),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.text('Account holders'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The map location is also verified'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Verify').last);
    await tester.pumpAndSettle();

    final post = requests.singleWhere((r) => r.method == 'POST' && r.url.path.endsWith('/decision'));
    expect(jsonDecode(post.body), {'decision': 'verified', 'notes': null, 'locationVerified': true});
  });

  testWidgets('PESO must give a reason to reject', (tester) async {
    final requests = await pumpWith(
      tester,
      role: 'peso_officer',
      perms: ['business.verify'],
      location: '/app/verification/businesses/b1',
      routePath: '/app/verification/businesses/:id',
      page: (s) => BusinessVerificationDetailPage(businessId: s.pathParameters['id']!),
      handler: (req) => http.Response(jsonEncode(businessJson()), 200),
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Reject'));
    await tester.pumpAndSettle();
    expect(find.text('Please give a reason'), findsOneWidget);
    expect(requests.where((r) => r.url.path.endsWith('/decision')), isEmpty);
  });
}
