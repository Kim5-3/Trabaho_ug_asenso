import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/livelihood/livelihood_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> programJson({String status = 'approved', int? slots = 5, int taken = 1, List<String> targets = const ['fisherfolk'],
        Map<String, dynamic>? mine, bool? targetsMe}) =>
    {
      'id': 'lp1', 'title': 'Test Starter Kit', 'description': 'Test description', 'category_id': 1, 'category_name': 'Test Category',
      'assistance_type': 'starter_kit', 'eligibility': 'Test eligibility', 'required_documents': ['Barangay certificate'],
      'target_beneficiaries': targets, 'application_deadline': null, 'slots': slots, 'slots_taken': taken, 'status': status,
      'provider_id': 'pv1', 'provider_name': 'Test Livelihood Office', 'provider_type': 'lgu_office', 'provider_verification_status': 'verified',
      'provider_contact_email': 'office@example.test', 'provider_contact_phone': null, 'provider_address': null,
      'provider_barangay_name': null, 'provider_municipality': 'Cabadbaran City', 'latitude': null, 'longitude': null,
      'is_public': status == 'approved', 'my_application': mine, 'targets_me': targetsMe, 'data_origin': 'test',
      'application_count': 1, 'new_application_count': 1,
    };

Map<String, dynamic> applicantJson(String status) => {
      'id': 'a1', 'status': status, 'business_idea': 'Dried fish', 'assessment_notes': null, 'assistance_details': null,
      'submitted_at': '2026-12-02T00:00:00Z', 'updated_at': '2026-12-02T00:00:00Z', 'resident_id': 'r1',
      'first_name': 'Test', 'last_name': 'Applicant', 'employment_status': 'fisherfolk', 'barangay_name': 'Test Barangay',
      'email': 'applicant@example.test', 'phone': null,
    };

void main() {
  testWidgets('public search shows programme facts and passes the target-group filter', (tester) async {
    final requests = await pumpWith(tester, role: 'resident', perms: ['livelihood.apply'], location: '/livelihood', routePath: '/livelihood',
        page: (_) => const LivelihoodSearchPage(initialBeneficiary: 'fisherfolk'),
        handler: (req) => switch (req.url.path) {
              '/api/livelihood/programs' => ok({'data': [programJson()], 'total': 1}),
              '/api/reference/program-categories' => ok({'data': []}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Test Starter Kit'), findsOneWidget);
    expect(find.text('Starter kit'), findsWidgets);
    expect(find.text('4 of 5 slots open'), findsOneWidget);
    expect(find.text('Open until further notice'), findsOneWidget);
    expect(requests.firstWhere((r) => r.url.path == '/api/livelihood/programs').url.queryParameters['beneficiary'], 'fisherfolk');
  });

  testWidgets('resident outside the target group is told, and can apply with an idea', (tester) async {
    var applied = false;
    final requests = await pumpWith(tester, role: 'resident', perms: ['livelihood.apply'], location: '/livelihood/lp1', routePath: '/livelihood/:id',
        page: (s) => LivelihoodDetailPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/livelihood/programs/lp1') => ok(programJson(targetsMe: false, mine: applied ? {'id': 'a1', 'status': 'submitted'} : null)),
              ('POST', '/api/livelihood/programs/lp1/apply') => () {
                  applied = true;
                  return http.Response('{"id":"a1"}', 201, headers: utf8Json);
                }(),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('aimed at other groups'), findsOneWidget);
    expect(find.text('•  Barangay certificate'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply now'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Your livelihood or business idea (optional)'), 'Dried fish');
    await tester.tap(find.widgetWithText(FilledButton, 'Submit application'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.url.path.endsWith('/apply')).body), {'businessIdea': 'Dried fish'});
    expect(find.textContaining('Applied · Submitted'), findsOneWidget);
  });

  testWidgets('officer moves an application; rejection requires a reason; slots-full blocks approval', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['livelihood.manage'], location: '/app/livelihood/programs/lp1/applications',
        routePath: '/app/livelihood/programs/:id/applications', page: (s) => LivelihoodApplicationsPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/livelihood/programs/lp1') => ok(programJson(slots: 1, taken: 1)),
              ('GET', '/api/livelihood/programs/lp1/applications') => ok({'data': [applicantJson('under_review')], 'total': 1, 'slots': 1, 'slots_taken': 1}),
              ('PATCH', '/api/livelihood/applications/a1/status') => ok({'id': 'a1'}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Idea: “Dried fish”'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Slots full')).onPressed, isNull);

    await tester.tap(find.text('Not approved'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(find.text('Please give a reason'), findsOneWidget);
    expect(requests.where((r) => r.method == 'PATCH'), isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Move to: Referred to the provider'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Assessment notes (officers only)'), 'Internal check');
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'PATCH').body),
        {'status': 'referred', 'note': null, 'assessmentNotes': 'Internal check'});
  });

  testWidgets('resident application shows assistance and timeline, no withdraw once assisted', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['livelihood.apply'], location: '/app/livelihood/applications/a1',
        routePath: '/app/livelihood/applications/:id', page: (s) => LivelihoodApplicationPage(applicationId: s.pathParameters['id']!),
        handler: (_) => ok({
              'id': 'a1', 'status': 'assistance_received', 'program_id': 'lp1', 'title': 'Test Starter Kit', 'assistance_type': 'starter_kit',
              'provider_name': 'Test Livelihood Office', 'provider_contact_email': null, 'provider_contact_phone': null,
              'assistance_details': 'Test kit released', 'required_documents': [], 'business_idea': null,
              'history': [
                {'from_status': null, 'to_status': 'submitted', 'note': null, 'changed_at': '2026-12-02T00:00:00Z'},
                {'from_status': 'submitted', 'to_status': 'assistance_received', 'note': 'Claim at the office', 'changed_at': '2026-12-04T00:00:00Z'},
              ],
            }));
    expect(find.text('Assistance: Test kit released'), findsOneWidget);
    expect(find.text('Claim at the office'), findsOneWidget);
    expect(find.text('Withdraw application'), findsNothing);
  });
}
