import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/reference_data.dart';
import '../core/theme.dart';

/// Brand mark: text-based so it stays sharp and needs no image asset.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context) {
    final color = light ? Colors.white : AppColors.navy;
    return Semantics(
      label: 'Trabaho ug Asenso home',
      button: true,
      child: InkWell(
        onTap: () => context.go('/'),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            // The mark: the climb (asenso) over the river. Source: assets/brand/mark.svg.
            Container(
              width: 36,
              height: 36,
              decoration: light
                  ? BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0x33FFFFFF)))
                  : null,
              child: Image.asset('assets/brand/mark.png', width: 36, height: 36, filterQuality: FilterQuality.medium, excludeFromSemantics: true),
            ),
            const SizedBox(width: 10),
            // Stacks onto two lines on narrow screens instead of shrinking or pushing the header past the edge.
            Flexible(
              child: LayoutBuilder(builder: (context, c) {
                final stacked = c.maxWidth < 150;
                return Text(stacked ? 'Trabaho ug\nAsenso' : 'Trabaho ug Asenso',
                    maxLines: stacked ? 2 : 1,
                    overflow: TextOverflow.fade,
                    softWrap: stacked,
                    style: TextStyle(fontFamily: AppFonts.heading, color: color, fontWeight: FontWeight.w700,
                        fontSize: stacked ? 14 : (c.maxWidth < 190 ? 15.5 : 18), height: stacked ? 1.1 : null, letterSpacing: -0.2));
              }),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Centers a column of the given max width; content inside it starts at its left edge.
/// The default width uses most of a desktop screen; forms pass a narrower [maxWidth]. Side padding grows with the screen.
/// Horizontal page padding: 16 on phones, 24 on tablets, 40 on desktops.
double sidePadding(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return w < 600 ? AppSpacing.md : (w < 1100 ? AppSpacing.lg : 40);
}

class Constrained extends StatelessWidget {
  const Constrained({super.key, required this.child, this.maxWidth = 1440, this.padding, this.alignStart = false});
  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;

  /// Anchor to the left edge instead of centring (signed-in pages, next to the menu).
  final bool alignStart;

  @override
  Widget build(BuildContext context) => Align(
        alignment: alignStart ? Alignment.topLeft : Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(
            width: double.infinity,
            child: Padding(padding: padding ?? EdgeInsets.symmetric(horizontal: sidePadding(context)), child: child),
          ),
        ),
      );
}

/// Inline notice. Info (blue), error (red), success (green) or warning (amber); announced to screen readers.
class MessageBanner extends StatelessWidget {
  const MessageBanner.error(this.message, {super.key}) : tone = BannerTone.error;
  const MessageBanner.info(this.message, {super.key}) : tone = BannerTone.info;
  const MessageBanner.success(this.message, {super.key}) : tone = BannerTone.success;
  const MessageBanner.warning(this.message, {super.key}) : tone = BannerTone.warning;
  final String message;
  final BannerTone tone;

  bool get isError => tone == BannerTone.error;

  @override
  Widget build(BuildContext context) {
    final (Color fg, Color bg, IconData icon) = switch (tone) {
      BannerTone.error => (AppColors.danger, AppColors.dangerSoft, Icons.error_outline),
      BannerTone.success => (AppColors.successText, AppColors.greenSoft, Icons.check_circle_outline),
      BannerTone.warning => (AppColors.amber, AppColors.amberSoft, Icons.warning_amber_rounded),
      BannerTone.info => (AppColors.blue, AppColors.blueSoft, Icons.info_outline),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppSpacing.radiusControl),
          border: Border(left: BorderSide(color: fg, width: 4)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: fg, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: const TextStyle(color: AppColors.text, height: 1.45))),
        ]),
      ),
    );
  }
}

enum BannerTone { info, error, success, warning }

/// Status label used across the system: a coloured dot and text on a soft tint of the same colour.
/// [color] should be a text-safe colour (success/danger/amber/blue/navy/muted), never gold or light green.
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.text, {super.key, this.color = AppColors.textMuted, this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.22)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null)
            Icon(icon, size: 14, color: color)
          else
            Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(text, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2)),
          ),
        ]),
      );
}

/// Page title block: heading, one line of explanation, and the page's actions (wrap under on narrow screens).
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.leading});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (leading != null) ...[leading!, const SizedBox(height: 6)],
      Text(title, style: t.headlineSmall),
      if (subtitle != null) ...[
        const SizedBox(height: 6),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Text(subtitle!, style: const TextStyle(color: AppColors.textMuted, fontSize: 15.5, height: 1.5))),
      ],
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: LayoutBuilder(builder: (context, c) {
        if (actions.isEmpty) return SizedBox(width: double.infinity, child: text);
        if (c.maxWidth < 720) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            text,
            const SizedBox(height: AppSpacing.md),
            Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: actions),
          ]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: text),
          const SizedBox(width: AppSpacing.md),
          Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: actions),
        ]);
      }),
    );
  }
}

/// Section heading inside a page, with an optional link-style action on the right ("See all").
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.action, this.onAction, this.subtitle});
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
              if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle!, style: const TextStyle(color: AppColors.textMuted))),
            ]),
          ),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ]),
      );
}

