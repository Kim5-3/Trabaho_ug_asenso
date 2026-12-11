import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/training/program_pages.dart';
import 'package:trabaho_ug_asenso/features/training/training_public_pages.dart';

import 'business_pages_test.dart' show pumpWith;
import 'training_certificate_test.dart' show enrollmentDetail;
import 'training_pages_test.dart' show enrolleeJson, ok, programJson;

Map<String, dynamic> waitlistedEnrollee({String id = 'e2', int position = 1}) =>
    {...enrolleeJson('waitlisted'), 'id': id, 'first_name': 'Waiting', 'waitlist_position': position};

Map<String, dynamic> waitlistedMine = {
  'id': 'e2', 'status': 'waitlisted', 'waitlist_position': 3, 'title': 'Test Bread Course', 'provider_name': 'Test Skills Center',
  'applied_at': '2026-12-02T00:00:00Z', 'has_certificate': false, 'program_id': 'tp1',
};

void main() {
  const perms = ['training.manage_own', 'enrollments.review_own'];

  testWidgets('provider moves an applicant to the waiting list when slots are full', (tester) async {
    final requests = await pumpWith(tester, role: 'training_provider', perms: perms,
        location: '/app/programs/tp1/enrollees', routePath: '/app/programs/:id/enrollees',
        page: (s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-programs/tp1') => ok(programJson(slots: 1, taken: 1)),
              ('GET', '/api/training-programs/tp1/enrollments') =>
                ok({'data': [enrolleeJson('applied')], 'total': 1, 'slots': 1, 'slots_taken': 1, 'waitlist_count': 0}),
              ('PATCH', '/api/enrollments/e1/status') => ok({'id': 'e1'}),
              _ => http.Response('{}', 404),
            });
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Slots full')).onPressed, isNull);
    await tester.tap(find.widgetWithText(FilledButton, 'Move to: Waiting list'));
    await tester.pumpAndSettle();
    expect(find.textContaining('given their number on the waiting list'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'PATCH').body), {'status': 'waitlisted', 'note': null});
  });

  testWidgets('provider sees waiting-list numbers and a prompt when a slot opens', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: perms,
        location: '/app/programs/tp1/enrollees', routePath: '/app/programs/:id/enrollees',
        page: (s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-programs/tp1') => ok(programJson(slots: 2, taken: 1)),
              ('GET', '/api/training-programs/tp1/enrollments') => ok({
                  'data': [waitlistedEnrollee(), waitlistedEnrollee(id: 'e3', position: 2)],
                  'total': 2, 'slots': 2, 'slots_taken': 1, 'waitlist_count': 2,
                }),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('A slot is open and 2 people are on the waiting list'), findsOneWidget);
    expect(find.textContaining('Number 1 on the waiting list'), findsOneWidget);
    expect(find.textContaining('Number 2 on the waiting list'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Move to: Accepted'), findsNWidgets(2));
    expect(find.text('Not accepted'), findsNWidgets(2));
  });

  testWidgets('resident sees their place on the waiting list and can withdraw', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/app/trainings/e2', routePath: '/app/trainings/:id',
        page: (s) => EnrollmentDetailPage(enrollmentId: s.pathParameters['id']!),
        handler: (req) => switch (req.url.path) {
              '/api/enrollments/e2' => ok({...enrollmentDetail(status: 'waitlisted'), 'id': 'e2', 'waitlist_position': 3}),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('You are number 3 on the waiting list'), findsOneWidget);
    expect(find.text('Withdraw application'), findsOneWidget);
  });

  testWidgets('My trainings shows the waiting-list number', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/app/trainings', routePath: '/app/trainings',
        page: (_) => const MyTrainingsPage(),
        handler: (req) => switch (req.url.path) {
              '/api/enrollments/mine' => ok({'data': [waitlistedMine], 'total': 1}),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('Number 3 on the waiting list'), findsOneWidget);
    expect(find.text('Waiting list'), findsOneWidget);
  });
}
