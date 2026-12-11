import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/reports/report_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};
http.Response ok(Object body) => http.Response(jsonEncode(body), 200, headers: utf8Json);

final catalog = {
  'data': [
    {'type': 'summary', 'title': 'Period summary', 'description': 'd', 'personalData': false},
    {'type': 'outcomes', 'title': 'Confirmed outcomes', 'description': 'd', 'personalData': true},
    {'type': 'skills_demand', 'title': 'Skills demand', 'description': 'd', 'personalData': false},
  ],
};

Map<String, dynamic> report(String type, {bool personal = false, List<List<Object?>> rows = const [], bool truncated = false}) => {
      'type': type, 'title': 'Title $type', 'description': 'About $type', 'personalData': personal,
      'period': type == 'skills_demand' ? null : {'from': '2026-11-07', 'to': '2026-12-06'},
      'barangay': null, 'generatedAt': '2026-12-06T02:00:00.000Z', 'generatedBy': 'PESO User',
      'note': personal ? 'Contains personal data (RA 10173).' : 'Live records only.',
      'columns': ['Name', 'Count'], 'rows': rows, 'totalRows': truncated ? 900 : rows.length, 'truncated': truncated,
    };

http.Response Function(http.Request) handler({bool truncated = false}) => (req) => switch (req.url.path) {
      '/api/reports' => ok(catalog),
      '/api/reports/summary' => ok(report('summary', rows: [['Open vacancies', 12], ['Applications', 'fewer than 5 (hidden)']])),
      '/api/reports/outcomes' => ok(report('outcomes', personal: true, rows: [['Ana Cruz', 1]], truncated: truncated)),
      '/api/reports/skills_demand' => ok(report('skills_demand')),
      '/api/reference/barangays' => ok({'data': [{'id': 1, 'name': 'Test Barangay'}]}),
      _ => http.Response('{}', 404),
    };

void main() {
  testWidgets('shows the summary by default; switching report and period refetches with the right query', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['reports.export'], location: '/app/reports',
        routePath: '/app/reports', page: (_) => const ReportsPage(), handler: handler());
    expect(find.text('Title summary'), findsOneWidget);
    expect(find.text('Open vacancies'), findsOneWidget);
    expect(find.text('fewer than 5 (hidden)'), findsOneWidget);
    expect(find.text('2 rows'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget); // the personal-data report is marked

    await tester.tap(find.text('Last 90 days'));
    await tester.pumpAndSettle();
    final q = requests.where((r) => r.url.path == '/api/reports/summary').last.url.queryParameters;
    expect(DateTime.parse(q['to']!).difference(DateTime.parse(q['from']!)).inDays, 89);
    expect(q.containsKey('format'), isFalse);

    await tester.tap(find.text('Confirmed outcomes'));
    await tester.pumpAndSettle();
    expect(find.text('Contains personal data (RA 10173).'), findsOneWidget);
    expect(find.text('Ana Cruz'), findsOneWidget);
  });

  testWidgets('skills demand has no period picker; Download CSV asks for format=csv', (tester) async {
    final requests = await pumpWith(tester, role: 'peso_officer', perms: ['reports.export'], location: '/app/reports',
        routePath: '/app/reports', page: (_) => const ReportsPage(), handler: handler());
    await tester.tap(find.text('Skills demand'));
    await tester.pumpAndSettle();
    expect(find.text('Last 90 days'), findsNothing);
    expect(find.text('No records for this period.'), findsOneWidget);

    await tester.tap(find.text('Download CSV'));
    await tester.pumpAndSettle();
    final dl = requests.where((r) => r.url.queryParameters['format'] == 'csv').toList();
    expect(dl, hasLength(1));
    expect(dl.single.url.path, '/api/reports/skills_demand');

    await tester.tap(find.text('Printable view'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.url.queryParameters['format'] == 'html'), hasLength(1));
  });

  testWidgets('a capped preview says how many rows the download has', (tester) async {
    await pumpWith(tester, role: 'peso_officer', perms: ['reports.export'], location: '/app/reports',
        routePath: '/app/reports', page: (_) => const ReportsPage(), handler: handler(truncated: true));
    await tester.tap(find.text('Confirmed outcomes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Showing the first 1 of 900 rows'), findsOneWidget);
  });
}
