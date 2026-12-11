import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/referrals/referral_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> referralJson({String status = 'open', String? applicationStatus, String referredBy = 'u1'}) => {
      'id': 'rf1', 'reference_no': 'ABCDE23456', 'referral_type': 'job', 'status': status,
      'created_at': '2026-12-01T00:00:00Z', 'updated_at': '2026-12-01T00:00:00Z', 'closed_at': null,
      'vacancy_id': 'v1', 'training_program_id': null, 'livelihood_program_id': null, 'service_location_id': null,
      'target_title': 'Test Cashier', 'target_org': 'Test Biz', 'application_status': applicationStatus, 'application_id': null,
      'reason': 'Has cashier experience', 'slip_note': 'Please interview', 'outcome_notes': null, 'acknowledged_at': null,
      'resident_id': 'r1', 'referred_by': referredBy, 'referred_by_name': 'Test Officer', 'referred_by_role': 'peso_officer',
      'first_name': 'Test', 'middle_name': null, 'last_name': 'Resident', 'suffix': null, 'barangay_id': 1, 'barangay_name': 'Test Barangay',
      'target_address': 'Test St', 'office_hours': null, 'office_contact': null, 'target_deadline': '2026-12-20',
      'resident_email': 'res@example.test', 'resident_phone': null,
    };