/// What to show when a list has nothing in it: what is missing and the one thing to do next.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, this.message, this.icon = Icons.inbox_outlined, this.actionLabel, this.onAction, this.compact = false});
  final String title;
  final String? message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? AppSpacing.md : AppSpacing.xl, horizontal: AppSpacing.md),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: compact ? 44 : 56,
                height: compact ? 44 : 56,
                decoration: BoxDecoration(color: AppColors.blueSoft, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: AppColors.blue, size: compact ? 22 : 28),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(message!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted, height: 1.5)),
              ],
              if (actionLabel != null) ...[
                const SizedBox(height: AppSpacing.md),
                OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ]),
          ),
        ),
      );
}

/// A failed load: what happened in plain words and a way to try again.
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg, horizontal: AppSpacing.md),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off_outlined, color: AppColors.danger, size: 30),
              const SizedBox(height: AppSpacing.sm),
              Text(message, textAlign: TextAlign.center, style: const TextStyle(height: 1.5)),
              if (onRetry != null) ...[
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh, size: 18), label: const Text('Try again')),
              ],
            ]),
          ),
        ),
      );
}

/// Placeholder blocks shown while content loads. Pulses gently unless the device asks for reduced motion.
class SkeletonBlock extends StatefulWidget {
  const SkeletonBlock({super.key, this.height = 16, this.width = double.infinity, this.radius = 6});
  final double height, width, radius;
  @override
  State<SkeletonBlock> createState() => _SkeletonBlockState();
}

class _SkeletonBlockState extends State<SkeletonBlock> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 1.0, end: 0.55).animate(_c),
        child: Container(
          height: widget.height,
          width: widget.width,
          decoration: BoxDecoration(color: const Color(0xFFE6EBF1), borderRadius: BorderRadius.circular(widget.radius)),
        ),
      );
}

/// A few skeleton cards, for lists that are loading.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 3, this.lines = 2});
  final int count, lines;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        child: Column(children: [
          for (var i = 0; i < count; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md + 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SkeletonBlock(height: 18, width: 240),
                    for (var l = 0; l < lines; l++) ...[const SizedBox(height: 10), SkeletonBlock(height: 12, width: l.isEven ? 360 : 200)],
                  ]),
                ),
              ),
            ),
        ]),
      );
}

/// Raises a card slightly on hover (pointer devices), and keeps it still when reduced motion is requested.
class HoverLift extends StatefulWidget {
  const HoverLift({super.key, required this.child, this.radius = AppSpacing.radius});
  final Widget child;
  final double radius;
  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: still ? Duration.zero : const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hover && !still ? -2 : 0, 0),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(widget.radius), boxShadow: _hover ? appShadowRaised : const []),
        child: widget.child,
      ),
    );
  }
}

/// Headline figure with an icon, for dashboards. Tapping opens the page behind the number.
class MetricCard extends StatelessWidget {
  const MetricCard({super.key, required this.label, required this.value, required this.icon, this.color = AppColors.navy, this.caption, this.onTap});
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final card = Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          // Equal heights in a row on wider screens; compact when the cards stack on a phone.
          constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).width < 600 ? 0 : 128),
          padding: const EdgeInsets.all(AppSpacing.md + 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted, fontSize: 14, fontWeight: FontWeight.w700, height: 1.3)),
                const SizedBox(height: 4),
                Text(value, style: const TextStyle(fontFamily: AppFonts.heading, fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.text, height: 1.1)),
                if (caption != null)
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted, fontSize: 13))),
              ]),
            ),
            if (onTap != null) const Icon(Icons.chevron_right, color: AppColors.textMuted),
          ]),
        ),
      ),
    );
    return onTap == null ? card : HoverLift(child: card);
  }
}

/// Lays children out in equal columns that drop to fewer columns on narrower widths.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({super.key, required this.children, this.minItemWidth = 260, this.spacing = AppSpacing.md, this.maxColumns = 4});
  final List<Widget> children;
  final double minItemWidth, spacing;
  final int maxColumns;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = ((c.maxWidth + spacing) / (minItemWidth + spacing)).floor().clamp(1, maxColumns);
        final w = (c.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(spacing: spacing, runSpacing: spacing, children: [for (final ch in children) SizedBox(width: w, child: ch)]);
      });
}

/// Small live indicator of API + database health (doubles as the end-to-end connectivity check).
class SystemStatusChip extends ConsumerWidget {
  const SystemStatusChip({super.key, this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(systemHealthProvider);
    final (Color dot, String label) = health.when(
      data: (h) => h['database']?['connected'] == true
          ? (AppColors.success, 'System online')
          : (AppColors.amber, 'Database unavailable'),
      loading: () => (Colors.grey, 'Checking system…'),
      error: (_, _) => (AppColors.danger, 'Server unreachable'),
    );
    return Tooltip(
      message: 'Tap to re-check',
      child: InkWell(
        onTap: () => ref.invalidate(systemHealthProvider),
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12.5, color: light ? Colors.white70 : AppColors.textMuted)),
          ]),
        ),
      ),
    );
  }
}

/// A button that shows a spinner while its async action runs and ignores repeat taps.
class BusyButton extends StatelessWidget {
  const BusyButton({super.key, required this.label, required this.busy, required this.onPressed});
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            : Text(label),
      );
}
