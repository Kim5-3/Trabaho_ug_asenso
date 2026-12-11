import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme.dart';
import '../../shared/public_site.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import '../jobs/job_widgets.dart';
import '../map/map_pages.dart' show mapFeaturesProvider, layerColors, layerIcons, layerLabels;
import '../map/map_widgets.dart';
import '../profile/profile_controller.dart' show Json;

/// Counts of what is open right now (public, no personal data). Null fields while loading or on failure.
final publicSummaryProvider = FutureProvider.autoDispose<Json>((ref) async => await ref.read(apiClientProvider).get('/public/summary') as Json);

final _featuredJobsProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/vacancies', query: {'pageSize': 6, 'sort': 'newest'}) as Json,
);

/// Horizontal page padding for the website sections.
double _gutter(BuildContext context) => siteGutter(context);

/// A full-width band whose content is held to the site width.
class _Band extends StatelessWidget {
  const _Band({required this.child, this.color});
  final Widget child;
  final Color? color;
  static const double top = 88, bottom = 88;
  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Container(
      width: double.infinity,
      color: color,
      padding: EdgeInsets.only(top: phone ? top * 0.65 : top, bottom: phone ? bottom * 0.65 : bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: siteMaxWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: _gutter(context)),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Section title used on the home page: heading and one supporting sentence.
class _SectionIntro extends StatelessWidget {
  const _SectionIntro({required this.title, required this.text, this.trailing, this.light = false});
  final String title, text;
  final Widget? trailing;
  final bool light;
  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    final intro = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(color: AppColors.gold, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(height: 14),
        Semantics(
          header: true,
          child: Text(
            title,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: phone ? 25 : 32, color: light ? Colors.white : AppColors.text),
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Text(text, style: TextStyle(fontSize: 17, height: 1.55, color: light ? const Color(0xD9FFFFFF) : AppColors.textMuted)),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 36),
      child: trailing == null || phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                intro,
                if (trailing != null) ...[const SizedBox(height: 16), trailing!],
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: intro),
                trailing!,
              ],
            ),
    );
  }
}

