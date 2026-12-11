import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/profile/profile_page.dart';
import 'package:trabaho_ug_asenso/features/residents/residents_pages.dart';

import 'business_pages_test.dart' show pumpWith;
import 'profile_page_test.dart' show profileJson;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: utf8Json);
const staffPerms = ['resident.read_scoped', 'resident.assist_encode', 'referrals.create'];
const brgys = {'data': [{'id': 1, 'name': 'Poblacion 1'}, {'id': 2, 'name': 'La Union'}]};
const emptyList = {'data': [], 'total': 0, 'page': 1, 'pageSize': 20, 'scope': 'assigned_barangays'};

/// A staff-managed resident as the staff view returns it.
Map<String, dynamic> managedJson({bool managed = true}) {
  final j = profileJson();
  (j['profile'] as Map<String, dynamic>).addAll({
    'id': 'r1', 'email': null, 'staff_managed': managed, 'privacy_consent_method': managed ? 'paper_form' : 'online',
    'assisted_by_name': managed ? 'Ana Staff' : null,
  });
  return j;
}

Future<void> pick(WidgetTester tester, String field, String option) async {
  await tester.ensureVisible(find.text(field).last);
  await tester.tap(find.text(field).last, warnIfMissed: false);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('barangay staff register a resident: consent is required, duplicates need confirmation', (tester) async {
    var posts = 0;
    final requests = await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents',
        routePath: '/app/residents', page: (_) => const ResidentsListPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents') => ok(emptyList),
              ('GET', '/api/reference/barangays') => ok(brgys),
              ('GET', '/api/residents/scope') => ok({'scope': 'assigned_barangays', 'barangayIds': [1, 2]}),
              ('POST', '/api/residents') => ++posts == 1
                  ? ok({'error': {'code': 'POSSIBLE_DUPLICATE', 'message': 'A resident with the same name is already registered in this barangay.',
                      'details': {'matches': []}}}, 409)
                  : ok({'id': 'r9', 'setupLink': 'http://app.test/#/reset-password?token=abc', 'expiresInHours': 72,
                      'emailStatus': 'skipped_not_configured'}, 201),
              _ => http.Response('{}', 404),
            });

    await tester.tap(find.text('Register a resident'));
    await tester.pumpAndSettle();
    expect(find.text('Privacy consent (Data Privacy Act of 2012)'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'First name'), 'Juan');
    await tester.enterText(find.widgetWithText(TextFormField, 'Last name'), 'Dela Cruz');
    await tester.enterText(find.widgetWithText(TextFormField, "Resident's own e-mail (optional)"), 'juan@example.test');
    await pick(tester, 'Barangay', 'Poblacion 1');
    await pick(tester, 'Current situation', 'Fisherfolk');
    await pick(tester, 'How the resident gave consent', 'Resident signed the paper consent form (kept by the office)');

    // Without the confirmation tick nothing is sent.
    await tester.tap(find.text('Register').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('confirm that they agreed'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST' && r.url.path != '/api/auth/refresh'), isEmpty);

    await tester.ensureVisible(find.text('The resident was informed of the privacy notice and agreed to register.'));
    await tester.tap(find.text('The resident was informed of the privacy notice and agreed to register.'));
    await tester.tap(find.text('Register').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('same name is already registered'), findsWidgets);
    final first = jsonDecode(requests.lastWhere((r) => r.method == 'POST' && r.url.path != '/api/auth/refresh').body) as Map;
    expect(first, containsPair('consentMethod', 'paper_form'));
    expect(first, containsPair('consentConfirmed', true));
    expect(first, containsPair('allowDuplicate', false));
    expect(first, containsPair('employmentStatus', 'fisherfolk'));
    expect(first, containsPair('barangayId', 1));

    await tester.ensureVisible(find.text('I checked: this is a different person.'));
    await tester.tap(find.text('I checked: this is a different person.'));
    await tester.tap(find.text('Register').last);
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'POST' && r.url.path != '/api/auth/refresh').body), containsPair('allowDuplicate', true));
    // An e-mail was given, so the one-time link is shown with the resident-specific warning.
    expect(find.text('Online access link'), findsOneWidget);
    expect(find.textContaining('must open it and choose the password themselves'), findsOneWidget);
  });

  testWidgets('register button is hidden without the assist permission', (tester) async {
    await pumpWith(tester, role: 'peso_officer', perms: ['resident.read_scoped'], location: '/app/residents', routePath: '/app/residents',
        page: (_) => const ResidentsListPage(),
        handler: (req) => switch (req.url.path) {
              '/api/residents' => ok(emptyList),
              '/api/reference/barangays' => ok(brgys),
              '/api/residents/scope' => ok({'scope': 'assigned_barangays', 'barangayIds': [1]}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Register a resident'), findsNothing);
  });

  testWidgets('managed resident record offers edit and online access; consent method is shown', (tester) async {
    final requests = await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents/r1',
        routePath: '/app/residents/:id', page: (s) => ResidentDetailPage(residentId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents/r1') => ok(managedJson()),
              ('POST', '/api/residents/r1/online-access') => ok({'setupLink': 'http://app.test/#/reset-password?token=xyz',
                  'expiresInHours': 72, 'emailStatus': 'sent'}),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('Staff-managed profile: registered by Ana Staff'), findsOneWidget);
    expect(find.textContaining('signed the paper consent form'), findsOneWidget);
    expect(find.text('Edit profile'), findsOneWidget);

    await tester.tap(find.text('Give online access'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, "Resident's own e-mail address"), 'juan@example.test');
    await tester.tap(find.text('Issue link'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.lastWhere((r) => r.method == 'POST' && r.url.path != '/api/auth/refresh').body), {'email': 'juan@example.test'});
    expect(find.text('The link below was also e-mailed to the person.'), findsOneWidget);
  });

  testWidgets('a resident who manages their own profile has no staff edit actions', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents/r1',
        routePath: '/app/residents/:id', page: (s) => ResidentDetailPage(residentId: s.pathParameters['id']!),
        handler: (req) => switch (req.url.path) {
              '/api/residents/r1' => ok(managedJson(managed: false)),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Edit profile'), findsNothing);
    expect(find.text('Give online access'), findsNothing);
    expect(find.textContaining('Staff-managed'), findsNothing);
  });

  testWidgets('staff edit a managed profile through the resident-specific endpoints', (tester) async {
    final requests = await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents/r1/edit',
        routePath: '/app/residents/:id/edit', page: (s) => ProfilePage(residentId: s.pathParameters['id']!),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/residents/r1') => ok(managedJson()),
              ('DELETE', '/api/residents/r1/profile/education/e1') => ok(managedJson()),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Maria Santos'), findsWidgets);
    expect(find.textContaining("encoding on the resident's behalf"), findsOneWidget);
    expect(find.text('My profile'), findsNothing);

    final delete = find.byTooltip('Delete').first;
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.textContaining('from this profile?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.method == 'DELETE' && r.url.path == '/api/residents/r1/profile/education/e1'), isTrue);
    expect(requests.any((r) => r.url.path.startsWith('/api/residents/me')), isFalse);
  });

  testWidgets('staff page for a self-managed resident is read-only', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents/r1/edit',
        routePath: '/app/residents/:id/edit', page: (s) => ProfilePage(residentId: s.pathParameters['id']!),
        handler: (req) => switch (req.url.path) {
              '/api/residents/r1' => ok(managedJson(managed: false)),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('manages their own profile online'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsNothing);
    expect(find.text('Skills'), findsNothing);
  });

  testWidgets('phone: the registration dialog fits a 390px screen', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents', routePath: '/app/residents',
        page: (_) => const ResidentsListPage(),
        handler: (req) => switch (req.url.path) {
              '/api/residents' => ok(emptyList),
              '/api/reference/barangays' => ok(brgys),
              '/api/residents/scope' => ok({'scope': 'assigned_barangays', 'barangayIds': [1]}),
              _ => http.Response('{}', 404),
            });
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Register a resident'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('The resident was informed of the privacy notice and agreed to register.'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the form offers only the assigned barangays, preselected when there is one', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents', routePath: '/app/residents',
        page: (_) => const ResidentsListPage(),
        handler: (req) => switch (req.url.path) {
              '/api/residents' => ok(emptyList),
              '/api/reference/barangays' => ok(brgys),
              '/api/residents/scope' => ok({'scope': 'assigned_barangays', 'barangayIds': [2]}),
              _ => http.Response('{}', 404),
            });
    await tester.tap(find.text('Register a resident'));
    await tester.pumpAndSettle();
    // The list filter above still offers every barangay; the dialog's field shows only "La Union", already chosen.
    final dialog = find.byType(Dialog).evaluate().isNotEmpty ? find.byType(Dialog) : find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text('La Union')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Poblacion 1')), findsNothing);
  });

  testWidgets('staff with no assigned barangays are told so instead of getting the form', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: staffPerms, location: '/app/residents', routePath: '/app/residents',
        page: (_) => const ResidentsListPage(),
        handler: (req) => switch (req.url.path) {
              '/api/residents' => ok(emptyList),
              '/api/reference/barangays' => ok(brgys),
              '/api/residents/scope' => ok({'scope': 'assigned_barangays', 'barangayIds': []}),
              _ => http.Response('{}', 404),
            });
    await tester.tap(find.text('Register a resident'));
    await tester.pumpAndSettle();
    expect(find.textContaining('no assigned barangays yet'), findsOneWidget);
    expect(find.text('Privacy consent (Data Privacy Act of 2012)'), findsNothing);
  });
}
