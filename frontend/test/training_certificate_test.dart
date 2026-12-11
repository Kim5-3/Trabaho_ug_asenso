import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/training/program_pages.dart';
import 'package:trabaho_ug_asenso/features/training/training_public_pages.dart';

import 'business_pages_test.dart' show pumpWith;
import 'training_pages_test.dart' show enrolleeJson, ok, programJson;

Map<String, dynamic> completedEnrollee({bool cert = true}) => {
      ...enrolleeJson('completed'),
      'completed_at': '2027-01-20T00:00:00Z',
      'certificate_file_id': cert ? 'cf1' : null,
      'certificate_name': cert ? 'completion.pdf' : null,
      'certificate_type': cert ? 'application/pdf' : null,
      'certificate_uploaded_at': cert ? '2027-01-21T00:00:00Z' : null,
    };

Map<String, dynamic> enrollmentDetail({String status = 'completed', String? certId}) => {
      'id': 'e1', 'status': status, 'program_id': 'tp1', 'title': 'Test Bread Course', 'provider_name': 'Test Skills Center',
      'start_date': '2027-01-10', 'end_date': '2027-01-20', 'duration_hours': 40, 'provider_contact_email': null,
      'provider_contact_phone': null, 'certificate_file_id': certId, 'certificate_name': certId == null ? null : 'completion.pdf',
      'certificate_type': certId == null ? null : 'application/pdf',
      'history': [
        {'from_status': null, 'to_status': 'applied', 'note': null, 'changed_at': '2026-12-02T00:00:00Z'},
      ],
    };

void main() {
  testWidgets('provider sees Upload certificate for a completed learner without one', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own', 'enrollments.review_own'],
        location: '/app/programs/tp1/enrollees', routePath: '/app/programs/:id/enrollees',
        page: (s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!),
        handler: (req) => switch (req.url.path) {
              '/api/training-programs/tp1' => ok(programJson()),
              '/api/training-programs/tp1/enrollments' => ok({'data': [completedEnrollee(cert: false)], 'total': 1, 'slots': 10, 'slots_taken': 1}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('No certificate uploaded'), findsOneWidget);
    expect(find.text('Upload certificate'), findsOneWidget);
  });

  testWidgets('provider replaces or removes an uploaded certificate', (tester) async {
    var cert = true;
    final requests = await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own', 'enrollments.review_own'],
        location: '/app/programs/tp1/enrollees', routePath: '/app/programs/:id/enrollees',
        page: (s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/training-programs/tp1') => ok(programJson()),
              ('GET', '/api/training-programs/tp1/enrollments') =>
                ok({'data': [completedEnrollee(cert: cert)], 'total': 1, 'slots': 10, 'slots_taken': 1}),
              ('DELETE', '/api/enrollments/e1/certificate') => () {
                  cert = false;
                  return ok({'removed': true});
                }(),
              _ => http.Response('{}', 404),
            });
    expect(find.text('completion.pdf'), findsOneWidget);
    expect(find.text('Replace'), findsOneWidget);
    await tester.ensureVisible(find.text('Remove'));
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE' && r.url.path == '/api/enrollments/e1/certificate'), hasLength(1));
    expect(find.text('Upload certificate'), findsOneWidget);
  });

  testWidgets('no certificate controls before the training is completed', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own', 'enrollments.review_own'],
        location: '/app/programs/tp1/enrollees', routePath: '/app/programs/:id/enrollees',
        page: (s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!),
        handler: (req) => switch (req.url.path) {
              '/api/training-programs/tp1' => ok(programJson()),
              '/api/training-programs/tp1/enrollments' => ok({'data': [enrolleeJson('enrolled')], 'total': 1, 'slots': 10, 'slots_taken': 1}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Upload certificate'), findsNothing);
    expect(find.text('No certificate uploaded'), findsNothing);
  });

  testWidgets('resident downloads the certificate of a completed training', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/app/trainings/e1', routePath: '/app/trainings/:id',
        page: (s) => EnrollmentDetailPage(enrollmentId: s.pathParameters['id']!),
        handler: (_) => ok(enrollmentDetail(certId: 'cf1')));
    expect(find.text('Download certificate'), findsOneWidget);
    expect(find.textContaining('has not uploaded a certificate'), findsNothing);
  });

  testWidgets('resident is told when no certificate was uploaded yet', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/app/trainings/e1', routePath: '/app/trainings/:id',
        page: (s) => EnrollmentDetailPage(enrollmentId: s.pathParameters['id']!),
        handler: (_) => ok(enrollmentDetail()));
    expect(find.text('Download certificate'), findsNothing);
    expect(find.textContaining('has not uploaded a certificate'), findsOneWidget);
  });

  testWidgets('My trainings marks trainings with a certificate', (tester) async {
    await pumpWith(tester, role: 'resident', perms: ['training.apply'], location: '/app/trainings', routePath: '/app/trainings',
        page: (_) => const MyTrainingsPage(),
        handler: (_) => ok({
              'data': [
                {'id': 'e1', 'status': 'completed', 'program_id': 'tp1', 'title': 'Test Bread Course', 'provider_name': 'Test Skills Center',
                 'applied_at': '2026-12-02T00:00:00Z', 'updated_at': '2027-01-21T00:00:00Z', 'start_date': '2027-01-10', 'has_certificate': true},
              ],
              'total': 1,
            }));
    expect(find.textContaining('certificate available'), findsOneWidget);
  });
}
