import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/training/program_pages.dart';
import 'package:trabaho_ug_asenso/features/training/provider_pages.dart';
import 'package:trabaho_ug_asenso/features/training/training_public_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> providerJson({String status = 'pending', String? notes}) => {
      'id': 'p1', 'name': 'Test Skills Center', 'provider_type': 'tvi_private', 'accreditation_claim': 'Test claim',
      'description': null, 'contact_email': null, 'contact_phone': '09171234567', 'address': 'Test St', 'barangay_id': 1,
      'barangay_name': 'Test Barangay', 'municipality': 'Cabadbaran City', 'location_verified': false, 'latitude': 9.12, 'longitude': 125.53,
      'verification_status': status, 'verification_notes': notes, 'data_origin': 'test', 'updated_at': '2026-12-01T00:00:00Z',
      'owner': {'id': 'u1', 'display_name': 'Test Owner', 'email': 'owner@example.test'},
      'documents': [
        {'id': 'd1', 'document_type': 'tesda_registration', 'review_status': 'pending', 'created_at': '2026-12-01T00:00:00Z',
         'file_id': 'f1', 'original_name': 'tesda.pdf', 'mime_type': 'application/pdf', 'size_bytes': 2048},
      ],
    };

Map<String, dynamic> programJson({String status = 'approved', int slots = 10, int taken = 2, Map<String, dynamic>? mine}) => {
      'id': 'tp1', 'title': 'Test Bread Course', 'description': 'Test description', 'category_id': 1, 'category_name': 'Test Category',
      'eligibility': null, 'min_education_level_id': null, 'min_education_level_name': null, 'duration_hours': 40, 'schedule_text': null,
      'start_date': '2027-01-10', 'end_date': '2027-01-20', 'delivery_mode': 'in_person', 'address': null, 'barangay_id': null,
      'barangay_name': null, 'location_verified': false, 'latitude': null, 'longitude': null, 'slots': slots, 'slots_taken': taken,
      'fee': 0, 'application_deadline': '2027-01-05', 'status': status, 'review_notes': null, 'provider_id': 'p1',
      'provider_name': 'Test Skills Center', 'provider_type': 'tvi_private', 'provider_verification_status': 'verified',
      'provider_accreditation': 'Test claim', 'skills': [{'skill_id': 1, 'name': 'Baking'}], 'is_public': status == 'approved',
      'my_enrollment': mine, 'enrollment_count': 1, 'new_enrollment_count': 1,
    };

Map<String, dynamic> enrolleeJson(String status) => {
      'id': 'e1', 'status': status, 'motivation': 'I want to bake', 'applied_at': '2026-12-02T00:00:00Z', 'updated_at': '2026-12-02T00:00:00Z',
      'completed_at': null, 'first_name': 'Test', 'last_name': 'Learner', 'barangay_name': 'Test Barangay', 'email': 'learner@example.test',
      'phone': null, 'education_level_name': null,
    };

