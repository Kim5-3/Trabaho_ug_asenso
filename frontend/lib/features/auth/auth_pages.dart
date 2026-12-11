import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import 'auth_controller.dart';
import 'privacy_notice.dart';

final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

String? _required(String? v, String label) => (v == null || v.trim().isEmpty) ? '$label is required' : null;

String? _validatePassword(String? v) {
  if (v == null || v.length < 8) return 'At least 8 characters';
  if (!RegExp(r'[A-Za-z]').hasMatch(v)) return 'Include at least one letter';
  if (!RegExp(r'[0-9]').hasMatch(v)) return 'Include at least one number';
  return null;
}

/// Shared frame for the account screens. Desktop: a brand panel (teal, Cabadbaran artwork, the message) beside a
/// clean form column. Tablets and phones: the form alone under a slim header, so nothing is squeezed.
class _AuthScaffold extends StatelessWidget {
  const _AuthScaffold({
    required this.title,
    this.subtitle,
    required this.child,
    this.maxWidth = 440,
    this.panelTitle = 'Work, skills and livelihood in Cabadbaran.',
    this.panelText = 'One free account for jobs, training and livelihood programmes offered with PESO and its partners.',
  });
  final String title;
  final String? subtitle;
  final Widget child;
  final double maxWidth;
  final String panelTitle, panelText;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final split = width >= 1000;
    final t = Theme.of(context).textTheme;

    final vPad = split ? 56.0 : 32.0;
    // Centred vertically when it fits, scrolls when it does not (registration on short screens).
    final form = LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: width < 600 ? 20 : 48, vertical: vPad),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: split ? (box.maxHeight - vPad * 2).clamp(0.0, double.infinity) : 0),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (split) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: AppColors.textMuted, padding: EdgeInsets.zero),
                        onPressed: () => context.go('/'),
                        icon: const Icon(Icons.arrow_back, size: 18),
                        label: const Text('Back to home'),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                  Semantics(
                    header: true,
                    child: Text(title, style: t.headlineMedium?.copyWith(fontSize: width < 600 ? 26 : 30)),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 8),
                    Text(subtitle!, style: const TextStyle(color: AppColors.textMuted, fontSize: 16, height: 1.5)),
                  ],
                  const SizedBox(height: AppSpacing.xl),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (!split) {
      return Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(title: const AppLogo(), toolbarHeight: 64),
        body: form,
      );
    }
    return Scaffold(
      backgroundColor: Colors.white,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 5,
            child: _BrandPanel(title: panelTitle, text: panelText),
          ),
          Expanded(flex: width >= 1400 ? 6 : 5, child: form),
        ],
      ),
    );
  }
}

/// Left half of the account screens. The artwork is assets/brand/landscape.png; a photograph can replace it
/// (declare it in pubspec.yaml); the teal overlay keeps the message readable either way.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel({required this.title, required this.text});
  final String title, text;
  @override
  Widget build(BuildContext context) => Container(
    color: AppColors.navyDark,
    child: Stack(
      children: [
        // Photo: Barangay Puting Bato, Cabadbaran, by Lucky Ambago Purok Otso, CC BY-SA 4.0 (Wikimedia Commons).
        // The credit below is a licence condition; see assets/brand/signin_puting_bato.CREDIT.txt.
        const Positioned.fill(
          child: ExcludeSemantics(
            child: Image(
              image: AssetImage('assets/brand/signin_puting_bato.jpg'),
              fit: BoxFit.cover,
              alignment: Alignment(0, 0.4),
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
        // Shade behind the words at the top and the credit at the bottom; the valley in between stays clear.
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xD9082F3A), Color(0xA6082F3A), Color(0x1F082F3A), Color(0x0D082F3A), Color(0xB3052C39)],
                stops: [0, 0.4, 0.62, 0.85, 1],
              ),
            ),
          ),
        ),
        const Positioned(
          left: 56,
          right: 24,
          bottom: 14,
          child: Text(
            'Photo: Barangay Puting Bato, Cabadbaran, by Lucky Ambago Purok Otso. CC BY-SA 4.0, via Wikimedia Commons.',
            style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 11.5, height: 1.3),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 40, 56, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppLogo(light: true),
              const Spacer(flex: 1),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.displaySmall?.copyWith(color: Colors.white, fontSize: 38)),
                    const SizedBox(height: 18),
                    Text(text, style: const TextStyle(color: Color(0xE0FFFFFF), fontSize: 18, height: 1.55)),
                    const SizedBox(height: 28),
                    Row(
                      children: [
                        Container(width: 3, height: 26, color: AppColors.gold),
                        const SizedBox(width: 12),
                        const Flexible(
                          child: Text(
                            'Connecting local skills to local opportunities.',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15.5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Spacer(flex: 4),
            ],
          ),
        ),
      ],
    ),
  );
}

