import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../shared/widgets.dart';
import '../auth/privacy_notice.dart';
import '../jobs/job_widgets.dart' show PublicScaffold;

/// What the system is, who runs it, and how it treats personal data. Public.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget para(String s) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(s, style: const TextStyle(fontSize: 16.5, height: 1.65)),
    );
    final story = Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Connecting local skills to local opportunities.', style: t.titleLarge),
            const SizedBox(height: AppSpacing.md),
            para(
              'Trabaho ug Asenso ("work and progress") brings the employment, training and livelihood services available '
              'to Cabadbaran residents into one place. Residents keep a single profile; employers and training providers '
              'publish opportunities after they are verified; and the Public Employment Service Office (PESO) and barangay '
              'offices use the same records to refer and assist people.',
            ),
            para(
              'Job suggestions are ranked by how well a vacancy fits the skills, education and experience in a profile. '
              'The ranking helps people find openings; it does not decide who is hired. Employers, training providers '
              'and programme offices make their own decisions.',
            ),
            para(
              'The opportunity map shows where jobs, training venues and service offices are. Only locations that have '
              'been checked are pinned, and the homes of residents are never shown.',
            ),
            para(
              'This is a pilot. It supports the work of PESO and does not replace it: you can still go to the PESO office '
              'or your barangay hall, and staff there can register and assist you.',
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton(onPressed: () => context.go('/register'), child: const Text('Create a free profile')),
                OutlinedButton(onPressed: () => context.go('/privacy'), child: const Text('Read the privacy notice')),
              ],
            ),
          ],
        ),
      ),
    );
    const facts = [
      _Fact(
        icon: Icons.verified_outlined,
        title: 'Verified listings',
        text: 'Employers and training providers are checked by PESO before anything they post is published.',
      ),
      _Fact(
        icon: Icons.lock_outline,
        title: 'Your data, your choice',
        text: 'You decide whether employers can see your profile, and you can delete your account at any time.',
      ),
      _Fact(
        icon: Icons.groups_outlined,
        title: 'Assisted access',
        text: 'No phone or e-mail? Barangay and PESO staff can register you and print referral slips for you.',
      ),
    ];
    final credits = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Image credits', style: t.titleMedium),
        const SizedBox(height: 6),
        const SelectableText(
          'Home page photo: "Cabadbaran Public Market" by Lucky Ambago Purok Otso, licensed under CC BY-SA 4.0 '
          '(creativecommons.org/licenses/by-sa/4.0). Source: commons.wikimedia.org/wiki/File:Cabadbaran_Public_Market.jpg.\n'
          'Sign-in page photo: "Puting Bato (Panorama)" by Lucky Ambago Purok Otso, licensed under CC BY-SA 4.0. '
          'Source: commons.wikimedia.org/wiki/File:Puting_Bato_(Panorama).jpg.\n'
          'Both photos are cropped or resized, lightly brightened and shown under a colour overlay.',
          style: TextStyle(color: AppColors.textMuted, height: 1.6),
        ),
      ],
    );
    return PublicScaffold(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageHeader(
            title: 'About Trabaho ug Asenso',
            subtitle: 'A GIS-based and AI-assisted community employment, skills development and livelihood opportunity matching system for Cabadbaran City.',
          ),
          LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth < 1100) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    story,
                    const SizedBox(height: AppSpacing.lg),
                    ResponsiveGrid(minItemWidth: 300, maxColumns: 3, children: facts),
                    const SizedBox(height: AppSpacing.xl),
                    credits,
                  ],
                );
              }
              // Wide: the story keeps a readable line length; the facts and credits use the rest of the width.
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: (box.maxWidth * 0.55).clamp(640.0, 860.0), child: story),
                  const SizedBox(width: AppSpacing.xl),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ResponsiveGrid(minItemWidth: 300, maxColumns: 2, children: facts),
                        const SizedBox(height: AppSpacing.xl),
                        credits,
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title, text;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppColors.blue, size: 26),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          SizedBox(
            height: 72,
            child: Text(text, style: const TextStyle(color: AppColors.textMuted, height: 1.5)),
          ),
        ],
      ),
    ),
  );
}

/// The privacy notice as a page, so it can be linked from the footer and read before registering.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});
  @override
  Widget build(BuildContext context) => PublicScaffold(
    maxWidth: 900,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeader(
          title: 'Privacy notice',
          subtitle: 'How Trabaho ug Asenso collects, uses and protects personal data under the Data Privacy Act of 2012 (RA 10173).',
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: SelectableText(privacyNoticeText.trim(), style: const TextStyle(fontSize: 16, height: 1.65)),
          ),
        ),
      ],
    ),
  );
}
