import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/map/map_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> feature(String layer, double lat, double lng, List<Map<String, dynamic>> items) => {
      'type': 'Feature',
      'geometry': {'type': 'Point', 'coordinates': [lng, lat]},
      'properties': {'layer': layer, 'count': items.length, 'items': items},
    };

void main() {
  testWidgets('public map shows pins, opens the items at a pin, and reports unmapped listings', (tester) async {
    final requests = await pumpWith(tester, role: 'resident', perms: [], location: '/map', routePath: '/map',
        page: (_) => const PublicMapPage(),
        handler: (req) => ok({
              'type': 'FeatureCollection',
              'features': [
                feature('jobs', 9.12, 125.53, [
                  {'id': 'v1', 'title': 'Test Job A', 'subtitle': 'Test Biz', 'link': '/jobs/v1'},
                  {'id': 'v2', 'title': 'Test Job B', 'subtitle': 'Test Biz', 'link': '/jobs/v2'},
                ]),
                feature('services', 9.13, 125.54, [
                  {'id': 's1', 'title': 'Test PESO Office', 'subtitle': 'Mon–Fri', 'locationType': 'peso_office', 'link': null},
                ]),
              ],
              'unmapped': {'jobs': 3, 'training': 0, 'livelihood': 0, 'services': 0},
            }));
    expect(find.textContaining('3 open jobs without a verified location'), findsOneWidget);
    expect(find.text('2'), findsOneWidget); // count badge on the shared pin
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(find.text('Test Job A'), findsOneWidget);
    expect(find.text('2 at this location'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // dismiss sheet
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, 'Service points'));
    await tester.pumpAndSettle();
    expect(requests.last.url.queryParameters['layers'], 'jobs,training,livelihood');
  });

  testWidgets('PESO verifies a pending pin', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['locations.manage'], location: '/app/map', routePath: '/app/map',
        page: (_) => const MapAdminPage(),
        handler: (req) => switch ((req.method, req.url.path)) {
              ('GET', '/api/map/pins/pending') => ok({
                  'data': [
                    {'entity_type': 'business', 'id': 'b1', 'label': 'Test Biz', 'kind': 'business', 'address': 'Test St',
                     'latitude': 9.12, 'longitude': 125.53, 'updated_at': '2026-12-01T00:00:00Z'},
                  ],
                  'total': 1,
                }),
              ('POST', '/api/map/pins/decision') => ok({'decision': 'verify'}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('Test Biz'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.method == 'POST' && r.url.path == '/api/map/pins/decision').body),
        {'entityType': 'business', 'id': 'b1', 'decision': 'verify'});
  });

  testWidgets('barangay overview suppresses small counts and explains missing centre points', (tester) async {
    await pumpWith(tester, role: 'peso_officer', perms: ['analytics.view_citywide'], location: '/app/map/barangays', routePath: '/app/map/barangays',
        page: (_) => const BarangayOverviewPage(),
        handler: (_) => ok({
              'threshold': 5,
              'rows': [
                {'id': 1, 'name': 'Test Barangay', 'latitude': null, 'longitude': null, 'residents': null, 'residents_suppressed': true,
                 'jobseekers': 0, 'jobseekers_suppressed': false, 'open_vacancies': 3, 'openings': 6, 'open_training': 1, 'service_points': 0},
              ],
            }));
    expect(find.text('<5'), findsOneWidget);
    expect(find.textContaining('have not been entered from an official source'), findsOneWidget);
    expect(find.text('Centre point'), findsNothing); // only for reference.manage
  });
}
