import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/jobs/jobs_pages.dart';
import 'package:trabaho_ug_asenso/features/matching/matching_pages.dart';

import 'business_pages_test.dart' show pumpWith;
import 'job_pages_test.dart' show vacancyJson;

const weights = {'skills': 0.4, 'education': 0.2, 'experience': 0.15, 'location': 0.15, 'preference': 0.1};

Map<String, dynamic> matchJson({double score = 0.82, List<String> unmet = const []}) => {
      'score': score,
      'components': {'skills': 0.75, 'education': 1, 'experience': 1, 'location': 0.8, 'preference': 0.5},
      'meetsMandatory': unmet.isEmpty,
      'explanation': {
        'matchedSkills': [{'skillId': 3, 'name': 'Baking', 'mandatory': true, 'required': 2, 'have': 3}],
        'partialSkills': [{'skillId': 4, 'name': 'Cashiering', 'mandatory': false, 'required': 2, 'have': 1}],
        'missingSkills': [{'skillId': 5, 'name': 'Driving', 'mandatory': false, 'required': 1, 'have': null}],
        'unmetMandatory': unmet,
        'reasons': {
          'skills': ['You have 1 of 3 listed skills at the required level.'],
          'education': ['No minimum education is required.'],
          'experience': ['No minimum experience is required.'],
          'location': ['The workplace is within your city.'],
          'preference': ['Add your job preferences to your profile for better matches.'],
        },
      },
    };

