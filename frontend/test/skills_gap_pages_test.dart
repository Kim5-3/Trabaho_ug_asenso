import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/skills_gap/skills_gap_pages.dart';

import 'business_pages_test.dart' show pumpWith;

const utf8Json = {'content-type': 'application/json; charset=utf-8'};

Map<String, dynamic> gapJson({List<Map<String, dynamic>> training = const [], bool trainingOpen = false}) => {
      'basis': 'interests', 'vacancy': null, 'targetCount': 3, 'readyCount': 1,
      'skills': [
        {'skillId': 2, 'name': 'Baking', 'currentLevel': 1, 'suggestedLevel': 3, 'demandCount': 2, 'mandatoryCount': 2,
         'unlocks': 1, 'openings': 4, 'training': training},
        {'skillId': 3, 'name': 'Driving', 'currentLevel': null, 'suggestedLevel': 1, 'demandCount': 1, 'mandatoryCount': 1,
         'unlocks': 0, 'openings': 1, 'training': []},
      ],
      'strengths': [{'skillId': 1, 'name': 'Cashiering', 'level': 3, 'demandCount': 2}],
      'education': {'targetsAboveYourLevel': 1, 'blocking': 1},
      'experience': {'targetsNeedingMore': 0, 'blocking': 0},
      'trainingProgrammesOpen': trainingOpen,
      'hints': [],
    };

void main() {
  testWidgets('resident sees ranked gaps, unlock counts, strengths and honest training state', (tester) async {
    await pumpWith(
      tester,
      role: 'resident',
      perms: ['recommendations.view_own'],
      location: '/app/skills-gap',
      routePath: '/app/skills-gap',
      page: (_) => const SkillsGapPage(),
      handler: (req) => http.Response(jsonEncode(gapJson()), 200, headers: utf8Json),
    );
    expect(find.text('You already meet every strict requirement for 1 of 3 vacancies.'), findsOneWidget);
    expect(find.textContaining('1 require a higher education level'), findsOneWidget);
    expect(find.textContaining('Cashiering · 2 jobs'), findsOneWidget);
    expect(find.text('Opens 1 job'), findsOneWidget);
    expect(find.textContaining('Your level: Basic  →  needed: Advanced'), findsOneWidget);
    expect(find.textContaining('Your level: Not yet'), findsOneWidget);
    expect(find.textContaining('Training programmes will appear here once providers publish them'), findsNWidgets(2));
  });

  testWidgets('training suggestions are listed when available', (tester) async {
    await pumpWith(
      tester,
      role: 'resident',
      perms: ['recommendations.view_own'],
      location: '/app/skills-gap',
      routePath: '/app/skills-gap',
      page: (_) => const SkillsGapPage(),
      handler: (req) => http.Response(jsonEncode(gapJson(trainingOpen: true, training: [
        {'id': 't1', 'title': 'Test Bread Course', 'provider_name': 'Test Provider', 'start_date': '2027-01-10', 'delivery_mode': 'in_person',
         'fee': 0, 'application_deadline': '2027-01-05', 'barangay_name': null},
      ])), 200, headers: utf8Json),
    );
    expect(find.text('Test Bread Course'), findsOneWidget);
    expect(find.textContaining('Test Provider · starts Jan 10 · free'), findsOneWidget);
    expect(find.textContaining('No open training programme lists this skill right now'), findsOneWidget); // Driving
  });

  testWidgets('staff overview suppresses small counts', (tester) async {
    await pumpWith(
      tester,
      role: 'peso_officer',
      perms: ['analytics.view_citywide'],
      location: '/app/skills-demand',
      routePath: '/app/skills-demand',
      page: (_) => const SkillsDemandPage(),
      handler: (req) => switch (req.url.path) {
        '/api/reference/barangays' => http.Response(jsonEncode({'data': [{'id': 1, 'name': 'Test Barangay'}]}), 200),
        _ => http.Response(jsonEncode({
            'barangays': 'all', 'threshold': 5, 'openVacancies': 2, 'totalJobseekers': 7, 'totalJobseekersSuppressed': false,
            'rows': [
              {'skillId': 1, 'name': 'Baking', 'vacancies': 2, 'mandatoryVacancies': 1, 'openings': 12, 'minLevel': 2,
               'qualifiedResidents': null, 'qualifiedSuppressed': true, 'trainingProgrammes': 0},
              {'skillId': 2, 'name': 'Driving', 'vacancies': 1, 'mandatoryVacancies': 1, 'openings': 2, 'minLevel': 1,
               'qualifiedResidents': 5, 'qualifiedSuppressed': false, 'trainingProgrammes': 1},
            ],
          }), 200),
      },
    );
    expect(find.text('2 open vacancies · 7 open-to-work residents'), findsOneWidget);
    expect(find.text('<5'), findsOneWidget);
    expect(find.text('2 (1)'), findsOneWidget);
    expect(find.text('Whole city'), findsOneWidget);
    expect(find.textContaining('shown as "<5" to protect privacy'), findsOneWidget);
  });

  testWidgets('unassigned barangay staff see the assignment note', (tester) async {
    await pumpWith(
      tester,
      role: 'barangay_staff',
      perms: ['analytics.view_barangay'],
      location: '/app/skills-demand',
      routePath: '/app/skills-demand',
      page: (_) => const SkillsDemandPage(),
      handler: (req) => switch (req.url.path) {
        '/api/reference/barangays' => http.Response(jsonEncode({'data': []}), 200),
        _ => http.Response(jsonEncode({'barangays': [], 'threshold': 5, 'totalJobseekers': 0, 'openVacancies': 0, 'rows': [],
            'note': 'You have no assigned barangays yet. Ask an administrator to assign them.'}), 200),
      },
    );
    expect(find.textContaining('no assigned barangays'), findsOneWidget);
    expect(find.byType(DataTable), findsNothing);
  });
}
