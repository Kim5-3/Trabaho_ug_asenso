import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/applications/my_applications_pages.dart';
import 'package:trabaho_ug_asenso/features/jobs/jobs_pages.dart';
import 'package:trabaho_ug_asenso/features/vacancies/employer_vacancies_pages.dart';
import 'package:trabaho_ug_asenso/features/vacancies/review_pages.dart';

import 'business_pages_test.dart' show pumpWith;

Map<String, dynamic> vacancyJson({String status = 'approved', Map<String, dynamic>? mine, bool isPublic = true}) => {
      'id': 'v1', 'title': 'Test Baker', 'description': 'Bakes bread (test fixture).', 'status': status, 'is_public': isPublic,
      'business_id': 'b1', 'business_name': 'Test Bakery', 'business_trade_name': null, 'business_verification_status': 'verified',
      'category_id': 1, 'category_name': 'Food service', 'employment_type': 'full_time', 'work_arrangement': 'onsite',
      'salary_min': 12000, 'salary_max': 15000, 'salary_period': 'monthly', 'openings': 2,
      'min_education_level_id': null, 'min_education_level_name': null, 'education_mandatory': false,
      'min_experience_months': 0, 'experience_mandatory': false,
      'address': null, 'barangay_id': 1, 'barangay_name': 'Calamba', 'municipality': 'Cabadbaran City',
      'latitude': null, 'longitude': null, 'location_verified': false, 'review_notes': null,
      'application_deadline': '2027-01-31', 'application_count': 1, 'new_application_count': 1,
      'skills': [
        {'skill_id': 3, 'name': 'Baking', 'is_mandatory': true, 'min_proficiency': 2},
      ],
      'my_application': mine,
    };

Map<String, dynamic> applicantJson({bool shared = true, String status = 'submitted'}) => {
      'id': 'a1', 'status': status, 'first_name': 'Test', 'last_name': 'Applicant', 'barangay_name': 'Calamba',
      'education_level_name': 'High school graduate', 'submitted_at': '2026-12-05T02:00:00Z', 'headline': 'Experienced baker',
      'profile_shared': shared, 'email': shared ? 'applicant@example.test' : null, 'phone': shared ? '09170000000' : null,
      'cover_note': 'I can start Monday.',
    };

