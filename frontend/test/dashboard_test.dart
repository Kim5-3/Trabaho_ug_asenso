import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/dashboard/dashboard_page.dart';

import 'business_pages_test.dart' show pumpWith;
import 'profile_page_test.dart' show profileJson;

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200);

/// Finds the value shown on the metric card with this label.
Finder _metric(String label, String value) =>
    find.ancestor(of: find.text(label), matching: find.byType(Card)).evaluate().isEmpty
        ? find.text('__missing__')
        : find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(Card)).first, matching: find.text(value));

void main() {
  testWidgets('employer dashboard adds up applications from their own vacancies', (tester) async {
    await pumpWith(
      tester,
      role: 'employer',
      perms: ['business.manage_own', 'jobs.manage_own'],
      location: '/app',
      routePath: '/app',
      page: (_) => const DashboardPage(),
      handler: (req) => switch (req.url.path) {
        '/api/vacancies/mine' => _ok({
            'data': [
              {'id': 'v1', 'title': 'Cashier', 'status': 'approved', 'application_count': 3, 'new_application_count': 1, 'application_deadline': '2099-01-01'},
              {'id': 'v2', 'title': 'Baker', 'status': 'pending_approval', 'application_count': 2, 'new_application_count': 0, 'application_deadline': '2099-01-01'},
              {'id': 'v3', 'title': 'Old job', 'status': 'closed', 'application_count': 4, 'new_application_count': 0},
            ],
            'total': 3,
          }),
        '/api/businesses/mine' => _ok({
            'data': [
              {'id': 'b1', 'name': 'Santos Bakery', 'verification_status': 'verified'},
            ],
          }),
        _ => _ok({'data': [], 'total': 0}),
      },
    );
    expect(_metric('Published vacancies', '1'), findsOneWidget);
    expect(_metric('Awaiting PESO approval', '1'), findsOneWidget);
    expect(_metric('Applications received', '9'), findsOneWidget);
    expect(_metric('New applications', '1'), findsOneWidget);
    // Closed vacancies are not listed among active ones; the business is verified, so no warning.
    expect(find.text('Cashier'), findsOneWidget);
    expect(find.text('Old job'), findsNothing);
    expect(find.textContaining('waiting for PESO verification'), findsNothing);
  });

  testWidgets('office dashboard shows withheld small counts as "<threshold", never as a number', (tester) async {
    await pumpWith(
      tester,
      role: 'barangay_staff',
      perms: ['analytics.view_barangay'],
      location: '/app',
      routePath: '/app',
      page: (_) => const DashboardPage(),
      handler: (req) => switch (req.url.path) {
        '/api/analytics/overview' => _ok({
            'scope': 'barangays',
            'threshold': 5,
            'residents': {'registered': null, 'jobseekers': null},
            'jobs': {'openVacancies': 7, 'openings': 12, 'applications': null, 'hiresReported': null, 'verifiedEmployers': 3},
            'training': {'openProgrammes': 2, 'applications': null},
            'livelihood': {'openProgrammes': 1, 'applications': null},
            'referrals': {'active': null},
          }),
        _ => _ok({'data': [], 'total': 0}),
      },
    );
    expect(find.text('Your barangays at a glance'), findsOneWidget);
    expect(_metric('Registered residents', '<5'), findsOneWidget);
    expect(_metric('Open vacancies', '7'), findsOneWidget);
    expect(find.text('12 positions'), findsOneWidget);
  });

  testWidgets('resident dashboard counts only applications still in progress', (tester) async {
    await pumpWith(
      tester,
      role: 'resident',
      perms: ['jobs.apply', 'training.apply', 'livelihood.apply', 'recommendations.view_own'],
      location: '/app',
      routePath: '/app',
      page: (_) => const DashboardPage(),
      handler: (req) => switch (req.url.path) {
        '/api/applications/mine' => _ok({
            'data': [
              {'id': 'a1', 'status': 'submitted'},
              {'id': 'a2', 'status': 'interview'},
              {'id': 'a3', 'status': 'not_selected'},
            ],
            'total': 3,
          }),
        '/api/notifications' => _ok({'data': [], 'total': 0, 'unread': 4}),
        '/api/matching/me/jobs' => _ok({'results': [], 'openVacancies': 0, 'hints': [], 'weights': {}}),
        '/api/residents/me/profile' => _ok(profileJson()),
        _ => _ok({'data': [], 'total': 0}),
      },
    );
    expect(_metric('Active job applications', '2'), findsOneWidget);
    expect(_metric('Unread notifications', '4'), findsOneWidget);
    expect(find.text('Submitted: 1'), findsOneWidget);
    expect(find.text('Not selected: 1'), findsOneWidget);
  });
}
