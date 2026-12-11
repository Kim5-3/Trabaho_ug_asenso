import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/livelihood/livelihood_pages.dart';
import 'package:trabaho_ug_asenso/features/residents/residents_pages.dart';

import 'assisted_registration_test.dart' show managedJson;
import 'business_pages_test.dart' show pumpWith;
import 'documents_pages_test.dart' show applicationJson, doc1;
import 'livelihood_pages_test.dart' show applicantJson, programJson;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: utf8Json);

const staffPerms = ['resident.read_scoped', 'resident.assist_encode'];
const appRow = {'id': 'a1', 'status': 'under_review', 'title': 'Test Starter Kit', 'provider_name': 'Test Livelihood Office',
  'assistance_type': 'starter_kit', 'program_id': 'lp1', 'submitted_at': '2026-12-07T00:00:00Z', 'updated_at': '2026-12-07T00:00:00Z'};
final openProgram = {
  'id': 'lp1', 'title': 'Test Starter Kit', 'provider_name': 'Test Livelihood Office', 'eligibility': 'Fisherfolk of the city',
  'required_documents': ['Barangay certificate', 'Valid ID'],
};

void main() {
  testWidgets('staff apply for a staff-managed resident after confirming the resident asked', (tester) async {
    final requests = await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents/r1',
        routePath: '/app/residents/:id', page: (s) => ResidentDetailPage(residentId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents/r1') => ok(managedJson()),
              ('GET', '/api/residents/r1/livelihood-applications') => ok({'data': [appRow], 'total': 1}),
              ('GET', '/api/livelihood/programs') => ok({'data': [openProgram], 'total': 1}),
              ('POST', '/api/residents/r1/livelihood-applications') => ok({...applicationJson(status: 'submitted'), 'id': 'a2'}, 201),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Livelihood applications'), findsOneWidget);
    expect(find.text('Test Starter Kit'), findsOneWidget);
    expect(find.text('Under review'), findsOneWidget);

    await tester.ensureVisible(find.text('Apply for a programme'));
    await tester.tap(find.text('Apply for a programme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Programme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Starter Kit — Test Livelihood Office').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Documents to prepare: Barangay certificate, Valid ID'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Business idea or plan (optional)'), 'Sell dried fish');

    // Without the confirmation nothing is sent.
    await tester.tap(find.widgetWithText(FilledButton, 'Submit application'));
    await tester.pumpAndSettle();
    expect(find.text('Tick the confirmation first'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/livelihood-applications')), isEmpty);

    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Submit application'));
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.method == 'POST' && r.url.path == '/api/residents/r1/livelihood-applications');
    expect(jsonDecode(post.body), {'programId': 'lp1', 'businessIdea': 'Sell dried fish'});
  });

  testWidgets('no livelihood section for residents who manage their own profile', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents/r1',
        routePath: '/app/residents/:id', page: (s) => ResidentDetailPage(residentId: s.pathParameters['id']!),
        handler: (req) => req.url.path == '/api/residents/r1' ? ok(managedJson(managed: false)) : http.Response('{}', 404));
    expect(find.text('Livelihood applications'), findsNothing);
    expect(find.text('Apply for a programme'), findsNothing);
  });

  testWidgets("staff keep the application's documents through the resident's path", (tester) async {
    final requests = await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/p', routePath: '/p',
        page: (_) => const LivelihoodApplicationPage(applicationId: 'a1', residentId: 'r1'),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents/r1/livelihood-applications/a1') => ok(applicationJson(docs: [doc1])),
              ('DELETE', '/api/residents/r1/livelihood-applications/a1/documents/d1') => ok(applicationJson()),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('Staff-managed resident: you are keeping this application up to date'), findsOneWidget);
    expect(find.text('Resident record'), findsOneWidget);
    expect(find.text('brgy.pdf'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Remove'));
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE' && r.url.path == '/api/residents/r1/livelihood-applications/a1/documents/d1'), hasLength(1));
    expect(requests.where((r) => r.url.path.startsWith('/api/livelihood/applications')), isEmpty);
  });

  testWidgets('officer sees the Staff-managed tag and is told the resident will not see updates', (tester) async {
    await pumpWith(tester, role: 'peso_officer', perms: ['livelihood.manage'], location: '/app/livelihood/programs/lp1/applications',
        routePath: '/app/livelihood/programs/:id/applications', page: (s) => LivelihoodApplicationsPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/livelihood/programs/lp1') => ok(programJson()),
              ('GET', '/api/livelihood/programs/lp1/applications') =>
                ok({'data': [{...applicantJson('under_review'), 'staff_managed': true, 'email': null}], 'total': 1, 'slots': 5, 'slots_taken': 1}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Staff-managed'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Move to: Eligibility assessment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('has no online access, so they will not see this'), findsOneWidget);
  });
}
