import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/certificates/certificates_page.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> residentCert({String id = 'c1', String status = 'pending', bool copy = true}) => {
      'id': id, 'resident_id': 'r1', 'first_name': 'Ana', 'last_name': 'Reyes', 'barangay_name': 'Test Barangay', 'staff_managed': false,
      'name': 'Bread and Pastry NC II', 'issuing_body': 'TESDA', 'credential_number': '1234', 'issued_date': '2025-05-01',
      'expiry_date': null, 'verification_status': status, 'verified_at': status == 'pending' ? null : '2026-12-05T00:00:00Z',
      'verified_by_name': status == 'pending' ? null : 'Test Officer', 'created_at': '2026-12-01T00:00:00Z',
      'file_id': copy ? 'f1' : null, 'file_name': copy ? 'nc2.pdf' : null, 'file_type': copy ? 'application/pdf' : null,
      'file_uploaded_at': copy ? '2026-12-02T00:00:00Z' : null,
    };

Map<String, dynamic> residentList(List rows) =>
    {'data': rows, 'total': rows.length, 'page': 1, 'pageSize': 20, 'counts': {'pending': 2, 'verified': 5}, 'scope': 'citywide'};

const trainingCert = {
  'id': 'e1', 'resident_id': 'r2', 'first_name': 'Ben', 'last_name': 'Cruz', 'barangay_name': 'Test Barangay',
  'completed_at': '2026-12-03T00:00:00Z', 'program_id': 'tp1', 'program_title': 'Test Bread Course', 'provider_name': 'Test Skills Center',
  'file_id': 'f2', 'file_name': 'completion.pdf', 'file_type': 'application/pdf', 'file_uploaded_at': '2026-12-04T00:00:00Z',
};

Future<List<http.Request>> pumpCerts(WidgetTester tester, {String tab = 'residents', required http.Response Function(http.Request) handler}) =>
    pumpWith(tester, role: 'peso_officer', perms: ['certificates.verify', 'resident.read_scoped'], location: '/p', routePath: '/p',
        page: (_) => CertificatesPage(tab: tab), handler: handler);

void main() {
  testWidgets('queue shows counts and certificates; PESO checks one and the list reloads', (tester) async {
    final requests = await pumpCerts(tester, handler: (req) => switch ((req.method, req.url.path)) {
          ('GET', '/api/certificates/residents') => ok(residentList([residentCert(), residentCert(id: 'c2', copy: false)])),
          ('POST', '/api/residents/r1/certifications/c1/decision') => ok({}),
          _ => http.Response('{}', 404),
        });
    expect(find.text('To check (2)'), findsOneWidget);
    expect(find.text('Verified (5)'), findsOneWidget);
    expect(find.text('Bread and Pastry NC II'), findsNWidgets(2));
    expect(find.textContaining('Issued by TESDA · No. 1234'), findsNWidgets(2));
    expect(find.text('Ana Reyes · Test Barangay'), findsNWidgets(2));
    expect(find.text('Copy attached Dec 2, 2026'), findsOneWidget);
    expect(find.text('No copy attached'), findsOneWidget);
    expect(find.text('Open copy'), findsOneWidget);
    expect(requests.firstWhere((r) => r.url.path == '/api/certificates/residents').url.queryParameters, {'status': 'pending', 'page': '1', 'pageSize': '20'});

    await tester.tap(find.text('Check certificate').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Result'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verified').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.url.path.endsWith('/decision'));
    expect(jsonDecode(post.body), {'decision': 'verified'});
    expect(requests.where((r) => r.url.path == '/api/certificates/residents'), hasLength(2)); // reloaded
  });

  testWidgets('filters: status, search and only-with-copy go to the API', (tester) async {
    final requests = await pumpCerts(tester, handler: (req) => ok(residentList([residentCert(status: 'verified')])));
    await tester.tap(find.text('Verified (5)'));
    await tester.pumpAndSettle();
    expect(find.text('Verified Dec 5, 2026 by Test Officer'), findsOneWidget);
    expect(find.text('Change result'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Resident, certificate or issuer'), 'bread');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Only with an attached copy'));
    await tester.pumpAndSettle();
    expect(requests.last.url.queryParameters, {'status': 'verified', 'q': 'bread', 'withCopy': 'true', 'page': '1', 'pageSize': '20'});
  });

  testWidgets('empty queue says so', (tester) async {
    await pumpCerts(tester, handler: (_) => ok({...residentList([]), 'counts': {}}));
    expect(find.text('No certificates are waiting to be checked.'), findsOneWidget);
    expect(find.text('To check (0)'), findsOneWidget);
  });

  testWidgets('training completion tab lists uploaded certificates', (tester) async {
    final requests = await pumpCerts(tester, tab: 'training',
        handler: (req) => req.url.path == '/api/certificates/training' ? ok({'data': [trainingCert], 'total': 1}) : http.Response('{}', 404));
    expect(find.text('Test Bread Course — Test Skills Center'), findsOneWidget);
    expect(find.textContaining('Ben Cruz · Test Barangay'), findsOneWidget);
    expect(find.textContaining('Completed Dec 3, 2026 · uploaded Dec 4, 2026'), findsOneWidget);
    expect(find.byTooltip('Open certificate'), findsOneWidget);
    expect(requests.where((r) => r.url.path == '/api/certificates/residents'), isEmpty);
  });
}