class SplashPage extends StatelessWidget {
  const SplashPage({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

// ---------------------------------------------------------------- Login
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key, this.registeredEmail});
  final String? registeredEmail;
  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.registeredEmail);
  final _password = TextEditingController();
  bool _busy = false, _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).login(_email.text.trim(), _password.text);
      // Router redirect takes the user to their dashboard.
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthScaffold(
      title: 'Sign in',
      subtitle: 'Sign in with the e-mail address you registered with.',
      panelTitle: 'Welcome back.',
      panelText: 'Continue discovering opportunities and building your future.',
      child: Form(
        key: _form,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.registeredEmail != null && _error == null) ...[
                const MessageBanner.info('Your account was created. Please sign in.'),
                const SizedBox(height: AppSpacing.md),
              ] else if (_error == null && GoRouterState.of(context).uri.queryParameters['from'] != null) ...[
                const MessageBanner.info(
                  'Sign in to see jobs, training and livelihood programmes. '
                  'New here? Register first; it is free and takes a few minutes.',
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (_error != null) ...[MessageBanner.error(_error!), const SizedBox(height: AppSpacing.md)],
              TextFormField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'E-mail address', prefixIcon: Icon(Icons.email_outlined)),
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                validator: (v) => _emailRe.hasMatch(v?.trim() ?? '') ? null : 'Enter a valid e-mail address',
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _password,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.password],
                decoration: InputDecoration(
                  labelText: 'Password',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (v) => _required(v, 'Password'),
                onFieldSubmitted: (_) => _submit(),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => context.go('/forgot-password'), child: const Text('Forgot password?')),
              ),
              const SizedBox(height: AppSpacing.sm),
              BusyButton(label: 'Sign in', busy: _busy, onPressed: _submit),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text("Don't have an account?"),
                  TextButton(onPressed: () => context.go('/register'), child: const Text('Register')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Register
class RegisterPage extends ConsumerStatefulWidget {
  const RegisterPage({super.key, this.initialRole});
  final String? initialRole;
  @override
  ConsumerState<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends ConsumerState<RegisterPage> {
  final _form = GlobalKey<FormState>();
  bool _hidePassword = true;
  late String _role = const {'resident', 'employer', 'training_provider'}.contains(widget.initialRole) ? widget.initialRole! : 'resident';
  final _first = TextEditingController(), _last = TextEditingController(), _email = TextEditingController();
  final _phone = TextEditingController(), _password = TextEditingController(), _confirm = TextEditingController();
  int? _barangayId;
  String _employmentStatus = 'unemployed';
  bool _consent = false, _busy = false;
  String? _error;
  Map<String, String> _fieldErrors = {};

  @override
  void dispose() {
    for (final c in [_first, _last, _email, _phone, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _fieldErrors = {};
    });
    if (!_form.currentState!.validate()) return;
    if (!_consent) {
      setState(() => _error = 'Please read and agree to the privacy notice to continue.');
      return;
    }
    setState(() => _busy = true);
    try {
      final version = await ref.read(privacyNoticeVersionProvider.future);
      await ref.read(authControllerProvider.notifier).register({
        'role': _role,
        'firstName': _first.text.trim(),
        'lastName': _last.text.trim(),
        'email': _email.text.trim(),
        'phone': _phone.text.trim(),
        'password': _password.text,
        if (_role == 'resident') 'barangayId': _barangayId,
        if (_role == 'resident') 'employmentStatus': _employmentStatus,
        'privacyConsent': true,
        'privacyConsentVersion': version,
      });
      if (mounted) context.go('/login?email=${Uri.encodeComponent(_email.text.trim())}');
    } on ApiException catch (e) {
      setState(() {
        _error = e.message;
        _fieldErrors = e.fieldErrors;
      });
      _form.currentState!.validate();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final barangays = ref.watch(barangaysProvider);
    final isResident = _role == 'resident';
    final wide = MediaQuery.sizeOf(context).width > 640;

    Widget pair(Widget a, Widget b) => wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: b),
            ],
          )
        : Column(
            children: [
              a,
              const SizedBox(height: AppSpacing.md),
              b,
            ],
          );

    return _AuthScaffold(
      title: 'Create your account',
      subtitle: 'Registration is free. Only the information needed to match you with opportunities is collected.',
      maxWidth: 620,
      panelTitle: 'Start with one free profile.',
      panelText: 'Residents find jobs, training and livelihood support. Employers and training providers reach local talent once PESO verifies them.',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _FormSection('Account type'),
            _RoleCards(value: _role, onChanged: (r) => setState(() => _role = r)),
            const SizedBox(height: AppSpacing.sm),
            Text(switch (_role) {
              'employer' => 'After signing in you will register your business. Vacancies are published only after PESO verifies your business.',
              'training_provider' => 'After signing in you will register your institution. Programmes are published only after verification.',
              _ => 'Find jobs, training and livelihood programmes that fit your skills.',
            }, style: const TextStyle(color: AppColors.textMuted, fontSize: 14, height: 1.45)),
            const SizedBox(height: AppSpacing.lg),
            _FormSection(isResident ? 'About you' : 'Contact person'),
            if (_error != null) ...[MessageBanner.error(_error!), const SizedBox(height: AppSpacing.md)],
            pair(
              TextFormField(
                controller: _first,
                decoration: InputDecoration(labelText: isResident ? 'First name' : 'Contact person first name'),
                validator: (v) => _fieldErrors['firstName'] ?? _required(v, 'First name'),
              ),
              TextFormField(
                controller: _last,
                decoration: InputDecoration(labelText: isResident ? 'Last name' : 'Contact person last name'),
                validator: (v) => _fieldErrors['lastName'] ?? _required(v, 'Last name'),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            pair(
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'E-mail address'),
                validator: (v) => _fieldErrors['email'] ?? (_emailRe.hasMatch(v?.trim() ?? '') ? null : 'Enter a valid e-mail address'),
              ),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Mobile number (optional)', hintText: '09171234567'),
                validator: (v) {
                  if (_fieldErrors['phone'] != null) return _fieldErrors['phone'];
                  final t = v?.trim() ?? '';
                  return t.isEmpty || RegExp(r'^(\+63|0)9\d{9}$').hasMatch(t) ? null : 'Use a PH mobile number like 09171234567';
                },
              ),
            ),
            if (isResident) ...[
              const SizedBox(height: AppSpacing.md),
              pair(
                barangays.when(
                  data: (list) => DropdownButtonFormField<int>(
                    initialValue: _barangayId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Barangay'),
                    items: [for (final b in list) DropdownMenuItem(value: b.id, child: Text(b.name))],
                    onChanged: (v) => setState(() => _barangayId = v),
                    validator: (v) => _fieldErrors['barangayId'] ?? (v == null ? 'Select your barangay' : null),
                  ),
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => MessageBanner.error('Could not load barangays: $e'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _employmentStatus,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Current situation'),
                  items: [for (final e in employmentStatusLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() => _employmentStatus = v ?? 'unemployed'),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            const SizedBox(height: AppSpacing.sm),
            const _FormSection('Sign-in details'),
            pair(
              TextFormField(
                controller: _password,
                obscureText: _hidePassword,
                decoration: InputDecoration(
                  labelText: 'Password',
                  helperText: 'At least 8 characters, with a letter and a number',
                  helperMaxLines: 2,
                  suffixIcon: IconButton(
                    tooltip: _hidePassword ? 'Show password' : 'Hide password',
                    icon: Icon(_hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _hidePassword = !_hidePassword),
                  ),
                ),
                validator: (v) => _fieldErrors['password'] ?? _validatePassword(v),
              ),
              TextFormField(
                controller: _confirm,
                obscureText: _hidePassword,
                decoration: const InputDecoration(labelText: 'Confirm password'),
                validator: (v) => v == _password.text ? null : 'Passwords do not match',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            CheckboxListTile(
              value: _consent,
              onChanged: (v) => setState(() => _consent = v ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: DefaultTextStyle.merge(
                style: const TextStyle(fontWeight: FontWeight.w400),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('I have read and agree to the '),
                    InkWell(
                      onTap: () => showPrivacyNotice(context),
                      child: const Text(
                        'privacy notice',
                        style: TextStyle(color: AppColors.blue, decoration: TextDecoration.underline, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const Text(' (Data Privacy Act of 2012).'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            BusyButton(label: 'Create account', busy: _busy, onPressed: _submit),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Already registered?'),
                TextButton(onPressed: () => context.go('/login'), child: const Text('Sign in')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Small heading that groups registration fields.
class _FormSection extends StatelessWidget {
  const _FormSection(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(width: 12),
        const Expanded(child: Divider()),
      ],
    ),
  );
}

/// Account type as three selectable cards (radio semantics), stacking on narrow screens.
class _RoleCards extends StatelessWidget {
  const _RoleCards({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  static const _roles = [
    ('resident', Icons.person_outline, 'Resident', 'Looking for work, training or livelihood support'),
    ('employer', Icons.storefront_outlined, 'Employer', 'Hiring for a business or office'),
    ('training_provider', Icons.school_outlined, 'Training provider', 'Offering courses or skills training'),
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final row = c.maxWidth >= 560;
      final cards = [
        for (final (key, icon, title, hint) in _roles)
          Semantics(
            inMutuallyExclusiveGroup: true,
            checked: value == key,
            button: true,
            child: InkWell(
              onTap: () => onChanged(key),
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: value == key ? AppColors.blueSoft : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: value == key ? AppColors.navy : AppColors.borderStrong, width: value == key ? 2 : 1),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: value == key ? AppColors.navy : AppColors.textMuted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.text),
                          ),
                          const SizedBox(height: 2),
                          Text(hint, style: const TextStyle(fontSize: 13, color: AppColors.textMuted, height: 1.35)),
                        ],
                      ),
                    ),
                    if (value == key) const Icon(Icons.check_circle, color: AppColors.navy, size: 20),
                  ],
                ),
              ),
            ),
          ),
      ];
      if (!row) {
        return Column(
          children: [for (final w in cards) Padding(padding: const EdgeInsets.only(bottom: 8), child: w)],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, w) in cards.indexed) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: w)],
          ],
        ),
      );
    },
  );
}

// ---------------------------------------------------------------- Forgot / reset password
class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});
  @override
  ConsumerState<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  bool _busy = false;
  String? _done, _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).post('/auth/forgot-password', {'email': _email.text.trim()});
      setState(() => _done = (res as Map)['message'] as String);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthScaffold(
      title: 'Reset your password',
      subtitle: 'Enter the e-mail address you registered with.',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_done != null) ...[MessageBanner.info(_done!), const SizedBox(height: AppSpacing.md)],
            if (_error != null) ...[MessageBanner.error(_error!), const SizedBox(height: AppSpacing.md)],
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'E-mail address'),
              validator: (v) => _emailRe.hasMatch(v?.trim() ?? '') ? null : 'Enter a valid e-mail address',
            ),
            const SizedBox(height: AppSpacing.lg),
            BusyButton(label: 'Send reset instructions', busy: _busy, onPressed: _submit),
            const SizedBox(height: AppSpacing.sm),
            TextButton(onPressed: () => context.go('/login'), child: const Text('Back to sign in')),
          ],
        ),
      ),
    );
  }
}

