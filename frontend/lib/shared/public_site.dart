import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/session.dart';
import 'widgets.dart';

/// Main sections of the public website, in navigation order.
const publicSections = <(String, String, IconData)>[
  ('/', 'Home', Icons.home_outlined),
  ('/jobs', 'Find jobs', Icons.work_outline),
  ('/training', 'Training', Icons.school_outlined),
  ('/livelihood', 'Livelihood', Icons.storefront_outlined),
  ('/map', 'Opportunity map', Icons.map_outlined),
  ('/about', 'About', Icons.info_outline),
];

/// Horizontal padding of the website's content column (header, sections, footer all line up on it).
double siteGutter(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  if (w < 600) return 20;
  if (w < 1100) return 32;
  // Large screens: the margin grows with the window (5 %), so the content uses the width instead of floating in the centre.
  return (w * 0.05).clamp(48.0, 120.0);
}

/// Width of the website's content column.
const siteMaxWidth = 2200.0;

bool _isActive(String route, String location) => route == '/' ? location == '/' : (location == route || location.startsWith('$route/'));

/// Sticky header for the public website: logo, the six sections, and sign-in / register (or the dashboard).
/// Below 1180 px the sections move into a side menu so nothing is squeezed.
class PublicNavBar extends ConsumerWidget implements PreferredSizeWidget {
  const PublicNavBar({super.key});

  @override
  Size get preferredSize => const Size.fromHeight(72);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(authControllerProvider).status == AuthStatus.signedIn;
    final location = GoRouterState.of(context).matchedLocation;
    final width = MediaQuery.sizeOf(context).width;
    final full = width >= 1180;
    final pad = siteGutter(context);

    return Material(
      color: Colors.white,
      child: Container(
        height: 72,
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.border)),
        ),
        alignment: Alignment.center,
        child: Container(
          constraints: const BoxConstraints(maxWidth: siteMaxWidth),
          padding: EdgeInsets.symmetric(horizontal: pad),
          child: Row(
            children: [
              if (full) const AppLogo() else const Expanded(child: Align(alignment: Alignment.centerLeft, child: AppLogo())),
              if (full) ...[
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final (route, label, _) in publicSections)
                          _NavLink(label: label, active: _isActive(route, location), onTap: () => context.go(route)),
                      ],
                    ),
                  ),
                ),
              ],
              if (signedIn && width < 480)
                IconButton(tooltip: 'My dashboard', onPressed: () => context.go('/app'), icon: const Icon(Icons.space_dashboard_outlined))
              else if (signedIn)
                FilledButton.icon(
                  onPressed: () => context.go('/app'),
                  icon: const Icon(Icons.space_dashboard_outlined, size: 18),
                  label: const Text('Dashboard'),
                )
              else if (width >= 480) ...[
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: AppColors.navy, minimumSize: const Size(64, 44)),
                  onPressed: () => context.go('/login'),
                  child: const Text('Sign in'),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton(onPressed: () => context.go('/register'), child: const Text('Register')),
              ],
              if (!full) ...[
                const SizedBox(width: AppSpacing.xs),
                Builder(
                  builder: (context) => IconButton(tooltip: 'Menu', icon: const Icon(Icons.menu), onPressed: () => Scaffold.of(context).openEndDrawer()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NavLink extends StatefulWidget {
  const _NavLink({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;
  @override
  State<_NavLink> createState() => _NavLinkState();
}

class _NavLinkState extends State<_NavLink> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final on = widget.active || _hover;
    return Semantics(
      selected: widget.active,
      link: true,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (h) => setState(() => _hover = h),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 72,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: widget.active ? AppColors.gold : (_hover ? AppColors.border : Colors.transparent), width: 3)),
          ),
          child: Text(
            widget.label,
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: on ? AppColors.navy : AppColors.textMuted),
          ),
        ),
      ),
    );
  }
}

