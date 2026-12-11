import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../notifications/notification_pages.dart' show NotificationSettingsCard;
import '../admin/admin_pages.dart' show DeleteAccountCard;
import 'app_shell.dart';

class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    if (user == null) return const SizedBox.shrink();
    final t = Theme.of(context).textTheme;

    return AppShell(
      title: 'Account',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Account settings', style: t.headlineSmall),
        const SizedBox(height: AppSpacing.lg),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Account details', style: t.titleLarge),
              const SizedBox(height: AppSpacing.md),
              _row('Name', user.displayName),
              _row('E-mail', user.email),
              _row('E-mail verified', user.emailVerified ? 'Yes' : 'Not yet'),
              _row('Account type', user.roleLabel),
            ]),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const NotificationSettingsCard(),
        const SizedBox(height: AppSpacing.md),
        const _ChangePasswordCard(),
        if (const {'resident', 'employer', 'training_provider'}.contains(user.role)) ...[
          const SizedBox(height: AppSpacing.md),
          const DeleteAccountCard(),
        ],
      ]),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(label, style: const TextStyle(color: AppColors.textMuted))),
          Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w500))),
        ]),
      );
}

class _ChangePasswordCard extends ConsumerStatefulWidget {
  const _ChangePasswordCard();
  @override
  ConsumerState<_ChangePasswordCard> createState() => _ChangePasswordCardState();
}

class _ChangePasswordCardState extends ConsumerState<_ChangePasswordCard> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController(), _next = TextEditingController(), _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiClientProvider).post('/auth/change-password', {
        'currentPassword': _current.text,
        'newPassword': _next.text,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password changed. Please sign in with your new password.')),
      );
      // All sessions were revoked server-side; sign out locally too.
      await ref.read(authControllerProvider.notifier).logout();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Form(
          key: _form,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Change password', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              if (_error != null) ...[MessageBanner.error(_error!), const SizedBox(height: AppSpacing.md)],
              TextFormField(
                controller: _current,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Current password'),
                validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _next,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters, with a letter and a number'),
                validator: (v) {
                  if (v == null || v.length < 8) return 'At least 8 characters';
                  if (!RegExp(r'[A-Za-z]').hasMatch(v) || !RegExp(r'[0-9]').hasMatch(v)) return 'Include a letter and a number';
                  return null;
                },
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _confirm,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Confirm new password'),
                validator: (v) => v == _next.text ? null : 'Passwords do not match',
              ),
              const SizedBox(height: AppSpacing.lg),
              BusyButton(label: 'Change password', busy: _busy, onPressed: _submit),
            ]),
          ),
        ),
      ),
    );
  }
}
