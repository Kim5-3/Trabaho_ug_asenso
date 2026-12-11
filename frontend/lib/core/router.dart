import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/analytics/analytics_pages.dart';
import '../features/certificates/certificates_page.dart';
import '../features/reports/report_pages.dart';
import '../features/admin/admin_pages.dart';
import '../features/applications/my_applications_pages.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/auth_pages.dart';
import '../features/auth/session.dart';
import '../features/business/my_business_page.dart';
import '../features/business/verification_pages.dart';
import '../features/dashboard/account_page.dart';
import '../features/dashboard/dashboard_page.dart';
import '../features/jobs/jobs_pages.dart';
import '../features/landing/about_pages.dart';
import '../features/landing/landing_page.dart';
import '../features/livelihood/livelihood_pages.dart';
import '../features/map/map_pages.dart';
import '../features/notifications/notification_pages.dart';
import '../features/matching/matching_pages.dart';
import '../features/profile/profile_page.dart';
import '../features/referrals/referral_pages.dart';
import '../features/residents/residents_pages.dart';
import '../features/skills_gap/skills_gap_pages.dart';
import '../features/training/program_pages.dart';
import '../features/training/provider_pages.dart';
import '../features/training/training_public_pages.dart';
import '../features/vacancies/employer_vacancies_pages.dart';
import '../features/vacancies/review_pages.dart';

/// Routes that require a signed-in user.
/// Everything except the home page, About, the privacy notice and sign-in/registration needs an account.
/// Signed-out visitors are sent to sign in (or register) and brought back afterwards.
const _memberAreas = ['/app', '/jobs', '/training', '/livelihood', '/map', '/verify-referral'];
bool _isProtected(String location) => _memberAreas.any((p) => location == p || location.startsWith('$p/'));

