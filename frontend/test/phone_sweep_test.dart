// Layout sweep at phone width (390 × 844): every main page, with the API returning empty lists. Fails on any overflow or
// exception while building. Complements phone_layout_test.dart (which renders realistic data for the staff/admin pages).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trabaho_ug_asenso/features/applications/my_applications_pages.dart';
import 'package:trabaho_ug_asenso/features/auth/auth_pages.dart';
import 'package:trabaho_ug_asenso/features/business/my_business_page.dart';
import 'package:trabaho_ug_asenso/features/business/verification_pages.dart';
import 'package:trabaho_ug_asenso/features/certificates/certificates_page.dart';
import 'package:trabaho_ug_asenso/features/dashboard/dashboard_page.dart';
import 'package:trabaho_ug_asenso/features/jobs/jobs_pages.dart';
import 'package:trabaho_ug_asenso/features/landing/landing_page.dart';
import 'package:trabaho_ug_asenso/features/livelihood/livelihood_pages.dart';
import 'package:trabaho_ug_asenso/features/map/map_pages.dart';
import 'package:trabaho_ug_asenso/features/matching/matching_pages.dart';
import 'package:trabaho_ug_asenso/features/notifications/notification_pages.dart';
import 'package:trabaho_ug_asenso/features/profile/profile_page.dart';
import 'package:trabaho_ug_asenso/features/referrals/referral_pages.dart';
import 'package:trabaho_ug_asenso/features/residents/residents_pages.dart';
import 'package:trabaho_ug_asenso/features/skills_gap/skills_gap_pages.dart';
import 'package:trabaho_ug_asenso/features/training/program_pages.dart';
import 'package:trabaho_ug_asenso/features/training/provider_pages.dart';
import 'package:trabaho_ug_asenso/features/training/training_public_pages.dart';
import 'package:trabaho_ug_asenso/features/vacancies/employer_vacancies_pages.dart';
import 'package:trabaho_ug_asenso/features/vacancies/review_pages.dart';

import 'business_pages_test.dart' show pumpWith;
import 'certificates_page_test.dart' show residentCert, residentList, trainingCert;
import 'managed_livelihood_test.dart' show appRow;
import 'matching_pages_test.dart' show weights;
import 'assisted_registration_test.dart' show managedJson;
import 'documents_pages_test.dart' show applicationJson, doc1;
import 'profile_page_test.dart' show profileJson;
import 'skills_gap_pages_test.dart' show gapJson;
import 'training_certificate_test.dart' show completedEnrollee, enrollmentDetail;
import 'training_pages_test.dart' show programJson;
import 'training_waitlist_test.dart' show waitlistedEnrollee, waitlistedMine;

const _empty = {'data': [], 'total': 0, 'page': 1, 'pageSize': 10, 'counts': {}};
/// Endpoints that do not return a plain list.
Map<String, Object> _specific() => {
      '/api/residents/me/profile': profileJson(),
      '/api/residents/r1': managedJson(),
      '/api/livelihood/applications/a1': applicationJson(docs: [doc1]),
      '/api/residents/r1/livelihood-applications/a1': applicationJson(docs: [doc1]),
      '/api/residents/r1/livelihood-applications': {'data': [appRow], 'total': 1},
      '/api/training-programs/tp1': programJson(),
      '/api/certificates/residents': residentList([residentCert(), residentCert(id: 'c2', copy: false)]),
      '/api/certificates/training': {'data': [trainingCert], 'total': 1},
      '/api/training-programs/tp1/enrollments': {
        'data': [completedEnrollee(), waitlistedEnrollee(), waitlistedEnrollee(id: 'e3', position: 12)],
        'total': 3, 'slots': 1, 'slots_taken': 1, 'waitlist_count': 2,
      },
      '/api/enrollments/e1': enrollmentDetail(certId: 'cf1'),
      '/api/enrollments/e2': {...enrollmentDetail(status: 'waitlisted'), 'id': 'e2', 'waitlist_position': 12},
      '/api/enrollments/mine': {'data': [waitlistedMine], 'total': 1},
      '/api/matching/me/jobs': {'results': [], 'hints': [], 'weights': weights, 'totalMatches': 0, 'openVacancies': 0, 'minScore': 0.3},
      '/api/skills-gap/me': gapJson(),
      '/api/skills-gap/overview': {'barangays': 'all', 'threshold': 5, 'openVacancies': 0, 'totalJobseekers': 0, 'totalJobseekersSuppressed': false, 'rows': []},
      '/api/map/barangays': {'threshold': 5, 'rows': []},
      '/api/matching/settings': {'weights': weights, 'minScore': 0.3, 'version': 'weighted-1.0'},
      '/api/matching/knn/status': {'available': false, 'algorithm': 'knn-cosine', 'version': 'knn-0.1-experimental'},
    };