class LandingPage extends ConsumerWidget {
  const LandingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(authControllerProvider).status == AuthStatus.signedIn;
    return Scaffold(
      appBar: const PublicNavBar(),
      endDrawer: const PublicNavDrawer(),
      body: SingleChildScrollView(
        child: Column(
          children: [
            _Hero(signedIn: signedIn),
            const _Categories(),
            _FeaturedJobs(signedIn: signedIn),
            const _HowItWorks(),
            const _TrainingAndLivelihood(),
            _MapPreview(signedIn: signedIn),
            _JoinBand(signedIn: signedIn),
            const SiteFooter(),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- hero

class _Hero extends ConsumerStatefulWidget {
  const _Hero({required this.signedIn});
  final bool signedIn;
  @override
  ConsumerState<_Hero> createState() => _HeroState();
}

class _HeroState extends ConsumerState<_Hero> with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  // One entrance moment for the whole page: the headline block fades and rises once.
  late final _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (_intro.value == 0 && !_intro.isAnimating) {
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _intro.dispose();
    super.dispose();
  }

  void _go() {
    final q = _search.text.trim();
    context.go(q.isEmpty ? '/jobs' : '/jobs?q=${Uri.encodeQueryComponent(q)}');
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1060;
    final phone = width < 600;
    final t = Theme.of(context).textTheme;
    final summary = ref.watch(publicSummaryProvider).value;

    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Your next opportunity starts here.',
            style: t.displayLarge?.copyWith(color: Colors.white, fontSize: phone ? 36 : (width >= 1400 ? 58 : 48)),
          ),
        ),
        const SizedBox(height: 20),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: Text(
            'Discover jobs, develop your skills, and explore livelihood opportunities in Cabadbaran City, all in one accessible platform.',
            style: TextStyle(color: const Color(0xE6FFFFFF), fontSize: phone ? 17 : 19, height: 1.55),
          ),
        ),
        const SizedBox(height: 28),
        _HeroActions(signedIn: widget.signedIn, phone: phone),
        const SizedBox(height: 28),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: _SearchBox(controller: _search, onSubmit: _go),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Container(width: 3, height: 34, color: AppColors.gold),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                summary?['barangays'] == null
                    ? 'Connecting local skills to local opportunities.'
                    : 'Connecting local skills to local opportunities, across all ${summary!['barangays']} barangays of Cabadbaran.',
                style: const TextStyle(color: Color(0xD9FFFFFF), fontWeight: FontWeight.w700, fontSize: 15, height: 1.4),
              ),
            ),
          ],
        ),
      ],
    );

    final animatedCopy = AnimatedBuilder(
      animation: _intro,
      builder: (_, child) {
        final v = Curves.easeOutCubic.transform(_intro.value);
        return Opacity(
          opacity: v,
          child: Transform.translate(offset: Offset(0, 16 * (1 - v)), child: child),
        );
      },
      child: copy,
    );

    final g = _gutter(context);
    // Tall enough to feel like a full first screen, short enough that the counts strip is still visible.
    final heroMin = phone ? 0.0 : (MediaQuery.sizeOf(context).height - 72 - 132).clamp(500.0, 760.0);
    return Container(
      width: double.infinity,
      color: AppColors.navyDark,
      child: Stack(
        children: [
          // Photo: Cabadbaran Public Market by Lucky Ambago Purok Otso, CC BY-SA 4.0 (Wikimedia Commons).
          // The credit in _OpenNowStrip is a licence condition; see assets/brand/hero_market.CREDIT.txt.
          Positioned.fill(
            child: ExcludeSemantics(
              child: Image.asset(
                'assets/brand/hero_market.jpg',
                fit: BoxFit.cover,
                alignment: Alignment(wide ? 0.75 : 0.55, 0.25),
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
          // Shade only where the text is; the right side of the photo stays clear.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: wide
                    ? const LinearGradient(colors: [Color(0xF2082F3A), Color(0xD9082F3A), Color(0x4D082F3A), Color(0x0F082F3A)], stops: [0, 0.4, 0.68, 1])
                    : const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xE6082F3A), Color(0xC7082F3A), Color(0xF2052C39)],
                        stops: [0, 0.55, 1],
                      ),
              ),
            ),
          ),
          Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: heroMin),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: siteMaxWidth),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(g, phone ? 40 : 72, g, phone ? 40 : 72),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 700), child: animatedCopy),
                      ),
                    ),
                  ),
                ),
              ),
              const _OpenNowStrip(),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroActions extends StatelessWidget {
  const _HeroActions({required this.signedIn, required this.phone});
  final bool signedIn, phone;
  @override
  Widget build(BuildContext context) {
    final primary = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.navyDark,
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 26),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 16.5),
      ),
      onPressed: () => context.go('/jobs'),
      icon: const Icon(Icons.search, size: 20),
      label: const Text('Find opportunities'),
    );
    final secondary = OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0x99FFFFFF), width: 1.5),
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 26),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 16.5),
      ).copyWith(side: const WidgetStatePropertyAll(BorderSide(color: Color(0x99FFFFFF), width: 1.5))),
      onPressed: () => context.go(signedIn ? '/app' : '/register'),
      child: Text(signedIn ? 'Go to my dashboard' : 'Create free profile'),
    );
    if (phone) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [primary, const SizedBox(height: 12), secondary]);
    return Wrap(spacing: 14, runSpacing: 12, children: [primary, secondary]);
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.controller, required this.onSubmit});
  final TextEditingController controller;
  final VoidCallback onSubmit;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), boxShadow: appShadowRaised),
    padding: const EdgeInsets.all(6),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => onSubmit(),
            decoration: const InputDecoration(
              hintText: 'Job title, skill or employer',
              prefixIcon: Icon(Icons.search),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        FilledButton(onPressed: onSubmit, child: const Text('Search')),
      ],
    ),
  );
}

