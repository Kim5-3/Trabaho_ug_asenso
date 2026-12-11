import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trabaho_ug_asenso/core/api/api_client.dart';
import 'package:trabaho_ug_asenso/features/auth/auth_controller.dart';
import 'package:trabaho_ug_asenso/features/profile/profile_page.dart';

Map<String, dynamic> profileJson({bool withEducation = true}) => {
      'profile': {
        'id': 'u1', 'first_name': 'Maria', 'middle_name': null, 'last_name': 'Santos', 'suffix': null,
        'birth_date': '1998-04-15', 'sex': 'female', 'barangay_id': 1, 'barangay_name': 'Calamba',
        'street_address': 'Purok 3', 'employment_status': 'unemployed', 'education_level_id': 4,
        'education_level_name': 'Senior High School graduate', 'headline': 'Data entry and computer literate',
        'preferred_location': 'within_city', 'expected_salary_min': 12000, 'work_arrangement': 'onsite',
        'preferred_employment_types': ['full_time'], 'open_to_work': true, 'share_profile_with_employers': true,
        'email': 'maria@example.test', 'phone': '09171234567', 'data_origin': 'test',
      },
      'skills': [
        {'skill_id': 2, 'name': 'Data entry', 'category': 'Digital', 'proficiency': 3, 'years_experience': null, 'source': 'self_declared'},
      ],
      'education': withEducation
          ? [
              {'id': 'e1', 'education_level_id': 4, 'education_level_name': 'Senior High School graduate',
               'school_name': 'Cabadbaran City NHS', 'course': 'ICT', 'year_started': 2012, 'year_ended': 2016, 'is_completed': true},
            ]
          : [],
      'experience': [],
      'certifications': [
        {'id': 'c1', 'name': 'CSS NC II', 'issuing_body': null, 'credential_number': null,
         'issued_date': '2020-02-01', 'expiry_date': null, 'verification_status': 'pending'},
      ],
      'preferredCategories': [],
      'experienceMonthsTotal': 0,
      'completeness': {
        'percent': withEducation ? 70 : 60,
        'missing': [
          {'key': 'skills', 'hint': 'Add at least 3 skills'},
          {'key': 'experience', 'hint': 'Add any work experience, including informal or family work'},
        ],
      },
    };

void main() {
  testWidgets('profile page renders server data and deletes an entry through the API', (tester) async {
    tester.view.physicalSize = const Size(1400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final requests = <String>[];
    final api = ApiClient(
      baseUrl: 'http://api.test',
      httpClient: MockClient((req) async {
        requests.add('${req.method} ${req.url.path}');
        if (req.url.path == '/api/auth/refresh') {
          return http.Response(jsonEncode({
            'accessToken': 't',
            'user': {'id': 'u1', 'email': 'maria@example.test', 'display_name': 'Maria Santos', 'role': 'resident',
                     'permissions': ['profile.manage_own'], 'email_verified_at': '2026-01-01'},
          }), 200);
        }
        if (req.method == 'DELETE' && req.url.path == '/api/residents/me/profile/education/e1') {
          return http.Response(jsonEncode(profileJson(withEducation: false)), 200);
        }
        if (req.url.path == '/api/residents/me/profile') return http.Response(jsonEncode(profileJson()), 200);
        if (req.url.path == '/api/health') return http.Response('{"database":{"connected":true}}', 200);
        return http.Response('{"error":{"code":"NOT_FOUND","message":"nope"}}', 404);
      }),
    );

    final router = GoRouter(initialLocation: '/app/profile', routes: [
      GoRoute(path: '/app/profile', builder: (_, _) => const ProfilePage()),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Profile completeness'), findsOneWidget);
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('Add at least 3 skills'), findsOneWidget);
    // Once in the profile header and once in the navigation sidebar (signed-in user).
    expect(find.text('Maria Santos'), findsNWidgets(2));
    expect(find.text('Data entry · Advanced'), findsOneWidget);
    expect(find.text('Not yet verified'), findsOneWidget);
    expect(find.text('Cabadbaran City NHS'), findsOneWidget);

    // Delete the education entry: confirm dialog → DELETE request → list updates from server response.
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline).first);
    await tester.pumpAndSettle();
    expect(find.text('Delete entry?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(requests, contains('DELETE /api/residents/me/profile/education/e1'));
    expect(find.text('Cabadbaran City NHS'), findsNothing);
    expect(find.text('60%'), findsOneWidget);
  });
}