/// Side menu for the public website on tablets and phones.
class PublicNavDrawer extends ConsumerWidget {
  const PublicNavDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(authControllerProvider).status == AuthStatus.signedIn;
    final location = GoRouterState.of(context).matchedLocation;
    void go(String r) {
      Navigator.pop(context);
      context.go(r);
    }

    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  const Expanded(child: AppLogo()),
                  IconButton(tooltip: 'Close menu', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  for (final (route, label, icon) in publicSections)
                    _DrawerLink(icon: icon, label: label, active: _isActive(route, location), onTap: () => go(route)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: signedIn
                  ? FilledButton(onPressed: () => go('/app'), child: const Text('Go to my dashboard'))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton(onPressed: () => go('/register'), child: const Text('Register')),
                        const SizedBox(height: AppSpacing.sm),
                        OutlinedButton(onPressed: () => go('/login'), child: const Text('Sign in')),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerLink extends StatelessWidget {
  const _DrawerLink({required this.icon, required this.label, required this.active, required this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: active,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: active ? AppColors.blueSoft : null,
          border: Border(left: BorderSide(color: active ? AppColors.gold : Colors.transparent, width: 4)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: active ? AppColors.navy : AppColors.textMuted),
            const SizedBox(width: 16),
            Text(
              label,
              style: TextStyle(fontSize: 16, fontWeight: active ? FontWeight.w700 : FontWeight.w400, color: AppColors.text),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Site footer: what the service is, where to go, and the legal notices.
class SiteFooter extends StatelessWidget {
  const SiteFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final pad = siteGutter(context);
    const faint = Color(0xBFFFFFFF);
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppLogo(light: true),
        const SizedBox(height: AppSpacing.md),
        const Text(
          'Connecting local skills to local opportunities.',
          style: TextStyle(fontFamily: AppFonts.heading, color: Colors.white, fontWeight: FontWeight.w600, fontSize: 16),
        ),
        const SizedBox(height: AppSpacing.sm),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: const Text(
            'A community employment, skills development and livelihood service for Cabadbaran City, Agusan del Norte. '
            'It supports the Public Employment Service Office (PESO) and does not replace it.',
            style: TextStyle(color: faint, height: 1.55),
          ),
        ),
      ],
    );
    final columns = [
      _FooterColumn('Opportunities', const [('Find jobs', '/jobs'), ('Training', '/training'), ('Livelihood', '/livelihood'), ('Opportunity map', '/map')]),
      _FooterColumn('Get started', const [
        ('Create a free profile', '/register'),
        ('Register as an employer', '/register?role=employer'),
        ('Register a training provider', '/register?role=training_provider'),
        ('Check a referral slip', '/verify-referral'),
      ]),
      _FooterColumn('About', const [('About the system', '/about'), ('Privacy notice', '/privacy'), ('Sign in', '/login')]),
    ];

    return Container(
      width: double.infinity,
      color: AppColors.navyDark,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: siteMaxWidth),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 56, pad, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (width >= 1000)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: about),
                      for (final c in columns) Expanded(flex: 3, child: c),
                    ],
                  )
                else ...[
                  about,
                  const SizedBox(height: AppSpacing.xl),
                  Wrap(spacing: AppSpacing.xxl, runSpacing: AppSpacing.lg, children: columns),
                ],
                const SizedBox(height: 40),
                const Divider(color: Color(0x26FFFFFF)),
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.lg,
                  runSpacing: AppSpacing.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('© ${DateTime.now().year} Trabaho ug Asenso · Cabadbaran City. Pilot version.', style: const TextStyle(color: faint, fontSize: 13.5)),
                    const SystemStatusChip(light: true),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterColumn extends StatelessWidget {
  const _FooterColumn(this.title, this.links);
  final String title;
  final List<(String, String)> links;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        title,
        style: const TextStyle(color: AppColors.gold, fontWeight: FontWeight.w700, fontSize: 14.5),
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final (label, route) in links)
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 6),
            minimumSize: const Size(0, 36),
            alignment: Alignment.centerLeft,
            textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w400, fontSize: 15),
          ),
          onPressed: () => context.go(route),
          child: Text(label),
        ),
    ],
  );
}