/// What is open right now, from the public counts. Nothing is shown as a number until it has loaded.
/// The live counts, as a band along the bottom of the hero photo. Also carries the photo credit.
class _OpenNowStrip extends ConsumerWidget {
  const _OpenNowStrip();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(publicSummaryProvider);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1060;
    final g = _gutter(context);
    String n(String key) => summary.value?[key]?.toString() ?? '–';

    Widget cell(IconData icon, Color color, String key, String one, String many, String route) => InkWell(
      onTap: () => context.go(route),
      hoverColor: const Color(0x14FFFFFF),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: wide ? 22 : 14, horizontal: wide ? 24 : 4),
        child: Row(
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(width: 14),
            Text(
              n(key),
              style: const TextStyle(fontFamily: AppFonts.heading, fontWeight: FontWeight.w700, fontSize: 30, color: Colors.white, height: 1),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _plural(summary.value?[key], one, many),
                style: const TextStyle(color: Color(0xE6FFFFFF), fontWeight: FontWeight.w700, fontSize: 15.5, height: 1.3),
              ),
            ),
            const Icon(Icons.arrow_forward, color: Color(0x99FFFFFF), size: 20),
          ],
        ),
      ),
    );

    final intro = Padding(
      padding: EdgeInsets.symmetric(vertical: wide ? 22 : 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Open right now', style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white)),
          const SizedBox(height: 4),
          const Text('Listings checked and approved by PESO', style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 14.5)),
        ],
      ),
    );

    final cells = [
      cell(Icons.work_outline, const Color(0xFF8CC2F0), 'vacancies', 'job vacancy', 'job vacancies', '/jobs'),
      cell(Icons.school_outlined, const Color(0xFF7FDCA9), 'training_programs', 'training programme', 'training programmes', '/training'),
      cell(Icons.storefront_outlined, AppColors.gold, 'livelihood_programs', 'livelihood programme', 'livelihood programmes', '/livelihood'),
    ];
    const rule = Color(0x26FFFFFF);

    final Widget body;
    if (summary.hasError) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          intro,
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 16),
            child: Text('The figures could not be loaded right now. Browse the listings to see what is open.', style: TextStyle(color: Color(0xCCFFFFFF))),
          ),
        ],
      );
    } else if (wide) {
      body = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 300,
              child: Align(alignment: Alignment.centerLeft, child: intro),
            ),
            for (final c in cells) ...[const VerticalDivider(width: 1, thickness: 1, color: rule), Expanded(child: c)],
          ],
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          intro,
          const SizedBox(height: 8),
          for (final c in cells) ...[const Divider(height: 1, color: rule), c],
        ],
      );
    }

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Color(0xE6052C39),
        border: Border(top: BorderSide(color: rule)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: siteMaxWidth),
          child: Padding(
            padding: EdgeInsets.fromLTRB(g, wide ? 4 : 20, g, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                body,
                const SizedBox(height: 6),
                const Text(
                  'Photo: Cabadbaran Public Market, by Lucky Ambago Purok Otso. CC BY-SA 4.0, via Wikimedia Commons.',
                  textAlign: TextAlign.right,
                  style: TextStyle(color: Color(0x99FFFFFF), fontSize: 11.5, height: 1.3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _plural(Object? n, String one, String many) => n == 1 ? one : many;

// ---------------------------------------------------------------- categories

class _Categories extends StatelessWidget {
  const _Categories();
  @override
  Widget build(BuildContext context) => _Band(
    color: AppColors.background,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionIntro(title: 'What you can do here', text: 'One account for the services PESO and its partners offer the residents of Cabadbaran.'),
        ResponsiveGrid(
          minItemWidth: 260,
          children: const [
            _CategoryCard(
              icon: Icons.work_outline,
              color: AppColors.blue,
              title: 'Employment opportunities',
              text: 'Vacancies from employers verified by PESO, matched to the skills in your profile.',
              action: 'Find jobs',
              route: '/jobs',
            ),
            _CategoryCard(
              icon: Icons.school_outlined,
              color: AppColors.successText,
              title: 'Skills training',
              text: 'Technical, vocational and short courses from verified training providers.',
              action: 'Browse training',
              route: '/training',
            ),
            _CategoryCard(
              icon: Icons.storefront_outlined,
              color: AppColors.amber,
              title: 'Livelihood programmes',
              text: 'Starter kits, capital assistance and enterprise support, with eligibility assessed by the office in charge.',
              action: 'See programmes',
              route: '/livelihood',
            ),
            _CategoryCard(
              icon: Icons.map_outlined,
              color: AppColors.navy,
              title: 'Opportunity map',
              text: 'Where the jobs, training venues and service offices are, barangay by barangay.',
              action: 'Open the map',
              route: '/map',
            ),
          ],
        ),
      ],
    ),
  );
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.icon, required this.color, required this.title, required this.text, required this.action, required this.route});
  final IconData icon;
  final Color color;
  final String title, text, action, route;
  @override
  Widget build(BuildContext context) => HoverLift(
    child: Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go(route),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(height: 18),
              Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18)),
              const SizedBox(height: 8),
              SizedBox(
                height: 72,
                child: Text(text, style: const TextStyle(color: AppColors.textMuted, height: 1.5)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    action,
                    style: const TextStyle(color: AppColors.blue, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.arrow_forward, size: 18, color: AppColors.blue),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------- featured jobs

/// Newest PESO-approved vacancies for signed-in users. Visitors see how many are open and how to get in;
/// listings are never shown to them and never invented.
class _FeaturedJobs extends ConsumerWidget {
  const _FeaturedJobs({required this.signedIn});
  final bool signedIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seeAll = OutlinedButton.icon(
      onPressed: () => context.go('/jobs'),
      icon: const Icon(Icons.arrow_forward, size: 18),
      label: const Text('See all jobs'),
    );
    return _Band(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionIntro(
            title: 'Newest job openings',
            text: 'Every vacancy is from an employer PESO has verified, and is checked before it is published.',
            trailing: signedIn ? seeAll : null,
          ),
          if (!signedIn) const _GuestJobsPanel() else _jobs(context, ref),
        ],
      ),
    );
  }

  Widget _jobs(BuildContext context, WidgetRef ref) => ref
      .watch(_featuredJobsProvider)
      .when(
        loading: () => const SkeletonList(count: 2),
        error: (_, _) => ErrorState(
          message: 'The newest jobs could not be loaded. Check your connection and try again.',
          onRetry: () => ref.invalidate(_featuredJobsProvider),
        ),
        data: (body) {
          final rows = (body['data'] as List).cast<Json>();
          if (rows.isEmpty) {
            return const Card(
              child: EmptyState(
                icon: Icons.work_outline,
                title: 'No vacancies are open right now',
                message: 'Jobs appear here once PESO approves them. Keep your profile up to date so you are notified when one fits your skills.',
              ),
            );
          }
          return ResponsiveGrid(
            minItemWidth: 380,
            maxColumns: 3,
            children: [for (final v in rows) JobCard(vacancy: v, onTap: () => context.go('/jobs/${v['id']}'))],
          );
        },
      );
}

