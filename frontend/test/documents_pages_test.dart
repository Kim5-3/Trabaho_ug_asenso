import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/livelihood/livelihood_pages.dart';
import 'package:trabaho_ug_asenso/features/profile/profile_page.dart';
import 'package:trabaho_ug_asenso/features/residents/residents_pages.dart';

import 'business_pages_test.dart' show pumpWith;
import 'livelihood_pages_test.dart' show applicantJson, programJson;
import 'profile_page_test.dart' show profileJson;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: utf8Json);

Map<String, dynamic> withCertFile(Map<String, dynamic> j, {bool file = true, String status = 'pending'}) {
  final certs = (j['certifications'] as List).cast<Map>();
  j['certifications'] = [
    <String, dynamic>{
      ...certs.first.cast<String, dynamic>(),
      'verification_status': status,
      'file_id': file ? 'f1' : null,
      'file_name': file ? 'nc2.pdf' : null,
      'file_type': file ? 'application/pdf' : null,
    },
    ...certs.skip(1),
  ];
  return j;
}

Map<String, dynamic> applicationJson({String status = 'under_review', List docs = const []}) => {
      'id': 'a1', 'status': status, 'program_id': 'lp1', 'title': 'Test Starter Kit', 'assistance_type': 'starter_kit',
      'provider_name': 'Test Livelihood Office', 'provider_contact_email': null, 'provider_contact_phone': null,
      'assistance_details': null, 'required_documents': ['Barangay certificate', 'Valid ID'], 'business_idea': null,
      'documents': docs, 'history': [],
    };
const doc1 = {'id': 'd1', 'document_label': 'Barangay certificate', 'file_id': 'f9', 'original_name': 'brgy.pdf',
  'mime_type': 'application/pdf', 'size_bytes': 2048, 'created_at': '2026-12-07T00:00:00Z'};

void main() {
  testWidgets('resident sees the attached certificate copy and can remove it', (tester) async {
    final requests = await pumpWith(tester, role: 'resident', perms: ['profile.manage_own'], location: '/app/profile', routePath: '/app/profile',
        page: (_) => const ProfilePage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents/me/profile') => ok(withCertFile(profileJson())),
              ('DELETE', '/api/residents/me/profile/certifications/c1/file') => ok(withCertFile(profileJson(), file: false)),
              _ => http.Response('{}', 404),
            });
    expect(find.text('nc2.pdf'), findsOneWidget);
    expect(find.text('Replace copy'), findsOneWidget);
    await tester.ensureVisible(find.text('Remove copy'));
    await tester.tap(find.text('Remove copy'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.method == 'DELETE' && r.url.path.endsWith('/c1/file')), isTrue);
    expect(find.text('Attach a copy (PDF, JPG or PNG)'), findsOneWidget);
  });

  testWidgets('PESO checks a certificate: a reason is required when it cannot be verified', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['resident.read_scoped', 'certificates.verify'],
        location: '/app/residents/u1', routePath: '/app/residents/:id', page: (s) => ResidentDetailPage(residentId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents/u1') => ok(withCertFile(profileJson())),
              ('POST', '/api/residents/u1/certifications/c1/decision') => ok(withCertFile(profileJson(), status: 'rejected')),
              _ => http.Response('{}', 404),
            });
    expect(find.text('nc2.pdf'), findsOneWidget);
    expect(find.text('Replace copy'), findsNothing); // staff cannot change a resident's own profile
    await tester.ensureVisible(find.text('Check certificate'));
    await tester.tap(find.text('Check certificate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Result'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Could not be verified').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Tell the resident why'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Reason (shown to the resident)'), 'Name does not match');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final post = requests.lastWhere((r) => r.url.path.endsWith('/decision'));
    expect(jsonDecode(post.body), {'decision': 'rejected', 'note': 'Name does not match'});
  });

  testWidgets('barangay staff without the permission get no "Check certificate"', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: ['resident.read_scoped'],
        location: '/app/residents/u1', routePath: '/app/residents/:id', page: (s) => ResidentDetailPage(residentId: s.pathParameters['id']!),
        handler: (req) => req.url.path == '/api/residents/u1' ? ok(withCertFile(profileJson())) : http.Response('{}', 404));
    expect(find.text('nc2.pdf'), findsOneWidget);
    expect(find.text('Check certificate'), findsNothing);
  });

  testWidgets('livelihood application lists required documents, uploaded ones and allows removal', (tester) async {
    var current = applicationJson(docs: [doc1]);
    final requests = await pumpWith(tester, role: 'resident', perms: ['livelihood.apply'], location: '/app/livelihood/applications/a1',
        routePath: '/app/livelihood/applications/:id', page: (s) => LivelihoodApplicationPage(applicationId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/livelihood/applications/a1') => ok(current),
              ('DELETE', '/api/livelihood/applications/a1/documents/d1') => ok(current = applicationJson()),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Barangay certificate'), findsOneWidget);
    expect(find.text('Valid ID'), findsOneWidget);
    expect(find.text('brgy.pdf'), findsOneWidget);
    expect(find.text('Add another page'), findsOneWidget); // for the uploaded one
    expect(find.text('Upload'), findsOneWidget); // for the missing one
    await tester.ensureVisible(find.byTooltip('Remove'));
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.method == 'DELETE' && r.url.path == '/api/livelihood/applications/a1/documents/d1'), isTrue);
    expect(find.text('brgy.pdf'), findsNothing);
  });

  testWidgets('documents are read-only once the application is decided', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['livelihood.apply'], location: '/app/livelihood/applications/a1',
        routePath: '/app/livelihood/applications/:id', page: (s) => LivelihoodApplicationPage(applicationId: s.pathParameters['id']!),
        handler: (_) => ok(applicationJson(status: 'approved', docs: [doc1])));
    expect(find.text('Documents can no longer be changed for this application.'), findsOneWidget);
    expect(find.text('Upload'), findsNothing);
    expect(find.byTooltip('Remove'), findsNothing);
    expect(find.byTooltip('Download'), findsOneWidget);
  });

  testWidgets('officer opens an applicant\'s documents and sees what is missing', (tester) async {
    await pumpWith(tester, role: 'peso_officer', perms: ['livelihood.manage'], location: '/app/livelihood/programs/lp1/applications',
        routePath: '/app/livelihood/programs/:id/applications', page: (s) => LivelihoodApplicationsPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/livelihood/programs/lp1') => ok(programJson()),
              ('GET', '/api/livelihood/programs/lp1/applications') =>
                ok({'data': [{...applicantJson('under_review'), 'document_count': 1}], 'total': 1, 'slots': 5, 'slots_taken': 1}),
              ('GET', '/api/livelihood/applications/a1') => ok(applicationJson(docs: [doc1])),
              _ => http.Response('{}', 404),
            });
    await tester.tap(find.text('Documents (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Not uploaded yet: Valid ID'), findsOneWidget);
    expect(find.text('brgy.pdf · 2 KB'), findsOneWidget);
  });
}