/// Routes only meaningful when signed out.
const _guestOnly = {'/login', '/register', '/forgot-password'};

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authControllerProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      final loc = state.matchedLocation;
      if (auth.status == AuthStatus.unknown) {
        // Still restoring the session: hold protected routes on a splash.
        return _isProtected(loc) ? '/loading?from=${Uri.encodeComponent(state.uri.toString())}' : null;
      }
      final signedIn = auth.status == AuthStatus.signedIn;
      if (loc == '/loading') return state.uri.queryParameters['from'] ?? (signedIn ? '/app' : '/');
      if (!signedIn && _isProtected(loc)) return '/login?from=${Uri.encodeComponent(state.uri.toString())}';
      if (signedIn && _guestOnly.contains(loc)) return state.uri.queryParameters['from'] ?? '/app';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const LandingPage()),
      GoRoute(path: '/loading', builder: (_, _) => const SplashPage()),
      GoRoute(path: '/about', builder: (_, _) => const AboutPage()),
      GoRoute(path: '/privacy', builder: (_, _) => const PrivacyPage()),
      GoRoute(path: '/login', builder: (_, s) => LoginPage(registeredEmail: s.uri.queryParameters['email'])),
      GoRoute(path: '/register', builder: (_, s) => RegisterPage(initialRole: s.uri.queryParameters['role'])),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordPage()),
      GoRoute(path: '/reset-password', builder: (_, s) => ResetPasswordPage(token: s.uri.queryParameters['token'] ?? '')),
      GoRoute(path: '/verify-email', builder: (_, s) => VerifyEmailPage(token: s.uri.queryParameters['token'] ?? '')),
      GoRoute(path: '/app', builder: (_, _) => const DashboardPage()),
      GoRoute(path: '/app/account', builder: (_, _) => const AccountPage()),
      GoRoute(path: '/app/profile', builder: (_, _) => const ProfilePage()),
      GoRoute(path: '/app/residents', builder: (_, _) => const ResidentsListPage()),
      GoRoute(path: '/app/business', builder: (_, _) => const MyBusinessPage()),
      GoRoute(path: '/app/verification/businesses', builder: (_, _) => const BusinessVerificationListPage()),
      GoRoute(path: '/app/verification/businesses/:id', builder: (_, s) => BusinessVerificationDetailPage(businessId: s.pathParameters['id']!)),
      GoRoute(path: '/app/residents/:id', builder: (_, s) => ResidentDetailPage(residentId: s.pathParameters['id']!)),
      GoRoute(path: '/app/residents/:id/edit', builder: (_, s) => ProfilePage(residentId: s.pathParameters['id']!)),
      GoRoute(path: '/app/residents/:id/livelihood/:appId', builder: (_, s) => LivelihoodApplicationPage(applicationId: s.pathParameters['appId']!, residentId: s.pathParameters['id']!)),
      GoRoute(path: '/jobs', builder: (_, s) => JobsSearchPage(initialQuery: s.uri.queryParameters['q'] ?? '')),
      GoRoute(path: '/jobs/:id', builder: (_, s) => JobDetailPage(vacancyId: s.pathParameters['id']!)),
      GoRoute(path: '/app/vacancies', builder: (_, _) => const EmployerVacanciesPage()),
      GoRoute(path: '/app/vacancies/:id/applicants', builder: (_, s) => VacancyApplicantsPage(vacancyId: s.pathParameters['id']!)),
      GoRoute(path: '/app/review/vacancies', builder: (_, _) => const VacancyReviewListPage()),
      GoRoute(path: '/app/review/vacancies/:id', builder: (_, s) => VacancyReviewDetailPage(vacancyId: s.pathParameters['id']!)),
      GoRoute(path: '/app/recommendations', builder: (_, _) => const RecommendationsPage()),
      GoRoute(path: '/app/skills-gap', builder: (_, s) => SkillsGapPage(vacancyId: s.uri.queryParameters['vacancyId'])),
      GoRoute(path: '/app/skills-demand', builder: (_, _) => const SkillsDemandPage()),
      GoRoute(path: '/app/matching/vacancies/:id', builder: (_, s) => VacancyCandidatesPage(vacancyId: s.pathParameters['id']!)),
      GoRoute(path: '/app/admin/matching', builder: (_, _) => const MatchingSettingsPage()),
      GoRoute(path: '/app/admin/users', builder: (_, _) => const AdminUsersPage()),
      GoRoute(path: '/app/admin/users/:id', builder: (_, s) => AdminUserDetailPage(userId: s.pathParameters['id']!)),
      GoRoute(path: '/app/admin/audit', builder: (_, s) => AuditLogPage(entityId: s.uri.queryParameters['entityId'])),
      GoRoute(path: '/app/admin/settings', builder: (_, _) => const SystemSettingsPage()),
      GoRoute(path: '/app/applications', builder: (_, _) => const MyApplicationsPage()),
      GoRoute(path: '/app/applications/:id', builder: (_, s) => ApplicationDetailPage(applicationId: s.pathParameters['id']!)),
      // Training (Module 7)
      GoRoute(
        path: '/training',
        builder: (_, s) => TrainingSearchPage(
          initialQuery: s.uri.queryParameters['q'] ?? '',
          initialSkillId: int.tryParse(s.uri.queryParameters['skillId'] ?? ''),
        ),
      ),
      GoRoute(path: '/training/:id', builder: (_, s) => TrainingDetailPage(programId: s.pathParameters['id']!)),
      GoRoute(path: '/app/institution', builder: (_, _) => const MyInstitutionPage()),
      GoRoute(path: '/app/programs', builder: (_, _) => const ProviderProgramsPage()),
      GoRoute(path: '/app/programs/:id/enrollees', builder: (_, s) => ProgramEnrolleesPage(programId: s.pathParameters['id']!)),
      GoRoute(path: '/app/trainings', builder: (_, _) => const MyTrainingsPage()),
      GoRoute(path: '/app/trainings/:id', builder: (_, s) => EnrollmentDetailPage(enrollmentId: s.pathParameters['id']!)),
      GoRoute(path: '/app/verification/providers', builder: (_, _) => const ProviderVerificationListPage()),
      GoRoute(path: '/app/verification/providers/:id', builder: (_, s) => ProviderVerificationDetailPage(providerId: s.pathParameters['id']!)),
      GoRoute(path: '/app/review/training', builder: (_, _) => const TrainingReviewListPage()),
      GoRoute(path: '/app/review/training/:id', builder: (_, s) => TrainingReviewDetailPage(programId: s.pathParameters['id']!)),
      // Livelihood (Module 8)
      GoRoute(path: '/livelihood', builder: (_, s) => LivelihoodSearchPage(initialBeneficiary: s.uri.queryParameters['for'])),
      GoRoute(path: '/livelihood/:id', builder: (_, s) => LivelihoodDetailPage(programId: s.pathParameters['id']!)),
      GoRoute(path: '/app/livelihood', builder: (_, _) => const LivelihoodManagePage()),
      GoRoute(path: '/app/livelihood/programs/:id/applications', builder: (_, s) => LivelihoodApplicationsPage(programId: s.pathParameters['id']!)),
      GoRoute(path: '/app/livelihood/applications', builder: (_, _) => const MyLivelihoodPage()),
      GoRoute(path: '/app/livelihood/applications/:id', builder: (_, s) => LivelihoodApplicationPage(applicationId: s.pathParameters['id']!)),
      // GIS (Module 9)
      GoRoute(path: '/map', builder: (_, _) => const PublicMapPage()),
      GoRoute(path: '/app/map', builder: (_, s) => MapAdminPage(tab: s.uri.queryParameters['tab'] == 'locations' ? 'locations' : 'pins')),
      GoRoute(path: '/app/map/barangays', builder: (_, _) => const BarangayOverviewPage()),
      // Referrals & outcomes (Module 10)
      GoRoute(path: '/verify-referral', builder: (_, s) => VerifyReferralPage(initialCode: s.uri.queryParameters['code'])),
      GoRoute(path: '/app/referrals', builder: (_, _) => const ReferralsPage()),
      GoRoute(path: '/app/referrals/:id', builder: (_, s) => ReferralDetailPage(referralId: s.pathParameters['id']!)),
      GoRoute(path: '/app/referrals/:id/slip', builder: (_, s) => ReferralSlipPage(referralId: s.pathParameters['id']!)),
      GoRoute(path: '/app/my-referrals', builder: (_, s) => MyReferralsPage(tab: s.uri.queryParameters['tab'] == 'outcomes' ? 'outcomes' : 'referrals')),
      GoRoute(path: '/app/my-referrals/:id', builder: (_, s) => MyReferralDetailPage(referralId: s.pathParameters['id']!)),
      GoRoute(path: '/app/certificates', builder: (_, _) => const CertificatesPage()),
      GoRoute(path: '/app/certificates/training', builder: (_, _) => const CertificatesPage(tab: 'training')),
      GoRoute(path: '/app/outcomes', builder: (_, s) => OutcomesPage(initialStatus: s.uri.queryParameters['status'] ?? 'pending')),
      // Notifications (Module 11)
      GoRoute(path: '/app/notifications', builder: (_, _) => const NotificationsPage()),
      GoRoute(path: '/app/announcements', builder: (_, _) => const AnnouncementsPage()),
      // Analytics (Module 12)
      GoRoute(path: '/app/analytics', builder: (_, _) => const AnalyticsPage()),
      GoRoute(path: '/app/reports', builder: (_, _) => const ReportsPage()),
      // Section entry points: pick the first queue the user may open.
      GoRoute(
        path: '/app/verification',
        redirect: (_, _) => ref.read(authControllerProvider).user?.can('business.verify') == true
            ? '/app/verification/businesses'
            : '/app/verification/providers',
      ),
      GoRoute(
        path: '/app/review',
        redirect: (_, _) =>
            ref.read(authControllerProvider).user?.can('jobs.approve') == true ? '/app/review/vacancies' : '/app/review/training',
      ),
    ],
  );
});
