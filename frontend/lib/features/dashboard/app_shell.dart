import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import '../notifications/notification_pages.dart' show NotificationBell;

class NavItem {
  const NavItem(this.label, this.icon, this.route, [this.group = '']);
  final String label;
  final IconData icon;
  final String route;

  /// Menu section heading; items are listed grouped in this order.
  final String group;
}

/// Navigation entries for the features this account may use, grouped into menu sections.
List<NavItem> navItemsFor(SessionUser user) {
  final analytics = user.can('analytics.view_citywide') || user.can('analytics.view_barangay');
  return [
    const NavItem('Dashboard', Icons.space_dashboard_outlined, '/app'),
    // A resident's own records.
    if (user.role == 'resident') const NavItem('My profile', Icons.badge_outlined, '/app/profile', 'My activity'),
    if (user.can('recommendations.view_own')) const NavItem('Recommended jobs', Icons.auto_awesome_outlined, '/app/recommendations', 'My activity'),
    if (user.can('recommendations.view_own')) const NavItem('Skills to learn', Icons.trending_up, '/app/skills-gap', 'My activity'),
    if (user.can('jobs.apply')) const NavItem('My applications', Icons.assignment_outlined, '/app/applications', 'My activity'),
    if (user.can('training.apply')) const NavItem('My trainings', Icons.school_outlined, '/app/trainings', 'My activity'),
    if (user.can('livelihood.apply')) const NavItem('My livelihood', Icons.volunteer_activism_outlined, '/app/livelihood/applications', 'My activity'),
    if (user.can('jobs.apply')) const NavItem('Referrals & outcomes', Icons.assignment_ind_outlined, '/app/my-referrals', 'My activity'),
    // Employers and training providers.
    if (user.can('business.manage_own')) const NavItem('My business', Icons.storefront_outlined, '/app/business', 'My organisation'),
    if (user.can('jobs.manage_own')) const NavItem('Vacancies', Icons.work_outline, '/app/vacancies', 'My organisation'),
    if (user.can('training.manage_own')) const NavItem('My institution', Icons.account_balance_outlined, '/app/institution', 'My organisation'),
    if (user.can('training.manage_own')) const NavItem('Programmes', Icons.school_outlined, '/app/programs', 'My organisation'),
    // Staff casework.
    if (user.can('resident.read_scoped')) const NavItem('Residents', Icons.groups_outlined, '/app/residents', 'Services'),
    if (user.can('referrals.create') || user.can('referrals.manage')) const NavItem('Referrals', Icons.assignment_ind_outlined, '/app/referrals', 'Services'),
    if (user.can('referrals.create')) const NavItem('Open jobs', Icons.work_history_outlined, '/jobs', 'Services'),
    if (user.can('livelihood.manage')) const NavItem('Livelihood', Icons.volunteer_activism_outlined, '/app/livelihood', 'Services'),
    if (user.can('outcomes.manage')) const NavItem('Outcomes', Icons.emoji_events_outlined, '/app/outcomes', 'Services'),
    if (user.can('notifications.broadcast')) const NavItem('Announcements', Icons.campaign_outlined, '/app/announcements', 'Services'),
    // Checks before publication.
    if (user.can('business.verify') || user.can('provider.verify')) const NavItem('Verification', Icons.fact_check_outlined, '/app/verification', 'Review'),
    if (user.can('jobs.approve') || user.can('training.approve')) const NavItem('Listing review', Icons.rule_outlined, '/app/review', 'Review'),
    if (user.can('certificates.verify')) const NavItem('Certificates', Icons.workspace_premium_outlined, '/app/certificates', 'Review'),
    // Figures and places.
    if (analytics) const NavItem('Analytics', Icons.query_stats, '/app/analytics', 'Insights'),
    if (analytics) const NavItem('Barangay overview', Icons.location_city_outlined, '/app/map/barangays', 'Insights'),
    if (analytics) const NavItem('Skills demand', Icons.insights_outlined, '/app/skills-demand', 'Insights'),
    if (user.can('reports.export')) const NavItem('Reports', Icons.summarize_outlined, '/app/reports', 'Insights'),
    if (user.can('locations.manage')) const NavItem('Maps & locations', Icons.map_outlined, '/app/map', 'Insights'),
    // System administration.
    if (user.can('users.manage')) const NavItem('Users', Icons.admin_panel_settings_outlined, '/app/admin/users', 'Administration'),
    if (user.can('matching.configure')) const NavItem('Matching settings', Icons.tune, '/app/admin/matching', 'Administration'),
    if (user.can('audit.read')) const NavItem('Audit log', Icons.history_edu_outlined, '/app/admin/audit', 'Administration'),
    if (user.can('settings.manage')) const NavItem('System settings', Icons.settings_outlined, '/app/admin/settings', 'Administration'),
    const NavItem('Account', Icons.manage_accounts_outlined, '/app/account', 'Account'),
  ];
}

