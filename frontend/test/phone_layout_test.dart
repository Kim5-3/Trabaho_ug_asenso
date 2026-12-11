// Renders the staff/admin pages at phone width (390 × 844) and fails on any layout overflow.
// Run with --update-goldens to write the images to test/goldens/phone/ for a visual check.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/admin/admin_pages.dart';
import 'package:trabaho_ug_asenso/features/analytics/analytics_pages.dart';
import 'package:trabaho_ug_asenso/features/dashboard/account_page.dart';
import 'package:trabaho_ug_asenso/features/reports/report_pages.dart';

import 'business_pages_test.dart' show pumpWith;

http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});

final _responses = <String, Object>{
  '/api/reference/barangays': {'data': [{'id': 1, 'name': 'Poblacion 1'}, {'id': 2, 'name': 'La Union'}, {'id': 3, 'name': 'Calamba'}]},
  '/api/analytics/overview': {
    'scope': 'citywide', 'barangays': 'all', 'period': {'from': '2026-11-07', 'to': '2026-12-06'}, 'threshold': 5,
    'residents': {'registered': 1234, 'jobseekers': 800, 'newInPeriod': null, 'excludedNonLive': 3,
      'byEmploymentStatus': [{'key': 'unemployed', 'count': 700}, {'key': 'out_of_school_youth', 'count': null}]},
    'jobs': {'openVacancies': 12, 'openings': 30, 'verifiedEmployers': 9, 'vacanciesPublished': 4, 'applications': 57, 'hiresReported': 6},
    'training': {'openProgrammes': 2, 'applications': 15, 'completions': 0},
    'livelihood': {'openProgrammes': 1, 'applications': 8, 'assisted': null},
    'referrals': {'created': 20, 'active': 11, 'closedSuccess': 3, 'closedUnsuccessful': 1, 'successRate': null, 'closedInPeriod': null},
    'outcomes': {'confirmedByType': [{'key': 'livelihood_started', 'count': 6}], 'confirmedTotal': 6, 'pendingReview': 2},
  },
  '/api/analytics/trends': {
    'scope': 'citywide', 'threshold': 5, 'months': ['2026-10', '2026-11', '2026-12'],
    'series': {'registrations': [10, 4, 7], 'applications': [30, null, 12], 'hires': [2, 1, 0], 'referrals': [5, 5, 2],
      'confirmed_outcomes': [0, 6, 1], 'vacancies_published': [3, 1, 2]},
  },
  '/api/reports': {
    'data': [
      {'type': 'summary', 'title': 'Period summary', 'description': 'd', 'personalData': false},
      {'type': 'outcomes', 'title': 'Confirmed outcomes', 'description': 'd', 'personalData': true},
      {'type': 'referrals', 'title': 'Referral log', 'description': 'd', 'personalData': true},
      {'type': 'vacancies', 'title': 'Vacancies by employer', 'description': 'd', 'personalData': false},
      {'type': 'skills_demand', 'title': 'Skills demand', 'description': 'd', 'personalData': false},
    ],
  },
  '/api/reports/summary': {
    'type': 'summary', 'title': 'Period summary', 'description': 'Key counts for the period, same figures as Analytics.', 'personalData': false,
    'period': {'from': '2026-11-07', 'to': '2026-12-06'}, 'barangay': null, 'generatedAt': '2026-12-06T02:00:00.000Z',
    'note': 'Live records only (demo and test records excluded).', 'columns': ['Area', 'Measure', 'Value'],
    'rows': [['Residents', 'Registered residents (live records)', 1234], ['Jobs', 'Hires reported by employers in period', 'fewer than 5 (hidden)']],
    'totalRows': 2, 'truncated': false,
  },
  '/api/admin/users': {
    'data': [
      {'id': 'u2', 'email': 'maria.santos.longname@cabadbaran.example.gov.ph', 'display_name': 'Maria Santos-Dela Cruz', 'role': 'barangay_staff',
        'status': 'suspended', 'data_origin': 'live', 'last_login_at': '2026-12-05T01:00:00Z', 'barangays': ['Poblacion 1', 'La Union']},
    ],
    'total': 1, 'page': 1, 'pageSize': 25, 'countsByRole': {'barangay_staff': 1},
  },
  '/api/admin/users/u2': {
    'id': 'u2', 'email': 'maria.santos.longname@cabadbaran.example.gov.ph', 'display_name': 'Maria Santos-Dela Cruz', 'role': 'barangay_staff',
    'status': 'active', 'data_origin': 'live', 'email_verified_at': null, 'created_at': '2026-12-01T00:00:00Z', 'last_login_at': null,
    'locked_until': null, 'privacy_consent_at': null, 'active_sessions': 2,
    'barangays': [{'id': 1, 'name': 'Poblacion 1', 'assigned_at': '2026-12-01T00:00:00Z'}],
    'recentActivity': [{'id': 1, 'action': 'user.barangays_assign', 'entity_type': 'user', 'entity_id': 'u2', 'created_at': '2026-12-01T00:00:00Z', 'by_this_user': false}],
  },
  '/api/admin/audit': {
    'data': [
      {'id': 2, 'created_at': '2026-12-06T01:00:00Z', 'action': 'report.generate', 'entity_type': 'report', 'entity_id': 'outcomes',
        'details': {'format': 'csv', 'rows': 3}, 'ip': '127.0.0.1', 'user_agent': 'Mozilla/5.0', 'actor_user_id': 'p1', 'actor_name': 'Pia Officer',
        'actor_email': 'pia@example.test', 'actor_role': 'peso_officer', 'actor_erased': false},
    ],
    'total': 1, 'page': 1, 'pageSize': 50,
  },
  '/api/admin/audit/actions': {'data': [{'action': 'report.generate', 'n': 1}]},
  '/api/admin/settings': {
    'data': [
      {'key': 'analytics.small_count_threshold', 'value': 5, 'label': 'Small-count threshold',
        'help': 'Counts below this are hidden in barangay-level and breakdown figures (privacy).', 'type': 'int', 'min': 3, 'max': 20,
        'updated_at': '2026-12-01T00:00:00Z', 'updated_by_name': null},
      {'key': 'privacy.notice_version', 'value': '2026-12-draft', 'label': 'Privacy notice version',
        'help': 'Shown at registration and stored with each consent.', 'type': 'string', 'maxLength': 20,
        'updated_at': '2026-12-01T00:00:00Z', 'updated_by_name': 'Admin'},
    ],
  },
  '/api/notifications/settings': {'emailEnabled': true, 'emailAvailable': false},
};

