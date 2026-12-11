import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../admin/admin_pages.dart' show showSetupLinkDialog;
import '../auth/auth_controller.dart';
import '../profile/profile_controller.dart' show Json;
import '../profile/profile_sections.dart' show SectionCard;

/// True when the signed-in user is the owner of this business or institution.
bool isOrgOwner(WidgetRef ref, Json org) {
  final me = ref.watch(authControllerProvider.select((s) => s.user?.id));
  return ((org['members'] as List?) ?? const []).cast<Json>().any((m) => m['id'] == me && m['is_owner'] == true);
}

/// Staff accounts of a business (`apiBase: 'businesses'`) or training institution (`'training-providers'`).
/// The owner invites, re-sends links, hands over ownership and removes staff; staff only see the list.
class OrgStaffCard extends ConsumerWidget {
  const OrgStaffCard({super.key, required this.org, required this.apiBase, required this.noun, required this.onChanged});
  final Json org;
  final String apiBase;
  final String noun; // 'business' or 'institution'
  final VoidCallback onChanged;

  String get _path => '/$apiBase/${org['id']}/staff';

  Future<void> _invite(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController();
    final email = TextEditingController();
    final position = TextEditingController();
    Json? result;
    final ok = await FormDialog.show(
      context,
      title: 'Invite a staff member',
      submitLabel: 'Create account',
      builder: (context, setState) => [
        Text('Staff can post and manage listings and handle applicants for this $noun. Only you, as the owner, can edit '
            'its details and documents and manage staff.'),
        formGap,
        TextFormField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Full name'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Enter the name' : null,
        ),
        formGap,
        TextFormField(
          controller: email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Their own e-mail address', helperText: 'A new account is created for this address.'),
          validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'Enter a valid e-mail address',
        ),
        formGap,
        TextFormField(controller: position, decoration: const InputDecoration(labelText: 'Position (optional)', hintText: 'e.g. HR officer')),
      ],
      onSubmit: () async {
        result = await ref.read(apiClientProvider).post(_path, {
          'displayName': name.text.trim(),
          'email': email.text.trim(),
          if (position.text.trim().isNotEmpty) 'position': position.text.trim(),
        }) as Json;
      },
    );
    if (ok != true || result == null) return;
    onChanged();
    if (context.mounted) await showSetupLinkDialog(context, result!, purpose: 'staff');
  }

  Future<bool> _confirm(BuildContext context, String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
          ],
        ),
      ) ==
      true;

  Future<void> _act(BuildContext context, WidgetRef ref, String action, Json m) async {
    final name = m['display_name'] as String? ?? 'this person';
    final api = ref.read(apiClientProvider);
    try {
      switch (action) {
        case 'link':
          final r = await api.post('$_path/${m['id']}/setup-link') as Json;
          if (context.mounted) await showSetupLinkDialog(context, r, purpose: 'staff');
        case 'owner':
          if (!await _confirm(context, 'Make $name the owner?',
              '$name will be able to edit the $noun\'s details and documents and manage staff. You stay on as staff and can no longer do those things.',
              'Make owner')) {
            return;
          }
          await api.post('$_path/${m['id']}/make-owner');
        case 'remove':
          if (!await _confirm(context, 'Remove $name?',
              '$name will lose access to this $noun at once. If the account was created for this $noun only, it is deactivated.',
              'Remove')) {
            return;
          }
          await api.delete('$_path/${m['id']}');
      }
      onChanged();
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ((org['members'] as List?) ?? const []).cast<Json>();
    final owner = isOrgOwner(ref, org);
    final suspended = org['verification_status'] == 'suspended';
    final ownerName = members.where((m) => m['is_owner'] == true).map((m) => m['display_name']).firstOrNull;
    return SectionCard(
      title: 'Staff accounts',
      onAction: owner && !suspended ? () => _invite(context, ref) : null,
      actionLabel: 'Invite staff',
      actionIcon: Icons.person_add_alt_1_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!owner)
          Text('You are staff of this $noun. Only the owner${ownerName != null ? ' ($ownerName)' : ''} can edit its details and '
              'documents and manage staff.', style: const TextStyle(color: AppColors.textMuted))
        else if (members.length == 1)
          Text('Only you can sign in for this $noun. Invite co-workers (for example HR staff) so they can manage listings and '
              'applicants with their own account.', style: const TextStyle(color: AppColors.textMuted)),
        for (final m in members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(m['is_owner'] == true ? Icons.verified_user_outlined : Icons.person_outline),
            title: Text(m['display_name'] as String? ?? '—'),
            subtitle: Text([
              if (m['position'] != null) m['position'],
              if (m['email'] != null) m['email'],
              if (m['is_owner'] == true) 'Owner',
              if (m['setup_pending'] == true) 'Invite not accepted yet',
              if (m['status'] == 'deactivated') 'Deactivated',
            ].join(' · ')),
            trailing: owner && m['is_owner'] != true
                ? PopupMenuButton<String>(
                    tooltip: 'Staff actions',
                    onSelected: (a) => _act(context, ref, a, m),
                    itemBuilder: (_) => [
                      if (m['setup_pending'] == true) const PopupMenuItem(value: 'link', child: Text('New set-up link')),
                      if (m['setup_pending'] != true) const PopupMenuItem(value: 'owner', child: Text('Make owner')),
                      const PopupMenuItem(value: 'remove', child: Text('Remove')),
                    ],
                  )
                : null,
          ),
      ]),
    );
  }
}