/// Responsive authenticated layout: side rail on wide screens, drawer on narrow screens.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    if (user == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final items = navItemsFor(user);
    final location = GoRouterState.of(context).matchedLocation;
    // Longest matching prefix, so /app/residents/123 highlights 'Residents'.
    var selected = 0;
    for (var i = 0; i < items.length; i++) {
      final r = items[i].route;
      if ((location == r || location.startsWith('$r/')) && r.length >= items[selected].route.length) selected = i;
    }
    final wide = MediaQuery.sizeOf(context).width >= 900;

    final userMenu = PopupMenuButton<String>(
      tooltip: 'Account menu',
      onSelected: (v) {
        if (v == 'account') context.go('/app/account');
        if (v == 'logout') ref.read(authControllerProvider.notifier).logout();
      },
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, child: Text('${user.displayName}\n${user.roleLabel}')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'account', child: Text('Account settings')),
        const PopupMenuItem(value: 'logout', child: Text('Sign out')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: CircleAvatar(
          backgroundColor: AppColors.navy,
          child: Text(user.displayName.isEmpty ? '?' : user.displayName[0].toUpperCase(),
              style: const TextStyle(color: Colors.white)),
        ),
      ),
    );

    void logout() => ref.read(authControllerProvider.notifier).logout();

    final appBar = AppBar(
      toolbarHeight: 64,
      title: Text(title),
      actions: [if (wide) const SystemStatusChip(), const NotificationBell(), userMenu],
    );
    final content = SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Constrained(maxWidth: 1600, alignStart: true, child: child),
    );

    if (!wide) {
      return Scaffold(
        appBar: appBar,
        drawer: Drawer(
          backgroundColor: AppColors.tealDark,
          shape: const RoundedRectangleBorder(),
          child: SafeArea(
            child: _SideNav(items: items, selected: selected, user: user, onLogout: logout, onSelect: (r) {
              Navigator.pop(context);
              context.go(r);
            }),
          ),
        ),
        body: content,
      );
    }
    // Wide: the navigation column runs the full height; the title bar sits over the content only.
    return Scaffold(
      body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 256,
          child: ColoredBox(
            color: AppColors.tealDark,
            child: _SideNav(items: items, selected: selected, user: user, onLogout: logout, onSelect: context.go),
          ),
        ),
        Expanded(child: Scaffold(appBar: appBar, body: content)),
      ]),
    );
  }
}

/// Dark navigation column: the app's one strong surface. The current page is marked with the signage-yellow bar.
class _SideNav extends StatelessWidget {
  const _SideNav({required this.items, required this.selected, required this.user, required this.onSelect, required this.onLogout});
  final List<NavItem> items;
  final int selected;
  final SessionUser user;
  final void Function(String route) onSelect;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    const faint = Color(0xB3FFFFFF);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(padding: EdgeInsets.fromLTRB(16, 14, 16, 10), child: Align(alignment: Alignment.centerLeft, child: AppLogo(light: true))),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          children: [
            for (final (idx, i) in items.indexed) ...[
              if (i.group.isNotEmpty && (idx == 0 || items[idx - 1].group != i.group))
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 16, 6),
                  child: Semantics(
                    header: true,
                    child: Text(i.group, style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
                  ),
                ),
              _SideItem(item: i, selected: idx == selected, onTap: () => onSelect(i.route)),
            ],
          ],
        ),
      ),
      const Divider(color: Color(0x26FFFFFF), height: 1),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(user.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              Text(user.roleLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: faint, fontSize: 13)),
            ]),
          ),
          IconButton(tooltip: 'Sign out', onPressed: onLogout, icon: const Icon(Icons.logout, color: faint)),
        ]),
      ),
    ]);
  }
}

class _SideItem extends StatelessWidget {
  const _SideItem({required this.item, required this.selected, required this.onTap});
  final NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : const Color(0xC7FFFFFF);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? const Color(0x1FFFFFFF) : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: const Color(0x14FFFFFF),
          focusColor: const Color(0x33FFFFFF),
          child: Container(
            constraints: const BoxConstraints(minHeight: 42),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: selected ? AppColors.signal : Colors.transparent, width: 4)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
            child: Row(children: [
              Icon(item.icon, size: 20, color: selected ? AppColors.signal : fg),
              const SizedBox(width: 14),
              Expanded(
                child: Text(item.label,
                    style: TextStyle(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w400, fontSize: 15)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
