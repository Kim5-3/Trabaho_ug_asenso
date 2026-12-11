import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets.dart';
import '../dashboard/app_shell.dart';
import 'certificate_widgets.dart';
import 'profile_controller.dart';
import 'profile_dialogs.dart';
import 'profile_sections.dart';

/// The signed-in resident's skills-based profile (Community Employment Registry).
/// With [residentId], staff edit the profile of a staff-managed resident (registered on their behalf, no online
/// account yet). The server refuses staff edits once the resident manages the profile themselves.
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key, this.residentId});

  final String? residentId;
  bool get _staff => residentId != null;

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, String kind, Json entry, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete entry?'),
        content: Text(_staff ? 'Remove "$label" from this profile?' : 'Remove "$label" from your profile?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(profileEditorProvider(residentId).notifier).deleteEntry(kind, entry['id'] as String);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = profileEditorProvider(residentId);
    final async = ref.watch(provider);
    return AppShell(
      title: _staff ? 'Resident profile' : 'My profile',
      child: async.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (e, _) => Column(
          children: [
            MessageBanner.error(_staff ? 'Could not load this profile: $e' : 'Could not load your profile: $e'),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton(onPressed: () => ref.invalidate(provider), child: const Text('Try again')),
          ],
        ),
        data: (profile) {
          const gap = SizedBox(height: AppSpacing.md);
          // Staff opened a resident who manages their own profile: nothing here is editable for them.
          final readOnly = _staff && profile.profile['staff_managed'] != true;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_staff) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => context.go('/app/residents/$residentId'),
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Back to resident record'),
                  ),
                ),
                Text(profile.fullName, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: AppSpacing.sm),
                if (profile.profile['staff_managed'] == true)
                  MessageBanner.info(
                    "Staff-managed profile. You are encoding on the resident's behalf: enter only what "
                    'the resident told you or showed you, and every change is recorded in the audit log.',
                  )
                else
                  MessageBanner.info(
                    'This resident now manages their own profile online. Staff can no longer change it.',
                  ),
              ] else ...[
                Text('My profile', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                const Text(
                  'No resume needed. The skills and experience you add here are used to match you with opportunities.',
                  style: TextStyle(color: AppColors.textMuted),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              if (!readOnly) ...[
                CompletenessCard(profile: profile),
                gap,
                BasicsSection(
                  profile: profile,
                  onEdit: () => editBasics(context, ref, profile, residentId: residentId),
                ),
                gap,
                SkillsSection(
                  profile: profile,
                  onEdit: () => editSkills(context, ref, profile, residentId: residentId),
                ),
                gap,
                CategoriesSection(
                  profile: profile,
                  onEdit: () => editPreferredCategories(context, ref, profile, residentId: residentId),
                ),
                gap,
                EntryListSection(
                  title: 'Work experience',
                  entries: profile.experience,
                  emptyText: 'No work experience added. Informal work counts too.',
                  titleOf: (e) => e['job_title'],
                  subtitleOf: experienceSubtitle,
                  onAdd: () => editExperience(context, ref, null, residentId),
                  onEdit: (e) => editExperience(context, ref, e, residentId),
                  onDelete: (e) => _confirmDelete(context, ref, 'experience', e, e['job_title']),
                ),
                gap,
                EntryListSection(
                  title: 'Education',
                  entries: profile.education,
                  emptyText: 'No schools added yet.',
                  titleOf: (e) => e['school_name'],
                  subtitleOf: educationSubtitle,
                  onAdd: () => editEducation(context, ref, null, residentId),
                  onEdit: (e) => editEducation(context, ref, e, residentId),
                  onDelete: (e) => _confirmDelete(context, ref, 'education', e, e['school_name']),
                ),
                gap,
                EntryListSection(
                  title: 'Certifications and licenses',
                  entries: profile.certifications,
                  emptyText: 'No certifications added.',
                  titleOf: (e) => e['name'],
                  subtitleOf: certificationSubtitle,
                  trailingOf: (e) => CertificateDetails(cert: e, editorId: residentId, editable: true),
                  onAdd: () => editCertification(context, ref, null, residentId),
                  onEdit: (e) => editCertification(context, ref, e, residentId),
                  onDelete: (e) => _confirmDelete(context, ref, 'certifications', e, e['name']),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