class _GuestJobsPanel extends ConsumerWidget {
  const _GuestJobsPanel();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(publicSummaryProvider).value?['vacancies'] as int?;
    final phone = MediaQuery.sizeOf(context).width < 700;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          open == null ? 'Job listings are for registered users' : '$open open ${open == 1 ? 'vacancy' : 'vacancies'}',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text(
          'To protect employers and applicants, job details are shown to signed-in users only. '
          'Registration is free and takes a few minutes.',
          style: TextStyle(color: AppColors.textMuted, height: 1.5, fontSize: 16),
        ),
      ],
    );
    final buttons = Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        FilledButton(onPressed: () => context.go('/register'), child: const Text('Create a free profile')),
        OutlinedButton(onPressed: () => context.go('/login'), child: const Text('Sign in')),
      ],
    );
    return Container(
      padding: EdgeInsets.all(phone ? 24 : 36),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        border: Border.all(color: AppColors.border),
      ),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_outline, color: AppColors.navy, size: 30),
                const SizedBox(height: 16),
                text,
                const SizedBox(height: 20),
                buttons,
              ],
            )
          : Row(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Icon(Icons.lock_outline, color: AppColors.navy, size: 30),
                ),
                const SizedBox(width: 24),
                Expanded(child: text),
                const SizedBox(width: 24),
                buttons,
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------- how it works

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();
  static const _steps = [
    (
      Icons.person_add_alt_1_outlined,
      'Create your profile',
      'Register for free and add your education, skills and work experience. You choose what employers can see.',
    ),
    (Icons.auto_awesome_outlined, 'Discover matching opportunities', 'See jobs ranked by how well they fit your profile, and the skills worth learning next.'),
    (Icons.send_outlined, 'Apply or get referred', 'Apply online, enrol in training, or ask PESO or your barangay office for a referral slip.'),
    (Icons.timeline_outlined, 'Track your progress', 'Follow every application, enrolment and referral, and get notified when something changes.'),
  ];

  @override
  Widget build(BuildContext context) => _Band(
    color: AppColors.background,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionIntro(title: 'How it works', text: 'Four steps from registration to your next job, course or programme.'),
        ResponsiveGrid(
          minItemWidth: 250,
          children: [
            for (final (i, (icon, title, text)) in _steps.indexed)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(color: AppColors.navy, shape: BoxShape.circle),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(fontFamily: AppFonts.heading, color: Colors.white, fontWeight: FontWeight.w700, fontSize: 18),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Container(height: 2, color: i == _steps.length - 1 ? Colors.transparent : AppColors.borderStrong)),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Icon(icon, color: AppColors.blue, size: 22),
                      const SizedBox(width: 8),
                      Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 17))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(text, style: const TextStyle(color: AppColors.textMuted, height: 1.55)),
                ],
              ),
          ],
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- training & livelihood