const _all = [
  'jobs.apply', 'recommendations.view_own', 'training.apply', 'livelihood.apply', 'profile.manage_own', 'business.manage_own',
  'jobs.manage_own', 'training.manage_own', 'resident.read_scoped', 'referrals.create', 'referrals.manage', 'outcomes.manage',
  'business.verify', 'jobs.approve', 'livelihood.manage', 'notifications.broadcast', 'analytics.view_citywide', 'matching.configure', 'resident.assist_encode', 'certificates.verify',
];

final pages = <String, (String role, Widget page)>{
  'landing': ('resident', const LandingPage()),
  'login': ('resident', const LoginPage()),
  'register': ('resident', const RegisterPage()),
  'dashboard_resident': ('resident', const DashboardPage()),
  'dashboard_peso': ('peso_officer', const DashboardPage()),
  'profile': ('resident', const ProfilePage()),
  'jobs': ('resident', const JobsSearchPage(initialQuery: '')),
  'my_applications': ('resident', const MyApplicationsPage()),
  'recommendations': ('resident', const RecommendationsPage()),
  'skills_gap': ('resident', const SkillsGapPage()),
  'training': ('resident', const TrainingSearchPage(initialQuery: '')),
  'my_trainings': ('resident', const MyTrainingsPage()),
  'livelihood': ('resident', const LivelihoodSearchPage()),
  'my_livelihood': ('resident', const MyLivelihoodPage()),
  'livelihood_application_docs': ('resident', const LivelihoodApplicationPage(applicationId: 'a1')),
  'my_referrals': ('resident', const MyReferralsPage(tab: 'referrals')),
  'notifications': ('resident', const NotificationsPage()),
  'verify_referral': ('resident', const VerifyReferralPage()),
  'residents': ('peso_officer', const ResidentsListPage()),
  'resident_managed': ('barangay_staff', const ResidentDetailPage(residentId: 'r1')),
  'resident_managed_edit': ('barangay_staff', const ProfilePage(residentId: 'r1')),
  'resident_managed_livelihood': ('barangay_staff', const LivelihoodApplicationPage(applicationId: 'a1', residentId: 'r1')),
  'referrals': ('peso_officer', const ReferralsPage()),
  'outcomes': ('peso_officer', const OutcomesPage(initialStatus: 'pending')),
  'business_verification': ('peso_officer', const BusinessVerificationListPage()),
  'vacancy_review': ('peso_officer', const VacancyReviewListPage()),
  'livelihood_manage': ('peso_officer', const LivelihoodManagePage()),
  'announcements': ('peso_officer', const AnnouncementsPage()),
  'skills_demand': ('peso_officer', const SkillsDemandPage()),
  'barangay_overview': ('peso_officer', const BarangayOverviewPage()),
  'matching_settings': ('super_admin', const MatchingSettingsPage()),
  'my_business': ('employer', const MyBusinessPage()),
  'employer_vacancies': ('employer', const EmployerVacanciesPage()),
  'my_institution': ('training_provider', const MyInstitutionPage()),
  'provider_programs': ('training_provider', const ProviderProgramsPage()),
  'program_enrollees_certificate': ('training_provider', const ProgramEnrolleesPage(programId: 'tp1')),
  'enrollment_certificate': ('resident', const EnrollmentDetailPage(enrollmentId: 'e1')),
  'enrollment_waitlisted': ('resident', const EnrollmentDetailPage(enrollmentId: 'e2')),
  'certificates': ('peso_officer', const CertificatesPage()),
  'certificates_training': ('peso_officer', const CertificatesPage(tab: 'training')),
};

void main() {
  for (final e in pages.entries) {
    testWidgets('phone: ${e.key}', (tester) async {
      await pumpWith(tester, role: e.value.$1, perms: _all, location: '/p', routePath: '/p', page: (_) => e.value.$2,
          handler: (req) => http.Response(jsonEncode(_specific()[req.url.path] ?? _empty), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