class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({super.key, required this.token});
  final String token;
  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController(), _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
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
      await ref.read(apiClientProvider).post('/auth/reset-password', {'token': widget.token, 'password': _password.text});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password updated. Please sign in.')));
      context.go('/login');
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.token.isEmpty) {
      return const _AuthScaffold(
        title: 'Reset link missing',
        child: MessageBanner.error('Open the link from your password reset e-mail, or request a new one.'),
      );
    }
    return _AuthScaffold(
      title: 'Choose a new password',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[MessageBanner.error(_error!), const SizedBox(height: AppSpacing.md)],
            TextFormField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'New password'),
              validator: _validatePassword,
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Confirm new password'),
              validator: (v) => v == _password.text ? null : 'Passwords do not match',
            ),
            const SizedBox(height: AppSpacing.lg),
            BusyButton(label: 'Update password', busy: _busy, onPressed: _submit),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Verify e-mail
class VerifyEmailPage extends ConsumerStatefulWidget {
  const VerifyEmailPage({super.key, required this.token});
  final String token;
  @override
  ConsumerState<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends ConsumerState<VerifyEmailPage> {
  late final Future<String> _result = _verify();

  Future<String> _verify() async {
    if (widget.token.isEmpty) throw ApiException(400, 'NO_TOKEN', 'The verification link is incomplete.');
    final res = await ref.read(apiClientProvider).post('/auth/verify-email', {'token': widget.token});
    return (res as Map)['message'] as String;
  }

  @override
  Widget build(BuildContext context) {
    return _AuthScaffold(
      title: 'E-mail verification',
      child: FutureBuilder<String>(
        future: _result,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              snap.hasError ? MessageBanner.error(snap.error.toString()) : MessageBanner.info(snap.data!),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(onPressed: () => context.go('/app'), child: const Text('Continue')),
            ],
          );
        },
      ),
    );
  }
}