class _TrainingAndLivelihood extends StatelessWidget {
  const _TrainingAndLivelihood();
  @override
  Widget build(BuildContext context) => _Band(
    color: Colors.white,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionIntro(
          title: 'Build skills. Start a livelihood.',
          text: 'Training and livelihood programmes are offered by verified providers and city offices, not by this website.',
        ),
        ResponsiveGrid(
          minItemWidth: 420,
          maxColumns: 2,
          spacing: 24,
          children: const [
            _FeaturePanel(
              color: AppColors.successText,
              tint: AppColors.greenSoft,
              icon: Icons.school_outlined,
              title: 'Skills development and technical-vocational training',
              points: [
                'Courses from training providers verified by PESO, with dates, venue, slots and requirements',
                'Enrol online; if a class is full you can join the waiting list',
                'Completed courses and certificates are added to your profile',
                'Skills-gap suggestions show which course would help you most',
              ],
              action: 'Browse training',
              route: '/training',
            ),
            _FeaturePanel(
              color: AppColors.amber,
              tint: AppColors.amberSoft,
              icon: Icons.storefront_outlined,
              title: 'Livelihood and entrepreneurship support',
              points: [
                'Programmes for farming, fisheries, small enterprise and other local livelihoods',
                'Apply online or through your barangay office, and upload the documents asked for',
                'The office in charge assesses eligibility and decides on assistance',
                'Applying does not guarantee assistance; you are told each decision',
              ],
              action: 'See livelihood programmes',
              route: '/livelihood',
            ),
          ],
        ),
      ],
    ),
  );
}

class _FeaturePanel extends StatelessWidget {
  const _FeaturePanel({
    required this.color,
    required this.tint,
    required this.icon,
    required this.title,
    required this.points,
    required this.action,
    required this.route,
  });
  final Color color, tint;
  final IconData icon;
  final String title, action, route;
  final List<String> points;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppSpacing.radius),
      border: Border.all(color: AppColors.border),
      boxShadow: appShadow,
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: tint,
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: color, size: 28),
              ),
              const SizedBox(width: 18),
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 19, height: 1.3))),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final p in points)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(Icons.check_circle_outline, size: 20, color: color),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(p, style: const TextStyle(height: 1.5))),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              OutlinedButton(onPressed: () => context.go(route), child: Text(action)),
            ],
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- map preview

