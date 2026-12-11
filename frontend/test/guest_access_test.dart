import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trabaho_ug_asenso/core/api/api_client.dart';
import 'package:trabaho_ug_asenso/core/router.dart';
import 'package:trabaho_ug_asenso/features/auth/auth_controller.dart';

/// Signed-out visitor: the refresh cookie is missing, so the session check fails.
Future<(ProviderContainer, List<String>)> _pumpSignedOut(WidgetTester tester, {int open = 3}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final requests = <String>[];
  final api = ApiClient(
    baseUrl: 'http://api.test',
    httpClient: MockClient((req) async {
      requests.add(req.url.path);
      if (req.url.path == '/api/public/summary') {
        return http.Response(jsonEncode({'vacancies': open, 'openings': open, 'training_programs': 2, 'livelihood_programs': 1, 'barangays': 31}), 200);
      }
      if (req.url.path == '/api/health') return http.Response('{"database":{"connected":true}}', 200);
      return http.Response('{"error":{"code":"UNAUTHORIZED","message":"Sign in first"}}', 401);
    }),
  );
  final container = ProviderContainer(overrides: [apiClientProvider.overrideWithValue(api)]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: Consumer(builder: (_, ref, _) => MaterialApp.router(routerConfig: ref.watch(routerProvider))),
  ));
  await tester.pumpAndSettle();
  return (container, requests);
}

void main() {
  testWidgets('home page shows only the number of open vacancies and asks visitors to register or sign in', (tester) async {
    final (_, requests) = await _pumpSignedOut(tester);
    expect(find.text('3 open vacancies'), findsOneWidget);
    expect(find.text('Create a free profile'), findsWidgets);
    expect(find.widgetWithText(OutlinedButton, 'Sign in'), findsOneWidget);
    expect(requests, isNot(contains('/api/vacancies')));
  });

  for (final path in ['/jobs', '/jobs?q=baker', '/training', '/livelihood', '/map', '/app']) {
    testWidgets('visitor opening $path is sent to sign in, and returned there afterwards', (tester) async {
      final (container, _) = await _pumpSignedOut(tester);
      container.read(routerProvider).go(path);
      await tester.pumpAndSettle();
      final uri = container.read(routerProvider).routerDelegate.currentConfiguration.uri;
      expect(uri.path, '/login');
      expect(uri.queryParameters['from'], path);
      if (path != '/app') expect(find.textContaining('Sign in to see jobs, training and livelihood programmes'), findsOneWidget);
    });
  }

  testWidgets('the referral-slip check also needs an account, and keeps the slip code through sign-in', (tester) async {
    final (container, _) = await _pumpSignedOut(tester);
    container.read(routerProvider).go('/verify-referral?code=ABCDE23456');
    await tester.pumpAndSettle();
    final uri = container.read(routerProvider).routerDelegate.currentConfiguration.uri;
    expect(uri.path, '/login');
    expect(uri.queryParameters['from'], '/verify-referral?code=ABCDE23456');
  });

  for (final path in ['/about', '/privacy']) {
    testWidgets('$path is public', (tester) async {
      final (container, _) = await _pumpSignedOut(tester);
      container.read(routerProvider).go(path);
      await tester.pumpAndSettle();
      expect(container.read(routerProvider).routerDelegate.currentConfiguration.uri.path, path);
    });
  }

  testWidgets('home page figures come from the public summary', (tester) async {
    final (_, requests) = await _pumpSignedOut(tester, open: 1);
    expect(requests, contains('/api/public/summary'));
    expect(find.text('job vacancy'), findsOneWidget); // singular for 1
    expect(find.text('training programmes'), findsOneWidget); // 2
    expect(find.text('livelihood programme'), findsOneWidget); // 1
    expect(find.textContaining('all 31 barangays'), findsOneWidget);
  });
}