void main() {
  testWidgets('staff list shows status counts and switches to closed referrals', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['referrals.create', 'referrals.manage'], location: '/app/referrals',
        routePath: '/app/referrals', page: (_) => const ReferralsPage(),
        handler: (req) => switch (req.url.path) {
              '/api/referrals' => ok({
                  'data': [referralJson()], 'total': 1, 'page': 1, 'pageSize': 50,
                  'counts': {'open': 1, 'in_progress': 2, 'closed_success': 3},
                }),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Active (3)'), findsOneWidget);
    expect(find.text('Closed (3)'), findsOneWidget);
    expect(find.text('Test Resident → Test Cashier — Test Biz'), findsOneWidget);
    expect(find.textContaining('slip ABCDE-23456'), findsOneWidget);
    await tester.tap(find.text('Closed (3)'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.url.path == '/api/referrals').last.url.queryParameters['active'], 'false');
  });

  testWidgets('closing a referral requires a result note; only the referrer or PESO sees the actions', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['referrals.create', 'referrals.manage'], location: '/app/referrals/rf1',
        routePath: '/app/referrals/:id', page: (s) => ReferralDetailPage(referralId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/referrals/rf1') => ok(referralJson(status: 'in_progress', applicationStatus: 'interview')),
              ('POST', '/api/referrals/rf1/status') => ok(referralJson(status: 'closed_success')),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Slip ABCDE-23456'), findsOneWidget);
    expect(find.text('res@example.test'), findsOneWidget);
    expect(find.text('interview'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Close as successful'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(find.text('Describe the result'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/status')), isEmpty);
    await tester.enterText(find.widgetWithText(TextFormField, 'Result (required)'), 'Hired as cashier');
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.method == 'POST' && r.url.path.endsWith('/status')).body),
        {'status': 'closed_success', 'note': 'Hired as cashier'});
  });

  testWidgets('slip shows the reference, name and barangay, and warns when no longer valid', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['jobs.apply'], location: '/app/referrals/rf1/slip', routePath: '/app/referrals/:id/slip',
        page: (s) => ReferralSlipPage(referralId: s.pathParameters['id']!),
        handler: (req) => switch (req.url.path) {
              '/api/referrals/rf1/slip' => ok({
                  'id': 'rf1', 'reference_no': 'ABCDE23456', 'status': 'cancelled', 'status_label': 'Cancelled', 'valid': false,
                  'issued_at': '2026-12-01T00:00:00Z', 'referral_type': 'job', 'type_label': 'Job vacancy',
                  'resident_name': 'Test Resident', 'barangay_name': 'Test Barangay', 'target_title': 'Test Cashier', 'target_org': 'Test Biz',
                  'target_address': 'Test St', 'office_hours': null, 'office_contact': null, 'target_deadline': null,
                  'slip_note': 'Please interview', 'referred_by_name': 'Test Officer', 'referred_by_role': 'peso_officer',
                }),
              _ => http.Response('{}', 404),
            });
    expect(find.text('ABCDE-23456'), findsOneWidget);
    expect(find.text('Test Resident'), findsOneWidget);
    expect(find.text('Test Barangay'), findsOneWidget);
    expect(find.textContaining('no longer active (Cancelled)'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Print'), findsOneWidget);
  });

  testWidgets('public slip check normalises the code and shows initials only', (tester) async {
    final requests = await pumpWith(tester, role: 'resident', perms: [], location: '/verify-referral', routePath: '/verify-referral',
        page: (_) => const VerifyReferralPage(),
        handler: (req) => switch (req.url.path) {
              '/api/referrals/verify/ABCDE23456' => ok({
                  'reference_no': 'ABCDE23456', 'valid': true, 'status_label': 'Open', 'type_label': 'Job vacancy',
                  'issued_on': '2026-12-01T00:00:00Z', 'target_title': 'Test Cashier', 'target_org': 'Test Biz', 'holder_initials': 'T. R.',
                }),
              _ => http.Response('{}', 404),
            });
    await tester.enterText(find.byType(TextField), 'abcde-23456');
    await tester.tap(find.widgetWithText(FilledButton, 'Check'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.url.path == '/api/referrals/verify/ABCDE23456'), isTrue);
    expect(find.text('Genuine and active'), findsOneWidget);
    expect(find.text('T. R.'), findsOneWidget);
  });

  testWidgets('resident acknowledges a referral and is pointed to the listing', (tester) async {
    var acknowledged = false;
    final requests = await pumpWith(tester, role: 'resident', perms: ['jobs.apply'], location: '/app/my-referrals/rf1',
        routePath: '/app/my-referrals/:id', page: (s) => MyReferralDetailPage(referralId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/referrals/mine/rf1') => ok(referralJson(status: acknowledged ? 'acknowledged' : 'open')),
              ('POST', '/api/referrals/mine/rf1/acknowledge') => () {
                  acknowledged = true;
                  return ok(referralJson(status: 'acknowledged'));
                }(),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Has cashier experience'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'I have seen this'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.method == 'POST' && r.url.path.endsWith('/acknowledge')), isTrue);
    expect(find.text('Acknowledged'), findsOneWidget);
    expect(find.textContaining('Go to listing and apply'), findsOneWidget);
  });

  testWidgets('PESO cannot reject an outcome without a reason', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['outcomes.manage'], location: '/app/outcomes', routePath: '/app/outcomes',
        page: (_) => const OutcomesPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/outcomes') => ok({
                  'data': [
                    {
                      'id': 'o1', 'outcome_type': 'hired', 'review_status': 'pending', 'position_title': 'Sales clerk', 'start_date': null,
                      'notes': null, 'review_note': null, 'created_at': '2026-12-01T00:00:00Z', 'confirmed_at': null, 'job_application_id': null,
                      'referral_id': null, 'employer': 'A local shop', 'reported_by_name': 'Test Resident', 'reported_by_role': 'resident',
                      'self_reported': true, 'referral_reference': null, 'resident_id': 'r1', 'first_name': 'Test', 'last_name': 'Resident',
                      'barangay_name': 'Test Barangay',
                    },
                  ],
                  'total': 1, 'counts': {'pending': 1},
                }),
              ('POST', '/api/outcomes/o1/review') => ok({'id': 'o1'}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Awaiting PESO review (1)'), findsOneWidget);
    expect(find.text('Sales clerk at A local shop'), findsOneWidget);
    expect(find.textContaining('reported by the resident'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Do not confirm'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Reason (required)'), 'Employer did not confirm');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.url.path == '/api/outcomes/o1/review').body), {'decision': 'rejected', 'note': 'Employer did not confirm'});
  });
}