void main() {
  testWidgets('resident applies to a vacancy with a cover note', (tester) async {
    var applied = false;
    final requests = await pumpWith(
      tester,
      role: 'resident',
      perms: ['jobs.apply'],
      location: '/jobs/v1',
      routePath: '/jobs/:id',
      page: (s) => JobDetailPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => switch ((req.method, req.url.path)) {
        ('GET', '/api/vacancies/v1') =>
          http.Response(jsonEncode(vacancyJson(mine: applied ? {'id': 'a1', 'status': 'submitted'} : null)), 200),
        ('POST', '/api/vacancies/v1/apply') => () {
            applied = true;
            return http.Response(jsonEncode({'id': 'a1', 'status': 'submitted'}), 201);
          }(),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.textContaining('Baking · '), findsOneWidget);
    await tester.tap(find.text('Apply now'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Message to the employer (optional)'), 'Available immediately');
    await tester.tap(find.text('Submit application'));
    await tester.pumpAndSettle();

    final post = requests.singleWhere((r) => r.method == 'POST' && r.url.path.endsWith('/apply'));
    expect(jsonDecode(post.body), {'coverNote': 'Available immediately'});
    expect(find.textContaining('Applied · Submitted'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
  });

  testWidgets('employer cannot apply (no apply button)', (tester) async {
    await pumpWith(
      tester,
      role: 'employer',
      perms: ['jobs.manage_own'],
      location: '/jobs/v1',
      routePath: '/jobs/:id',
      page: (s) => JobDetailPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => http.Response(jsonEncode(vacancyJson()), 200),
    );
    expect(find.text('Test Baker'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
  });

  testWidgets('employer moves an applicant to the next step with a note', (tester) async {
    final requests = await pumpWith(
      tester,
      role: 'employer',
      perms: ['jobs.manage_own'],
      location: '/app/vacancies/v1/applicants',
      routePath: '/app/vacancies/:id/applicants',
      page: (s) => VacancyApplicantsPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => switch ((req.method, req.url.path)) {
        ('GET', '/api/vacancies/v1') => http.Response(jsonEncode(vacancyJson()), 200),
        ('GET', '/api/vacancies/v1/applications') => http.Response(jsonEncode({'data': [applicantJson()], 'total': 1}), 200),
        ('PATCH', '/api/applications/a1/status') => http.Response(jsonEncode({'id': 'a1', 'status': 'under_review'}), 200),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.text('Test Applicant'), findsOneWidget);
    expect(find.textContaining('applicant@example.test'), findsOneWidget);
    // Only the workflow's next steps are offered from "submitted".
    expect(find.text('Move to: Under review'), findsOneWidget);
    expect(find.textContaining('Move to: Hired'), findsNothing);

    await tester.tap(find.text('Move to: Under review'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'We will call you');
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();

    final patch = requests.singleWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body), {'status': 'under_review', 'note': 'We will call you'});
  });

  testWidgets('applicant who did not share their profile shows no contact details', (tester) async {
    await pumpWith(
      tester,
      role: 'employer',
      perms: ['jobs.manage_own'],
      location: '/app/vacancies/v1/applicants',
      routePath: '/app/vacancies/:id/applicants',
      page: (s) => VacancyApplicantsPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => switch (req.url.path) {
        '/api/vacancies/v1' => http.Response(jsonEncode(vacancyJson()), 200),
        '/api/vacancies/v1/applications' => http.Response(jsonEncode({'data': [applicantJson(shared: false)], 'total': 1}), 200),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.textContaining('chose not to share'), findsOneWidget);
    expect(find.text('View profile'), findsNothing);
  });

  testWidgets('PESO must explain a vacancy rejection', (tester) async {
    final requests = await pumpWith(
      tester,
      role: 'peso_officer',
      perms: ['jobs.approve'],
      location: '/app/review/vacancies/v1',
      routePath: '/app/review/vacancies/:id',
      page: (s) => VacancyReviewDetailPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => http.Response(jsonEncode(vacancyJson(status: 'pending_approval', isPublic: false)), 200),
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Reject'));
    await tester.pumpAndSettle();
    expect(find.text('Please explain'), findsOneWidget);
    expect(requests.where((r) => r.url.path.endsWith('/review')), isEmpty);
  });

  testWidgets('resident sees application timeline and can withdraw', (tester) async {
    var withdrawn = false;
    final requests = await pumpWith(
      tester,
      role: 'resident',
      perms: ['jobs.apply'],
      location: '/app/applications/a1',
      routePath: '/app/applications/:id',
      page: (s) => ApplicationDetailPage(applicationId: s.pathParameters['id']!),
      handler: (req) => switch ((req.method, req.url.path)) {
        ('GET', '/api/applications/a1') => http.Response(jsonEncode({
            'id': 'a1', 'vacancy_id': 'v1', 'title': 'Test Baker', 'business_name': 'Test Bakery',
            'status': withdrawn ? 'withdrawn' : 'under_review',
            'history': [
              {'to_status': 'submitted', 'changed_at': '2026-12-05T02:00:00Z', 'note': null},
              {'to_status': 'under_review', 'changed_at': '2026-12-05T04:00:00Z', 'note': 'We will call you'},
              if (withdrawn) {'to_status': 'withdrawn', 'changed_at': '2026-12-05T05:00:00Z', 'note': null},
            ],
          }), 200),
        ('POST', '/api/applications/a1/withdraw') => () {
            withdrawn = true;
            return http.Response('{"id":"a1","status":"withdrawn"}', 200);
          }(),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.text('We will call you'), findsOneWidget);
    await tester.tap(find.text('Withdraw application'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Withdraw'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/withdraw')), hasLength(1));
    expect(find.text('Withdraw application'), findsNothing);
  });

  testWidgets('employer without a verified business cannot post', (tester) async {
    await pumpWith(
      tester,
      role: 'employer',
      perms: ['jobs.manage_own', 'business.manage_own'],
      location: '/app/vacancies',
      routePath: '/app/vacancies',
      page: (_) => const EmployerVacanciesPage(),
      handler: (req) => switch (req.url.path) {
        '/api/businesses/mine' => http.Response(jsonEncode({'data': [{'id': 'b1', 'name': 'Test Bakery', 'verification_status': 'pending'}]}), 200),
        '/api/vacancies/mine' => http.Response(jsonEncode({'data': [], 'total': 0}), 200),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.textContaining('not verified yet'), findsOneWidget);
    final btn = tester.widget<ButtonStyleButton>(find.ancestor(of: find.text('Post a vacancy'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
    expect(btn.onPressed, isNull);
  });
}