void main() {
  testWidgets('provider without an institution sees registration steps', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own'], location: '/app/institution', routePath: '/app/institution',
        page: (_) => const MyInstitutionPage(), handler: (_) => ok({'data': []}));
    expect(find.text('Register institution'), findsOneWidget);
  });

  testWidgets('provider sees rejection reason and provider document labels', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own'], location: '/app/institution', routePath: '/app/institution',
        page: (_) => const MyInstitutionPage(),
        handler: (req) => switch (req.url.path) {
              '/api/training-providers/mine' => ok({'data': [providerJson(status: 'rejected', notes: 'Expired permit')]}),
              '/api/training-providers/p1' => ok(providerJson(status: 'rejected', notes: 'Expired permit')),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('Not verified: Expired permit'), findsOneWidget);
    expect(find.text('TESDA programme registration / accreditation'), findsOneWidget);
    expect(find.text('Private training institution (TVI)'), findsOneWidget);
  });

  testWidgets('PESO verifies a training provider', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['provider.verify'], location: '/app/verification/providers/p1',
        routePath: '/app/verification/providers/:id', page: (s) => ProviderVerificationDetailPage(providerId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-providers/p1') => ok(providerJson()),
              ('POST', '/api/training-providers/p1/decision') => ok(providerJson(status: 'verified')),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Account holder'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Verify').last);
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.url.path == '/api/training-providers/p1/decision');
    expect(jsonDecode(post.body), {'decision': 'verified', 'notes': null, 'locationVerified': false});
  });

  testWidgets('unverified provider cannot create programmes', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own'], location: '/app/programs', routePath: '/app/programs',
        page: (_) => const ProviderProgramsPage(),
        handler: (req) => switch (req.url.path) {
              '/api/training-providers/mine' => ok({'data': [providerJson()]}),
              '/api/training-programs/mine' => ok({'data': [], 'total': 0}),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('not verified yet'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'New programme')).onPressed, isNull);
  });

  testWidgets('enrollee pipeline: accept is blocked when slots are full; complete sends status', (tester) async {
    var status = 'applied';
    final requests = await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own', 'enrollments.review_own'],
        location: '/app/programs/tp1/enrollees', routePath: '/app/programs/:id/enrollees',
        page: (s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-programs/tp1') => ok(programJson(slots: 1, taken: 1)),
              ('GET', '/api/training-programs/tp1/enrollments') => ok({'data': [enrolleeJson(status)], 'total': 1, 'slots': 1, 'slots_taken': 1}),
              ('PATCH', '/api/enrollments/e1/status') => ok({'id': 'e1'}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('learner@example.test'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Slots full')).onPressed, isNull);

    status = 'enrolled';
    await tester.tap(find.widgetWithText(FilledButton, 'Move to: Under review'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'PATCH').body), {'status': 'under_review', 'note': null});

    // After refresh the learner is enrolled: completion explains the skills that will be added.
    await tester.tap(find.widgetWithText(FilledButton, 'Move to: Completed'));
    await tester.pumpAndSettle();
    expect(find.textContaining('will be added to their profile at beginner level'), findsOneWidget);
  });

  testWidgets('resident applies to a programme with explicit sharing consent', (tester) async {
    var mine = false;
    final requests = await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/training/tp1', routePath: '/training/:id',
        page: (s) => TrainingDetailPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-programs/tp1') => ok(programJson(mine: mine ? {'id': 'e1', 'status': 'applied'} : null)),
              ('POST', '/api/training-programs/tp1/enroll') => () {
                  mine = true;
                  return http.Response(jsonEncode({'id': 'e1'}), 201, headers: utf8Json);
                }(),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Test claim'), findsOneWidget); // verified accreditation shown
    expect(find.text('Free'), findsOneWidget);
    expect(find.text('8 of 10 slots open'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your birth date, sex and street address are never shared'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Submit application'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.url.path == '/api/training-programs/tp1/enroll'), hasLength(1));
    expect(find.textContaining('Applied · Applied'), findsOneWidget);
  });

  testWidgets('public search lists programmes and passes the skill filter', (tester) async {
    final requests = await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/training', routePath: '/training',
        page: (_) => const TrainingSearchPage(initialSkillId: 1),
        handler: (req) => switch (req.url.path) {
              '/api/training-programs' => ok({'data': [programJson()], 'total': 1}),
              '/api/reference/skills' => ok({'data': [{'id': 1, 'name': 'Baking', 'category': 'Food'}]}),
              '/api/reference/program-categories' => ok({'data': [{'id': 1, 'name': 'Test Category'}]}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Test Bread Course'), findsOneWidget);
    expect(find.text('1 open programme'), findsOneWidget);
    expect(requests.firstWhere((r) => r.url.path == '/api/training-programs').url.queryParameters['skillId'], '1');
  });

  testWidgets('resident sees enrollment timeline and can withdraw while under review', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/app/trainings/e1', routePath: '/app/trainings/:id',
        page: (s) => EnrollmentDetailPage(enrollmentId: s.pathParameters['id']!),
        handler: (req) => ok({
              'id': 'e1', 'status': 'under_review', 'program_id': 'tp1', 'title': 'Test Bread Course', 'provider_name': 'Test Skills Center',
              'start_date': '2027-01-10', 'end_date': null, 'duration_hours': null, 'provider_contact_email': 'center@example.test',
              'provider_contact_phone': null,
              'history': [
                {'from_status': null, 'to_status': 'applied', 'note': null, 'changed_at': '2026-12-02T00:00:00Z'},
                {'from_status': 'applied', 'to_status': 'under_review', 'note': 'Interview on Monday', 'changed_at': '2026-12-03T00:00:00Z'},
              ],
            }));
    expect(find.text('Interview on Monday'), findsOneWidget);
    expect(find.text('Provider contact: center@example.test'), findsOneWidget);
    expect(find.text('Withdraw application'), findsOneWidget);
  });

  testWidgets('PESO approves a training programme', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['training.approve'], location: '/app/review/training/tp1',
        routePath: '/app/review/training/:id', page: (s) => TrainingReviewDetailPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-programs/tp1') => ok(programJson(status: 'pending_approval')),
              ('POST', '/api/training-programs/tp1/review') => ok(programJson()),
              _ => http.Response('{}', 404),
            });
    await tester.tap(find.widgetWithText(FilledButton, 'Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Approve').last);
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.url.path == '/api/training-programs/tp1/review');
    expect(jsonDecode(post.body)['decision'], 'approved');
  });
}