const _admin = ['users.manage', 'audit.read', 'settings.manage', 'analytics.view_citywide', 'reports.export'];

Future<void> phone(WidgetTester tester, String name, {required String role, required String location, required String routePath,
    required Widget Function(Map<String, String>) page}) async {
  await pumpWith(tester, role: role, perms: _admin, location: location, routePath: routePath, page: (s) => page(s.pathParameters),
      handler: (req) => _responses.containsKey(req.url.path) ? ok(_responses[req.url.path]!) : http.Response('{}', 404));
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  await tester.pumpAndSettle();
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/phone/$name.png'));
}

void main() {
  testWidgets('analytics', (t) => phone(t, 'analytics', role: 'peso_officer', location: '/a', routePath: '/a', page: (_) => const AnalyticsPage()));
  testWidgets('reports', (t) => phone(t, 'reports', role: 'peso_officer', location: '/a', routePath: '/a', page: (_) => const ReportsPage()));
  testWidgets('users', (t) => phone(t, 'users', role: 'super_admin', location: '/a', routePath: '/a', page: (_) => const AdminUsersPage()));
  testWidgets('user detail', (t) => phone(t, 'user_detail', role: 'super_admin', location: '/u/u2', routePath: '/u/:id',
      page: (p) => AdminUserDetailPage(userId: p['id']!)));
  testWidgets('audit log', (t) => phone(t, 'audit', role: 'super_admin', location: '/a', routePath: '/a', page: (_) => const AuditLogPage()));
  testWidgets('settings', (t) => phone(t, 'settings', role: 'super_admin', location: '/a', routePath: '/a', page: (_) => const SystemSettingsPage()));
  testWidgets('account (resident)', (t) => phone(t, 'account', role: 'resident', location: '/a', routePath: '/a', page: (_) => const AccountPage()));
}
