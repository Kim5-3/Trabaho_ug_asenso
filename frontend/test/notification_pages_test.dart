import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/dashboard/account_page.dart';
import 'package:trabaho_ug_asenso/features/notifications/notification_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> n(String id, String title, {bool read = false, String? link}) => {
      'id': id, 'type': 'test', 'title': title, 'body': '$title body', 'link': link,
      'read_at': read ? '2026-12-01T00:00:00Z' : null, 'created_at': DateTime.now().toUtc().toIso8601String(),
    };

void main() {
  testWidgets('inbox lists notifications, shows the unread badge, marks one and all as read', (tester) async {
    var unread = 2;
    final requests = await pumpWith(tester, role: 'resident', perms: ['jobs.apply'], location: '/app/notifications', routePath: '/app/notifications',
        page: (_) => const NotificationsPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/notifications/unread-count') => ok({'unread': unread}),
              ('GET', '/api/notifications') => ok({
                  'data': [n('n1', 'Referral update'), n('n2', 'Interview set', link: null), n('n3', 'Old news', read: true)],
                  'total': 3, 'unread': unread,
                }),
              ('POST', '/api/notifications/n1/read') => () {
                  unread = 1;
                  return ok({'unread': 1});
                }(),
              ('POST', '/api/notifications/read-all') => () {
                  unread = 0;
                  return ok({'unread': 0});
                }(),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Referral update'), findsOneWidget);
    expect(find.text('Unread (2)'), findsOneWidget);
    expect(find.byTooltip('Notifications (2 unread)'), findsOneWidget);

    await tester.tap(find.text('Referral update'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.method == 'POST' && r.url.path == '/api/notifications/n1/read'), isTrue);
    expect(find.byTooltip('Notifications (1 unread)'), findsOneWidget);

    await tester.tap(find.text('Mark all as read'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.url.path == '/api/notifications/read-all'), isTrue);
    expect(find.byTooltip('Notifications'), findsOneWidget);
  });

  testWidgets('account page: e-mail copies toggle, with a notice when the server cannot send e-mail', (tester) async {
    var enabled = false;
    final requests = await pumpWith(tester, role: 'resident', perms: ['jobs.apply'], location: '/app/account', routePath: '/app/account',
        page: (_) => const AccountPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/notifications/settings') => ok({'emailEnabled': enabled, 'emailAvailable': false}),
              ('PUT', '/api/notifications/settings') => () {
                  enabled = (jsonDecode(req.body) as Map)['emailEnabled'] as bool;
                  return ok({'emailEnabled': enabled, 'emailAvailable': false});
                }(),
              _ => http.Response('{}', 404),
            });
    expect(find.textContaining('E-mail sending is not set up'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.method == 'PUT').body), {'emailEnabled': true});
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  testWidgets('announcement: in-app links only, recipients must be confirmed, then it is sent', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['notifications.broadcast'], location: '/app/announcements',
        routePath: '/app/announcements', page: (_) => const AnnouncementsPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/notifications/announcements') => ok({'data': [], 'total': 0}),
              ('GET', '/api/notifications/announcements/recipients') => ok({'recipients': 12}),
              ('GET', '/api/reference/barangays') => ok({'data': [{'id': 1, 'name': 'Test Barangay'}]}),
              ('POST', '/api/notifications/announcements') => http.Response('{"id":"a1"}', 201, headers: utf8Json),
              _ => http.Response('{}', 404),
            });
    expect(find.text('No announcements sent yet.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'New announcement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Title'), 'Job fair');
    await tester.enterText(find.widgetWithText(TextFormField, 'Message'), 'Friday at the plaza.');
    await tester.enterText(find.widgetWithText(TextFormField, 'Link to a page of this site (optional)'), 'https://example.test');
    await tester.tap(find.widgetWithText(FilledButton, 'Send'));
    await tester.pumpAndSettle();
    expect(find.text('Start with "/" (a page of this site)'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Link to a page of this site (optional)'), '/jobs');
    await tester.tap(find.widgetWithText(FilledButton, 'Send'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tick the box'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST' && r.url.path == '/api/notifications/announcements'), isEmpty);

    await tester.tap(find.text('Send to 12 accounts'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.method == 'POST' && r.url.path == '/api/notifications/announcements').body), {
      'title': 'Job fair', 'body': 'Friday at the plaza.', 'link': '/jobs', 'audience': 'residents', 'barangayId': null,
    });
  });
}