class _MapPreview extends ConsumerWidget {
  const _MapPreview({required this.signedIn});
  final bool signedIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final features = signedIn ? ref.watch(mapFeaturesProvider('jobs,training,livelihood,services')).value : null;
    final pins = ((features?['features'] as List?) ?? const []).cast<Json>();

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionIntro(
          light: true,
          title: 'See opportunities on the map',
          text: 'Explore Cabadbaran barangay by barangay: where the open jobs are, where training is held, and where to find PESO and livelihood offices.',
        ),
        for (final (icon, line) in const [
          (Icons.layers_outlined, 'Switch layers for jobs, training venues, livelihood offices and service points'),
          (Icons.location_city_outlined, 'Only places whose location has been checked are pinned'),
          (Icons.shield_outlined, 'Homes and residents are never shown on the map'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: AppColors.gold, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(line, style: const TextStyle(color: Color(0xE6FFFFFF), height: 1.5, fontSize: 16)),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: AppColors.gold, foregroundColor: AppColors.navyDark),
          onPressed: () => context.go('/map'),
          icon: const Icon(Icons.map_outlined, size: 20),
          label: Text(signedIn ? 'Explore the full map' : 'Sign in to explore the map'),
        ),
      ],
    );

    final map = Container(
      height: wide ? 460 : 300,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        boxShadow: appShadowRaised,
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Map preview of Cabadbaran City',
              child: BaseMap(
                interactive: false,
                zoom: 12.5,
                children: [
                  if (pins.isNotEmpty)
                    MarkerLayer(
                      markers: [
                        for (final f in pins)
                          Marker(
                            point: _point(f),
                            width: 34,
                            height: 34,
                            alignment: Alignment.topCenter,
                            child: pinMarkerIcon(layerColors[f['properties']['layer']] ?? AppColors.navy, size: 34),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 12,
            bottom: 28,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), boxShadow: appShadow),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Legend', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 4),
                  for (final k in const ['jobs', 'training', 'livelihood', 'services'])
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(layerIcons[k], size: 15, color: layerColors[k]),
                          const SizedBox(width: 6),
                          Text(layerLabels[k]!, style: const TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    return _Band(
      color: AppColors.teal,
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(flex: 5, child: text),
                const SizedBox(width: 56),
                Expanded(flex: 6, child: map),
              ],
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, const SizedBox(height: 32), map]),
    );
  }

  static LatLng _point(Json f) {
    final c = (f['geometry']['coordinates'] as List).cast<num>();
    return LatLng(c[1].toDouble(), c[0].toDouble());
  }
}

// ---------------------------------------------------------------- join

class _JoinBand extends StatelessWidget {
  const _JoinBand({required this.signedIn});
  final bool signedIn;
  @override
  Widget build(BuildContext context) {
    final audiences = [
      (Icons.person_outline, 'Residents and jobseekers', 'Find work, training and livelihood support. Free.', 'Create a free profile', '/register'),
      (
        Icons.storefront_outlined,
        'Employers',
        'Post vacancies once PESO verifies your business, and review applicants.',
        'Register your business',
        '/register?role=employer',
      ),
      (
        Icons.account_balance_outlined,
        'Training providers',
        'List your courses and manage enrolments and certificates.',
        'Register your institution',
        '/register?role=training_provider',
      ),
    ];
    return _Band(
      color: AppColors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionIntro(title: 'Who it is for', text: 'Everyone who keeps work moving in Cabadbaran has a place here.'),
          ResponsiveGrid(
            minItemWidth: 300,
            maxColumns: 3,
            children: [
              for (final (icon, title, text, action, route) in audiences)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, color: AppColors.navy, size: 28),
                        const SizedBox(height: 14),
                        Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18)),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 48,
                          child: Text(text, style: const TextStyle(color: AppColors.textMuted, height: 1.5)),
                        ),
                        const SizedBox(height: 14),
                        if (!signedIn)
                          TextButton(
                            style: TextButton.styleFrom(padding: EdgeInsets.zero),
                            onPressed: () => context.go(route),
                            child: Text(action),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
