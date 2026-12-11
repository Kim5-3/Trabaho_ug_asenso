import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/admin/admin_pages.dart';
import 'package:trabaho_ug_asenso/features/dashboard/account_page.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: utf8Json);
const adminPerms = ['users.manage', 'audit.read', 'settings.manage'];
const brgys = {'data': [{'id': 1, 'name': 'Poblacion 1'}, {'id': 2, 'name': 'La Union'}]};

Map<String, dynamic> userDetail({String id = 'u2', String role = 'barangay_staff', String status = 'active', List barangays = const []}) => {
      'id': id, 'email': 'staff@example.test', 'display_name': 'Ana Staff', 'phone': null, 'role': role, 'status': status,
      'data_origin': 'live', 'email_verified_at': null, 'created_at': '2026-12-01T00:00:00Z', 'last_login_at': null,
      'locked_until': null, 'privacy_consent_at': null, 'barangays': barangays, 'active_sessions': 1,
      'recentActivity': [{'id': 1, 'action': 'user.create_staff', 'entity_type': 'user', 'entity_id': id, 'created_at': '2026-12-01T00:00:00Z', 'by_this_user': false}],
    };

void main() {
  testWidgets('users list filters by role; a new staff account shows its one-time link', (tester) async {
    final requests = await pumpWith(tester, role: 'super_admin', perms: adminPerms, location: '/app/admin/users', routePath: '/app/admin/users',
        page: (_) => const AdminUsersPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/admin/users') => ok({
                  'data': [
                    {'id': 'u2', 'email': 'staff@example.test', 'display_name': 'Ana Staff', 'role': 'barangay_staff', 'status': 'suspended',
                      'data_origin': 'live', 'last_login_at': null, 'barangays': ['Poblacion 1']},
                  ],
                  'total': 1, 'page': 1, 'pageSize': 25, 'countsByRole': {'barangay_staff': 1, 'resident': 40},
                }),
              ('POST', '/api/admin/users') => ok({'id': 'u3', 'setupLink': 'http://app.test/#/reset-password?token=abc', 'expiresInHours': 72,
                  'emailStatus': 'skipped_not_configured'}, 201),
              ('GET', '/api/reference/barangays') => ok(brgys),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Ana Staff'), findsOneWidget);
    expect(find.textContaining('Poblacion 1'), findsOneWidget);
    expect(find.text('Suspended'), findsOneWidget);

    await tester.tap(find.text('Role'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resident (40)').last);
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.url.path == '/api/admin/users').last.url.queryParameters['role'], 'resident');

    await tester.tap(find.text('New staff account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), 'Ben Cruz');
    await tester.enterText(find.widgetWithText(TextFormField, 'Official e-mail'), 'ben@example.test');
    await tester.tap(find.text('La Union'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    final post = requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/admin/users');
    expect(jsonDecode(post.body), {'email': 'ben@example.test', 'displayName': 'Ben Cruz', 'role': 'barangay_staff', 'barangayIds': [2]});
    expect(find.text('http://app.test/#/reset-password?token=abc'), findsOneWidget);
    expect(find.textContaining('E-mail is not set up'), findsOneWidget);
  });

  testWidgets('user detail: suspend with a reason; barangay assignments saved', (tester) async {
    final requests = await pumpWith(tester, role: 'super_admin', perms: adminPerms, location: '/app/admin/users/u2', routePath: '/app/admin/users/:id',
        page: (s) => AdminUserDetailPage(userId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/admin/users/u2') => ok(userDetail(barangays: [{'id': 1, 'name': 'Poblacion 1', 'assigned_at': '2026-12-01T00:00:00Z'}])),
              ('PATCH', '/api/admin/users/u2/status') => ok({'id': 'u2', 'status': 'suspended'}),
              ('PUT', '/api/admin/users/u2/barangays') => ok({'id': 'u2', 'barangayIds': [1, 2]}),
              ('GET', '/api/reference/barangays') => ok(brgys),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Assigned barangays'), findsOneWidget);
    expect(find.text('Change role'), findsOneWidget);
    expect(find.text('user.create_staff'), findsOneWidget);

    await tester.tap(find.text('Suspend'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Reason (kept in the audit log)'), 'On leave');
    await tester.tap(find.widgetWithText(FilledButton, 'Suspend'));
    await tester.pumpAndSettle();
    final patch = requests.lastWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body), {'status': 'suspended', 'reason': 'On leave'});

    await tester.tap(find.text('La Union'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save assignments'));
    await tester.pumpAndSettle();
    final put = requests.lastWhere((r) => r.method == 'PUT');
    expect((jsonDecode(put.body)['barangayIds'] as List).toSet(), {1, 2});
  });

  testWidgets('own account in admin: no actions offered', (tester) async {
    await pumpWith(tester, role: 'super_admin', perms: adminPerms, location: '/app/admin/users/u1', routePath: '/app/admin/users/:id',
        page: (s) => AdminUserDetailPage(userId: s.pathParameters['id']!),
        handler: (req) => req.url.path == '/api/admin/users/u1' ? ok(userDetail(id: 'u1', role: 'super_admin')) : http.Response('{}', 404));
    expect(find.textContaining('This is your own account'), findsOneWidget);
    expect(find.text('Suspend'), findsNothing);
    expect(find.text('Erase account'), findsNothing);
  });

  testWidgets('staff-managed resident in admin: no e-mail shown, no password link, consent method shown', (tester) async {
    await pumpWith(tester, role: 'super_admin', perms: adminPerms, location: '/app/admin/users/r1', routePath: '/app/admin/users/:id',
        page: (s) => AdminUserDetailPage(userId: s.pathParameters['id']!),
        handler: (req) => req.url.path == '/api/admin/users/r1'
            ? ok({...userDetail(id: 'r1', role: 'resident'), 'email': null, 'staff_managed': true, 'privacy_consent_method': 'paper_form'})
            : http.Response('{}', 404));
    expect(find.text('None'), findsOneWidget);
    expect(find.textContaining('registered on the resident'), findsOneWidget);
    expect(find.text('Signed paper form'), findsOneWidget);
    expect(find.text('Password link'), findsNothing);
    expect(find.text('Erase account'), findsOneWidget);
  });

  testWidgets('audit log: entries with who did it; details on expand; the period filter is sent', (tester) async {
    final requests = await pumpWith(tester, role: 'super_admin', perms: adminPerms, location: '/app/admin/audit', routePath: '/app/admin/audit',
        page: (_) => const AuditLogPage(),
        handler: (req) => switch (req.url.path) {
              '/api/admin/audit' => ok({
                  'data': [
                    {'id': 2, 'created_at': '2026-12-06T01:00:00Z', 'action': 'report.generate', 'entity_type': 'report', 'entity_id': 'outcomes',
                      'details': {'format': 'csv', 'rows': 3}, 'ip': '127.0.0.1', 'user_agent': 'Test', 'actor_user_id': 'p1', 'actor_name': 'Pia',
                      'actor_email': 'pia@example.test', 'actor_role': 'peso_officer', 'actor_erased': false},
                    {'id': 1, 'created_at': '2026-12-05T01:00:00Z', 'action': 'user.erased_self', 'entity_type': 'user', 'entity_id': 'r9',
                      'details': {}, 'ip': null, 'user_agent': null, 'actor_user_id': null, 'actor_name': null, 'actor_email': null,
                      'actor_role': null, 'actor_erased': false},
                  ],
                  'total': 2, 'page': 1, 'pageSize': 50,
                }),
              '/api/admin/audit/actions' => ok({'data': [{'action': 'report.generate', 'n': 1}, {'action': 'user.erased_self', 'n': 1}]}),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('Pia (PESO officer)'), findsOneWidget);
    expect(find.textContaining('System / not signed in'), findsOneWidget);
    await tester.tap(find.text('report.generate').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('"format": "csv"'), findsOneWidget);
    expect(find.text('pia@example.test'), findsOneWidget);

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    final q = requests.where((r) => r.url.path == '/api/admin/audit').last.url.queryParameters;
    expect(DateTime.parse(q['to']!).difference(DateTime.parse(q['from']!)).inDays, 29);
  });

  testWidgets('settings: edit is validated and sent as a number', (tester) async {
    final requests = await pumpWith(tester, role: 'super_admin', perms: adminPerms, location: '/app/admin/settings', routePath: '/app/admin/settings',
        page: (_) => const SystemSettingsPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/admin/settings') => ok({
                  'data': [
                    {'key': 'referrals.reminder_days', 'value': 14, 'label': 'Referral reminder (days)', 'help': 'Days before a reminder.',
                      'type': 'int', 'min': 1, 'max': 90, 'updated_at': '2026-12-01T00:00:00Z', 'updated_by_name': null},
                  ],
                }),
              ('PUT', '/api/admin/settings/referrals.reminder_days') => ok({'key': 'referrals.reminder_days', 'value': 21}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('14'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit Referral reminder (days)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '200');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Whole number from 1 to 90'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '21');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'PUT').body), {'value': 21});
  });

  testWidgets('account page: residents can delete their account', (tester) async {
    final requests = await pumpWith(tester, role: 'resident', perms: ['profile.manage_own'], location: '/app/account', routePath: '/app/account',
        page: (_) => const AccountPage(),
        handler: (req) => switch (req.url.path) {
              '/api/notifications/settings' => ok({'emailEnabled': true, 'emailAvailable': false}),
              '/api/auth/delete-account' => ok({'erased': true, 'filesDeleted': 0}),
              _ => ok({}),
            });
    await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Delete my account'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete my account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'Password123');
    await tester.enterText(find.widgetWithText(TextFormField, 'Type DELETE'), 'DELETE');
    await tester.tap(find.text('Delete permanently'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.firstWhere((r) => r.url.path == '/api/auth/delete-account').body), {'password': 'Password123', 'confirm': 'DELETE'});
  });

  testWidgets('account page: no delete option for staff', (tester) async {
    await pumpWith(tester, role: 'peso_officer', perms: ['profile.manage_own'], location: '/app/account', routePath: '/app/account',
        page: (_) => const AccountPage(), handler: (req) => ok({}));
    expect(find.text('Delete my account'), findsNothing);
  });
}