void main() {
  testWidgets('resident sees ranked recommendations with explanation and hints', (tester) async {
    await pumpWith(
      tester,
      role: 'resident',
      perms: ['recommendations.view_own', 'jobs.apply'],
      location: '/app/recommendations',
      routePath: '/app/recommendations',
      page: (_) => const RecommendationsPage(),
      handler: (req) => http.Response(jsonEncode({
        'weights': weights, 'minScore': 0.3, 'openVacancies': 4, 'totalMatches': 1,
        'hints': ['Add work experience, including informal or part-time work.'],
        'results': [{...matchJson(unmet: ['Skill: Baking (Intermediate or higher)']), 'vacancy': vacancyJson()}],
      }), 200),
    );
    expect(find.text('Test Baker'), findsOneWidget);
    expect(find.text('82%'), findsOneWidget);
    expect(find.text('1 of 4 open vacancies match you at 30% or more.'), findsOneWidget);
    expect(find.textContaining('Add work experience'), findsOneWidget);
    expect(find.text('1 strict requirement not yet met'), findsOneWidget);
    expect(find.textContaining('never decide who is hired'), findsOneWidget);

    await tester.tap(find.text('Why this match?'));
    await tester.pumpAndSettle();
    expect(find.text('Skills (40% weight)'), findsOneWidget);
    expect(find.textContaining('Driving'), findsOneWidget);
    expect(find.text('Skills you would need'), findsOneWidget);
  });

  testWidgets('empty profile with no matches explains why', (tester) async {
    await pumpWith(
      tester,
      role: 'resident',
      perms: ['recommendations.view_own'],
      location: '/app/recommendations',
      routePath: '/app/recommendations',
      page: (_) => const RecommendationsPage(),
      handler: (req) => http.Response(jsonEncode({
        'weights': weights, 'minScore': 0.3, 'openVacancies': 0, 'totalMatches': 0, 'hints': [], 'results': [],
      }), 200),
    );
    expect(find.textContaining('no open vacancies'), findsOneWidget);
  });

  testWidgets('job page shows "How your profile matches" for residents', (tester) async {
    await pumpWith(
      tester,
      role: 'resident',
      perms: ['recommendations.view_own', 'jobs.apply'],
      location: '/jobs/v1',
      routePath: '/jobs/:id',
      page: (s) => JobDetailPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => switch (req.url.path) {
        '/api/vacancies/v1' => http.Response(jsonEncode(vacancyJson()), 200),
        '/api/matching/me/jobs/v1' => http.Response(jsonEncode({...matchJson(), 'weights': weights}), 200),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.text('How your profile matches'), findsOneWidget);
    expect(find.text('Skills you have'), findsOneWidget);
  });

  testWidgets('staff candidate list shows the referral-only notice', (tester) async {
    await pumpWith(
      tester,
      role: 'peso_officer',
      perms: ['referrals.create'],
      location: '/app/matching/vacancies/v1',
      routePath: '/app/matching/vacancies/:id',
      page: (s) => VacancyCandidatesPage(vacancyId: s.pathParameters['id']!),
      handler: (req) => http.Response(jsonEncode({
        'vacancy': vacancyJson(), 'weights': weights, 'minScore': 0.3, 'residentsConsidered': 12,
        'data': [{...matchJson(), 'resident_id': 'r1', 'first_name': 'Test', 'last_name': 'Resident', 'barangay_name': 'Calamba',
                  'employment_status': 'unemployed', 'has_applied': true}],
      }), 200),
    );
    expect(find.textContaining('Do not share this list with employers'), findsOneWidget);
    expect(find.text('Test Resident'), findsOneWidget);
    expect(find.text('Already applied'), findsOneWidget);
    expect(find.text('1 shown of 12 residents considered (minimum 30%).'), findsOneWidget);
  });

  testWidgets('admin runs the KNN comparison and sees aggregate metrics only', (tester) async {
    final requests = await pumpWith(
      tester,
      role: 'super_admin',
      perms: ['matching.configure'],
      location: '/app/admin/matching',
      routePath: '/app/admin/matching',
      page: (_) => const MatchingSettingsPage(),
      handler: (req) => switch ((req.method, req.url.path)) {
        ('GET', '/api/matching/settings') => http.Response(jsonEncode({'weights': weights, 'minScore': 0.3, 'version': 'weighted-1.0'}), 200),
        ('GET', '/api/matching/knn/status') => http.Response(jsonEncode({'available': true, 'algorithm': 'knn-cosine', 'version': 'knn-0.1-experimental'}), 200),
        ('POST', '/api/matching/evaluate') => http.Response(jsonEncode({
            'k': 5, 'evaluated': 12, 'openVacancies': 4, 'skippedInsufficientProfile': 3, 'knnLatencyMs': 40,
            'metrics': {'overlapAtK': 0.6, 'top1Agreement': 0.5, 'meanWeightedScoreOfWeightedTopK': 0.7, 'meanWeightedScoreOfKnnTopK': 0.6,
                        'mandatoryMetRateWeightedTopK': 0.9, 'mandatoryMetRateKnnTopK': 0.7, 'meanKnnSimilarity': 0.55},
            'note': 'Fewer than 30 residents were compared — too few to draw conclusions.',
          }), 200, headers: {'content-type': 'application/json; charset=utf-8'}),
        _ => http.Response('{}', 404),
      },
    );
    expect(find.text('ML service online'), findsOneWidget);
    await tester.tap(find.text('Run comparison'));
    await tester.pumpAndSettle();
    expect(jsonDecode(requests.singleWhere((r) => r.url.path == '/api/matching/evaluate').body), {'k': 5});
    expect(find.textContaining('12 residents compared'), findsOneWidget);
    expect(find.text('Same first choice'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.textContaining('too few to draw conclusions'), findsOneWidget);
  });

  testWidgets('comparison is disabled when the ML service is offline', (tester) async {
    await pumpWith(
      tester,
      role: 'super_admin',
      perms: ['matching.configure'],
      location: '/app/admin/matching',
      routePath: '/app/admin/matching',
      page: (_) => const MatchingSettingsPage(),
      handler: (req) => switch (req.url.path) {
        '/api/matching/settings' => http.Response(jsonEncode({'weights': weights, 'minScore': 0.3, 'version': 'weighted-1.0'}), 200),
        _ => http.Response(jsonEncode({'available': false, 'configured': true, 'reason': 'The ML service is not reachable.'}), 200),
      },
    );
    expect(find.text('ML service offline'), findsOneWidget);
    final btn = tester.widget<ButtonStyleButton>(find.ancestor(of: find.text('Run comparison'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
    expect(btn.onPressed, isNull);
  });

  testWidgets('admin must make weights total 100% before saving', (tester) async {
    final requests = await pumpWith(
      tester,
      role: 'super_admin',
      perms: ['matching.configure'],
      location: '/app/admin/matching',
      routePath: '/app/admin/matching',
      page: (_) => const MatchingSettingsPage(),
      handler: (req) => switch (req.method) {
        'GET' => http.Response(jsonEncode({'weights': weights, 'minScore': 0.3, 'version': 'weighted-1.0'}), 200),
        _ => http.Response(req.body, 200),
      },
    );
    expect(find.text('Total: 100%'), findsOneWidget);
    // Drag the first (skills) slider to change the total away from 100.
    await tester.drag(find.byType(Slider).first, const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(find.text('The weights must add up to exactly 100%.'), findsOneWidget);
    final save = tester.widget<ButtonStyleButton>(find.ancestor(of: find.text('Save settings'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
    expect(save.onPressed, isNull);

    await tester.tap(find.text('Reset to defaults'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save settings'));
    await tester.pumpAndSettle();
    final put = requests.singleWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.body), {'weights': weights, 'minScore': 0.3});
  });
}
