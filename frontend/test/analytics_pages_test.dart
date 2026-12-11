import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/analytics/analytics_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

Map<String, dynamic> overview(String scope) => {
      'scope': scope, 'barangays': 'all', 'period': {'from': '2026-11-07', 'to': '2026-12-06'}, 'threshold': 5,
      'residents': {
        'registered': 1234, 'jobseekers': 800, 'newInPeriod': null, 'excludedNonLive': 3,
        'byEmploymentStatus': [{'key': 'unemployed', 'count': 700}, {'key': 'student', 'count': null}],
      },
      'jobs': {'openVacancies': 12, 'openings': 30, 'verifiedEmployers': 9, 'vacanciesPublished': 4, 'applications': 57, 'hiresReported': 6},
      'training': {'openProgrammes': 2, 'applications': 15, 'completions': 0},
      'livelihood': {'openProgrammes': 1, 'applications': 8, 'assisted': null},
      'referrals': {'created': 20, 'active': 11, 'closedSuccess': 3, 'closedUnsuccessful': 1, 'successRate': null, 'closedInPeriod': null},
      'outcomes': {'confirmedByType': [{'key': 'hired', 'count': 6}], 'confirmedTotal': 6, 'pendingReview': 2},
    };

void main() {
  testWidgets('tiles show real figures, "<5" for hidden ones; period filter is sent; trends switch to a table', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['analytics.view_citywide'], location: '/app/analytics',
        routePath: '/app/analytics', page: (_) => const AnalyticsPage(),
        handler: (req) => switch (req.url.path) {
              '/api/analytics/overview' => ok(overview('citywide')),
              '/api/analytics/trends' => ok({
                  'scope': 'citywide', 'threshold': 5, 'months': ['2026-11', '2026-12'],
                  'series': {
                    'registrations': [10, 4], 'applications': [30, null], 'hires': [2, 1], 'referrals': [5, 5],
                    'confirmed_outcomes': [0, 6], 'vacancies_published': [3, 1],
                  },
                }),
              '/api/reference/barangays' => ok({'data': [{'id': 1, 'name': 'Test Barangay'}]}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('1,234'), findsOneWidget);
    expect(find.text('<5'), findsWidgets);
    expect(find.textContaining('3 demo/test resident records excluded'), findsOneWidget);
    expect(find.text('needs at least 5 closed in period'), findsOneWidget);
    expect(find.text('Barangay (all if empty)'), findsOneWidget);
    expect(find.text('Total 30 + hidden months · highest month 30'), findsOneWidget);

    await tester.tap(find.text('Last 90 days'));
    await tester.pumpAndSettle();
    final q = requests.where((r) => r.url.path == '/api/analytics/overview').last.url.queryParameters;
    final days = DateTime.parse(q['to']!).difference(DateTime.parse(q['from']!)).inDays;
    expect(days, 89);

    await tester.tap(find.text('Show as table'));
    await tester.pumpAndSettle();
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Nov 26'), findsOneWidget);
  });

  testWidgets('barangay staff get no barangay picker; a staff member without barangays sees the note', (tester) async {
    await pumpWith(tester, role: 'barangay_staff', perms: ['analytics.view_barangay'], location: '/app/analytics', routePath: '/app/analytics',
        page: (_) => const AnalyticsPage(),
        handler: (req) => switch (req.url.path) {
              '/api/analytics/overview' => ok({'scope': 'barangays', 'barangays': [], 'threshold': 5, 'note': 'You have no assigned barangays yet.'}),
              '/api/analytics/trends' => ok({'scope': 'barangays', 'barangays': [], 'threshold': 5, 'months': [], 'series': {}}),
              _ => http.Response('{}', 404),
            });
    expect(find.text('You have no assigned barangays yet.'), findsOneWidget);
    expect(find.text('Barangay (all if empty)'), findsNothing);
  });

  test('period ranges', () {
    final today = DateTime(2026, 12, 6);
    expect(periodRange('30d', today), ('2026-11-07', '2026-12-06'));
    expect(periodRange('ytd', today), ('2026-01-01', '2026-12-06'));
    expect(periodRange('12m', today), ('2025-12-07', '2026-12-06'));
  });
}
