import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/business/my_business_page.dart';
import 'package:trabaho_ug_asenso/features/training/provider_pages.dart';

import 'business_pages_test.dart' show businessJson, pumpWith;
import 'training_pages_test.dart' show providerJson;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: utf8Json);

const ownerMember = {'id': 'u1', 'display_name': 'Owner Person', 'email': 'owner@example.test', 'position': 'Owner',
  'is_owner': true, 'setup_pending': false, 'status': 'active'};
const pendingStaff = {'id': 'u2', 'display_name': 'Ana Staff', 'email': 'ana@example.test', 'position': 'HR officer',
  'is_owner': false, 'setup_pending': true, 'status': 'active'};
const activeStaff = {'id': 'u3', 'display_name': 'Ben Staff', 'email': 'ben@example.test', 'position': null,
  'is_owner': false, 'setup_pending': false, 'status': 'active'};

Map<String, dynamic> business(List<Map<String, dynamic>> members) => {...businessJson(), 'members': members};

Future<List<http.Request>> pumpBusiness(WidgetTester tester, List<Map<String, dynamic>> members,
        {http.Response Function(http.Request)? extra}) =>
    pumpWith(tester, role: 'employer', perms: ['business.manage_own'], location: '/app/business', routePath: '/app/business',
        page: (_) => const MyBusinessPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/businesses/mine') => ok({'data': [business(members)]}),
              ('GET', '/api/businesses/b1') => ok(business(members)),
              _ => extra?.call(req) ?? http.Response('{}', 404),
            });

void main() {
  testWidgets('owner invites a staff member and is shown the one-time link', (tester) async {
    final requests = await pumpBusiness(tester, [ownerMember], extra: (req) => req.method == 'POST' && req.url.path == '/api/businesses/b1/staff'
        ? ok({'id': 'u2', 'setupLink': 'http://localhost:5173/#/reset-password?token=abc', 'expiresInHours': 72, 'emailStatus': 'skipped'}, 201)
        : http.Response('{}', 404));
    expect(find.textContaining('Only you can sign in for this business'), findsOneWidget);
    await tester.ensureVisible(find.text('Invite staff'));
    await tester.tap(find.text('Invite staff'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), 'Ana Staff');
    await tester.enterText(find.widgetWithText(TextFormField, 'Their own e-mail address'), 'ana@example.test');
    await tester.enterText(find.widgetWithText(TextFormField, 'Position (optional)'), 'HR officer');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.method == 'POST' && r.url.path == '/api/businesses/b1/staff');
    expect(jsonDecode(post.body), {'displayName': 'Ana Staff', 'email': 'ana@example.test', 'position': 'HR officer'});
    expect(find.text('Staff account created'), findsOneWidget);
    expect(find.textContaining('must open it and choose their own password'), findsOneWidget);
    expect(find.text('http://localhost:5173/#/reset-password?token=abc'), findsOneWidget);
  });

  testWidgets('owner manages staff: pending invite gets a new link, active staff can become owner, removal is confirmed', (tester) async {
    final requests = await pumpBusiness(tester, [ownerMember, pendingStaff, activeStaff],
        extra: (req) => req.method == 'DELETE' ? ok({'removed': true, 'accountDeactivated': true}) : http.Response('{}', 404));
    expect(find.textContaining('Invite not accepted yet'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Staff actions').first);
    await tester.tap(find.byTooltip('Staff actions').first);
    await tester.pumpAndSettle();
    expect(find.text('New set-up link'), findsOneWidget);
    expect(find.text('Make owner'), findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove Ana Staff?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE' && r.url.path == '/api/businesses/b1/staff/u2'), hasLength(1));

    await tester.tap(find.byTooltip('Staff actions').last);
    await tester.pumpAndSettle();
    expect(find.text('Make owner'), findsOneWidget);
    expect(find.text('New set-up link'), findsNothing);
  });

  testWidgets('staff see the business but no owner-only buttons', (tester) async {
    await pumpBusiness(tester, [{...ownerMember, 'id': 'u9'}, {...activeStaff, 'id': 'u1'}]);
    expect(find.textContaining('You are staff of this business. Only the owner (Owner Person)'), findsOneWidget);
    expect(find.text('Invite staff'), findsNothing);
    expect(find.text('Upload'), findsNothing);
    expect(find.byTooltip('Remove'), findsNothing);
    expect(find.byTooltip('Staff actions'), findsNothing);
    expect(find.byTooltip('Download'), findsOneWidget); // documents can still be opened
  });

  testWidgets('training institution page has the same staff card', (tester) async {
    await pumpWith(tester, role: 'training_provider', perms: ['training.manage_own'], location: '/app/institution', routePath: '/app/institution',
        page: (_) => const MyInstitutionPage(),
        handler: (req) => switch (req.url.path) {
              '/api/training-providers/mine' => ok({'data': [providerJson(status: 'verified')]}),
              '/api/training-providers/p1' => ok({...providerJson(status: 'verified'), 'members': [ownerMember, pendingStaff]}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Staff accounts'), findsOneWidget);
    expect(find.text('Invite staff'), findsOneWidget);
    expect(find.textContaining('Ana Staff'), findsOneWidget);
  });

  testWidgets('staff card fits a phone screen', (tester) async {
    await pumpBusiness(tester, [
      ownerMember,
      {...pendingStaff, 'display_name': 'Maria Clarissa Dela Cruz-Villanueva', 'email': 'maria.clarissa.delacruz.villanueva@example.test',
       'position': 'Human resources and recruitment officer'},
      activeStaff,
    ]);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Staff accounts'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
